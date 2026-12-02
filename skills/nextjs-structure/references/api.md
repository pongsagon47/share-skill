# Data from a backend API

Use this when Next.js is the frontend and the data comes from a separate backend API. Both paths exist in the same project, often in the same page:

- **Server path:** Server Components and server actions call the API.
- **Client path:** TanStack Query hooks call the API from the browser.

Each endpoint is written once, in `api.ts`, and both paths call it.

## Files

```
lib/api/
├── client.ts          ← createApiClient(): fetch wrapper, auth header, timeout, ApiError
├── config.ts          ← cookie name, env reading (no server-only imports)
├── server.ts          ← server-only client: token from the httpOnly cookie
└── browser.ts         ← browser client: through the Next proxy, or direct to the backend

app/api/backend/[...path]/route.ts   ← proxy that attaches the token (proxy mode)
components/providers.tsx             ← QueryClientProvider, used by the root layout

features/<feature>/
├── api.ts             ← endpoint functions; take an ApiClient, map API data → UI types
├── domain.ts          ← UI/response types (hand-written) + TanStack query keys + Next cache tags
├── schema.ts         ← zod: request/form input (+ critical responses)
├── repository.ts      ← server-only: api.ts with the server client
├── action.ts         ← "use server": validate with zod → api.ts → refresh caches
├── hook.ts           ← "use client": useQuery/useMutation with the browser client
└── components/
```

## Which path to use

| Case | Path |
|---|---|
| Data shown when the page opens | **Server:** a Server Component through `repository.ts` |
| Forms and buttons that write data | **Server action** in `action.ts` |
| Data driven by client state without navigation (search-as-you-type, live filters) | **Client:** `hook.ts` |
| Polling, realtime, infinite scroll | **Client** |
| Optimistic updates on data that lives in the client cache | **Client:** `useMutation` |
| Server renders first, client takes over | **Both:** prefetch on the server, then `HydrationBoundary` with the same query key |

**After any write, refresh both caches.** Update the Next cache tag, either in the action or through `router.refresh()`, and invalidate the TanStack query key. `domain.ts` keeps the key and the tag of the same data side by side so that neither is forgotten.

## Auth: token in an httpOnly cookie, two browser modes

The login action receives the token from the API and stores it in an **httpOnly** cookie. Browser JavaScript never reads it.

- **Server path:** `lib/api/server.ts` reads the cookie and sends `Authorization: Bearer …`.
- **Browser path, `NEXT_PUBLIC_API_MODE=proxy` (default):** the browser calls `/api/backend/*`. The route handler reads the cookie, adds the header and forwards the request. No CORS setup is needed.
- **Browser path, `NEXT_PUBLIC_API_MODE=direct`:** the browser calls the backend with `credentials: "include"`. This mode needs three things:
  - the backend reads the token from the cookie itself;
  - the cookie is set on a parent domain shared by both (`COOKIE_DOMAIN=.example.com`);
  - the backend's CORS allows credentials for the frontend origin.

Refresh tokens are not covered here. If the API uses them, refresh inside `createApiClient` on a 401 (server side), or in the proxy.

## Code

### lib/api/config.ts

```ts
export const TOKEN_COOKIE = "access_token";

/** Backend base URL for server-side calls (never exposed to the browser). */
export function apiUrl() {
  const url = process.env.API_URL;
  if (!url) throw new Error("API_URL is not set");
  return url.replace(/\/+$/, "");
}
```

### lib/api/client.ts

```ts
export type ApiRequestInit = Omit<RequestInit, "body"> & { body?: BodyInit; json?: unknown };
export type ApiClient = <T>(path: string, init?: ApiRequestInit) => Promise<T>;

export class ApiError extends Error {
  constructor(
    readonly status: number,
    message: string,
    readonly code?: string,
    readonly body?: unknown,
  ) {
    super(message);
  }
}

type Options = {
  baseUrl: string;
  getToken?: () => string | undefined | Promise<string | undefined>;
  credentials?: RequestCredentials;
  timeoutMs?: number;
};

export function createApiClient({ baseUrl, getToken, credentials, timeoutMs = 15_000 }: Options): ApiClient {
  return async <T>(path: string, { json, body, headers: h, signal, ...init }: ApiRequestInit = {}) => {
    const headers = new Headers(h);
    const token = await getToken?.();
    if (token) headers.set("Authorization", `Bearer ${token}`);
    if (json !== undefined) headers.set("Content-Type", "application/json");

    const res = await fetch(`${baseUrl}${path}`, {
      ...init,
      headers,
      credentials,
      body: json !== undefined ? JSON.stringify(json) : body,
      signal: signal ?? AbortSignal.timeout(timeoutMs),
    });
    const data: unknown = res.status === 204 ? undefined : await res.json().catch(() => undefined);
    if (!res.ok) {
      const e = (data ?? {}) as { message?: string; code?: string };
      throw new ApiError(res.status, e.message ?? res.statusText, e.code, data);
    }
    return data as T;
  };
}
```

### lib/api/server.ts

```ts
import "server-only";
import { cookies } from "next/headers";
import { createApiClient } from "./client";
import { apiUrl, TOKEN_COOKIE } from "./config";

export const serverApi = createApiClient({
  baseUrl: apiUrl(),
  getToken: async () => (await cookies()).get(TOKEN_COOKIE)?.value,
});
```

If the project builds without env vars, as in a Docker build, create the client lazily inside a function instead of at import time.

### lib/api/browser.ts

```ts
import { createApiClient } from "./client";

const direct = process.env.NEXT_PUBLIC_API_MODE === "direct";

export const browserApi = createApiClient(
  direct
    ? { baseUrl: process.env.NEXT_PUBLIC_API_URL ?? "", credentials: "include" }
    : { baseUrl: "/api/backend" },
);
```

### app/api/backend/[...path]/route.ts (proxy mode)

```ts
import { cookies } from "next/headers";
import type { NextRequest } from "next/server";
import { apiUrl, TOKEN_COOKIE } from "@/lib/api/config";

async function forward(req: NextRequest, { params }: { params: Promise<{ path: string[] }> }) {
  const { path } = await params;
  const base = new URL(`${apiUrl()}/`);
  const target = new URL(path.map(encodeURIComponent).join("/") + req.nextUrl.search, base);
  if (target.origin !== base.origin) return new Response("Bad path", { status: 400 });

  const headers = new Headers(req.headers);
  headers.delete("cookie");
  headers.delete("host");
  const token = (await cookies()).get(TOKEN_COOKIE)?.value;
  if (token) headers.set("Authorization", `Bearer ${token}`);

  const hasBody = !["GET", "HEAD"].includes(req.method);
  const res = await fetch(target, {
    method: req.method,
    headers,
    body: hasBody ? req.body : undefined,
    redirect: "manual",
    ...(hasBody ? { duplex: "half" } : {}),
  } as RequestInit);

  // fetch already decoded the body: drop headers that describe the encoded form
  const out = new Headers(res.headers);
  out.delete("content-encoding");
  out.delete("content-length");
  out.delete("set-cookie");
  return new Response(res.body, { status: res.status, headers: out });
}

export { forward as GET, forward as POST, forward as PUT, forward as PATCH, forward as DELETE };
```

### Login action: store the token

```ts
// features/<side>/auth/action.ts — loginSchema (z.object({ username, password })) lives in a schema.ts next to it
"use server";

import { cookies } from "next/headers";
import { createApiClient } from "@/lib/api/client";
import { apiUrl, TOKEN_COOKIE } from "@/lib/api/config";
import { loginSchema } from "./schema";

export async function login(input: unknown) {
  const parsed = loginSchema.safeParse(input);
  if (!parsed.success) return { ok: false as const, error: "Invalid input" };

  const publicApi = createApiClient({ baseUrl: apiUrl() });
  const { accessToken, expiresIn } = await publicApi<{ accessToken: string; expiresIn: number }>("/auth/login", {
    method: "POST",
    json: parsed.data,
  });

  (await cookies()).set(TOKEN_COOKIE, accessToken, {
    httpOnly: true,
    secure: process.env.NODE_ENV === "production",
    sameSite: "lax",
    path: "/",
    maxAge: expiresIn,
    domain: process.env.COOKIE_DOMAIN || undefined, // direct mode only
  });
  return { ok: true as const };
}
```

### features/users/schema.ts and domain.ts

```ts
// schema.ts — the same schema validates the form (client) and the action (server)
import { z } from "zod";

export const userInputSchema = z.object({
  name: z.string().trim().min(1, "Required"),
  email: z.string().trim().email("Invalid email"),
});
export type UserInput = z.infer<typeof userInputSchema>;
```

```ts
// domain.ts — hand-written types of what the UI uses (not the raw API shape) + keys/tags
export type User = { id: string; name: string; email: string; active: boolean };
export type UserListParams = { q?: string; page?: number };

export const userKeys = {
  all: ["users"] as const,
  list: (p: UserListParams) => ["users", "list", p] as const,
  detail: (id: string) => ["users", "detail", id] as const,
};

export const userTags = {
  all: "users",
  detail: (id: string) => `users:${id}`,
};
```

- **Inputs:** define input types with `z.infer`, so the schema and the type cannot drift apart.
- **Responses:** write response types by hand. Parse a response with zod only where a wrong shape would be costly, such as money or permissions.

### features/users/api.ts

```ts
import type { ApiClient, ApiRequestInit } from "@/lib/api/client";
import type { UserInput } from "./schema";
import type { User, UserListParams } from "./domain";

type UserDto = { id: string; full_name: string; email: string; status: "ACTIVE" | "INACTIVE" };
const toUser = (d: UserDto): User => ({ id: d.id, name: d.full_name, email: d.email, active: d.status === "ACTIVE" });

export async function listUsers(api: ApiClient, p: UserListParams, init?: ApiRequestInit) {
  const qs = new URLSearchParams({ ...(p.q && { q: p.q }), page: String(p.page ?? 1) });
  const rows = await api<UserDto[]>(`/users?${qs}`, init);
  return rows.map(toUser);
}

export async function updateUser(api: ApiClient, id: string, input: UserInput) {
  return toUser(await api<UserDto>(`/users/${encodeURIComponent(id)}`, { method: "PATCH", json: { full_name: input.name, email: input.email } }));
}
```

### features/users/repository.ts (server)

```ts
import "server-only";
import { serverApi } from "@/lib/api/server";
import { listUsers } from "./api";
import type { UserListParams } from "./domain";

export const listUsersOnServer = (p: UserListParams) => listUsers(serverApi, p);
```

If reads are cached, for example inside a `"use cache"` function or with `fetch(…, { next: { tags } })`, tag them with `userTags` so actions can refresh them. Caching APIs differ between Next.js versions, so follow the project's version.

### features/users/action.ts (server)

```ts
"use server";

import { updateTag } from "next/cache";
import { z } from "zod";
import { ApiError } from "@/lib/api/client";
import { serverApi } from "@/lib/api/server";
import { updateUser } from "./api";
import { userTags } from "./domain";
import { userInputSchema } from "./schema";

export async function saveUser(id: string, input: unknown) {
  const parsed = userInputSchema.safeParse(input);
  if (!parsed.success) return { ok: false as const, fieldErrors: z.flattenError(parsed.error).fieldErrors };
  try {
    await updateUser(serverApi, id, parsed.data);
  } catch (e) {
    if (e instanceof ApiError) return { ok: false as const, error: e.message };
    throw e;
  }
  updateTag(userTags.all); // Next 16; older versions: revalidateTag(tag)
  return { ok: true as const };
}
```

### features/users/hook.ts (client)

```ts
"use client";

import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { browserApi } from "@/lib/api/browser";
import { listUsers, updateUser } from "./api";
import { userKeys } from "./domain";
import type { UserInput } from "./schema";
import type { UserListParams } from "./domain";

export function useUsers(p: UserListParams) {
  return useQuery({ queryKey: userKeys.list(p), queryFn: () => listUsers(browserApi, p) });
}

export function useUpdateUser() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: ({ id, input }: { id: string; input: UserInput }) => updateUser(browserApi, id, input),
    onSuccess: () => qc.invalidateQueries({ queryKey: userKeys.all }),
  });
}
```

If server-rendered parts of the page show the same data, also call `router.refresh()` after a client mutation.

### Providers and server prefetch → client hydration

```tsx
// components/providers.tsx
"use client";

import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { useState } from "react";

export function Providers({ children }: { children: React.ReactNode }) {
  const [client] = useState(() => new QueryClient({ defaultOptions: { queries: { staleTime: 30_000 } } }));
  return <QueryClientProvider client={client}>{children}</QueryClientProvider>;
}
```

```tsx
// app/(app)/users/page.tsx — server prefetch, client hook takes over with the same key
import { dehydrate, HydrationBoundary, QueryClient } from "@tanstack/react-query";
import { listUsersOnServer } from "@/features/users/repository";
import { userKeys } from "@/features/users/domain";
import { UserSearch } from "@/features/users/components/user-search";

export default async function UsersPage() {
  const qc = new QueryClient();
  const params = { page: 1 };
  await qc.prefetchQuery({ queryKey: userKeys.list(params), queryFn: () => listUsersOnServer(params) });
  return (
    <HydrationBoundary state={dehydrate(qc)}>
      <UserSearch initialParams={params} /> {/* uses useUsers(params) */}
    </HydrationBoundary>
  );
}
```

These examples target TanStack Query v5, zod 4 and Next.js 16 (`updateTag`). On zod 3, use `parsed.error.flatten().fieldErrors`.
