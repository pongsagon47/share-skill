# Data from a backend API

Use this when Next.js is the frontend and the data comes from a separate backend API. Runnable versions with a mock backend are in [nextjs-starter](https://github.com/pongsagon47/nextjs-starter):

- branch `api`: server path only (`npx degit pongsagon47/nextjs-starter#api my-app`), the default;
- branch `api-tanstack`: plus the optional browser path.

Two paths can exist in the same project:

- **Server path (default, always):** Server Components read and server actions write, calling the backend with `serverApi`.
- **Browser path (optional):** TanStack Query hooks call it from the browser with `browserApi`, through a Next route that attaches the token. Add it only for screens that need it (search-as-you-type, polling, infinite scroll, optimistic updates).

Each endpoint is written once, in `api.ts`, and both paths call it.

## Files

```
lib/api/
├── client.ts          ← createApiClient(): fetch wrapper, Bearer token, JSON, timeout, ApiError
├── config.ts          ← cookie names, tokenCookies(), clearTokenCookies(), apiUrl() (no server-only imports)
├── server.ts          ← serverApi: token from the httpOnly cookie; 401 → /login, 403 → /forbidden (server-only)
├── action-scope.ts    ← AsyncLocalStorage: runAction marks its scope so serverApi knows render vs action
├── browser.ts         ← (browser path) browserApi: through /api/backend, or direct to the backend
└── refresh.ts         ← refreshTokens(): POST /auth/refresh, deduped per process (imported by proxy.ts)
lib/query.ts           ← (browser path) prefetch(): queryClient.query + unstable_rethrow
lib/action-runner.ts   ← runAction / ActionResult / ActionError: ApiError 4xx → { ok: false, error, fieldErrors }, 401 → /login, unknown → generic message

proxy.ts                              ← refreshes expired tokens before the request reaches a page, action or route
app/api/backend/[...path]/route.ts    ← (browser path) forwards browser calls and attaches the token
components/providers.tsx              ← (browser path) QueryClientProvider; 401 from the browser → /login
features/auth/domain.ts               ← PERMISSIONS + can()
features/auth/session.ts              ← verifySession() (GET /auth/me, cached per request) + requirePermission(code)
app/(app)/forbidden/page.tsx · app/(app)/not-found.tsx · app/(app)/error.tsx · app/not-found.tsx · app/error.tsx · app/global-error.tsx

features/<feature>/
├── api.ts             ← endpoint functions (reads + writes); take an ApiClient, map the raw API shape → UI types
├── domain.ts          ← hand-written UI types + TanStack query keys + labels and UI rules
├── schema.ts          ← zod: form and action input
├── action.ts          ← "use server", writes only: zod → api.ts with serverApi through runAction → refresh()
├── hook.ts            ← (browser path) "use client": useQuery / useMutation with browserApi
└── components/
```

**No `repository.ts` by default.** A Server Component calls `api.ts` with `serverApi` directly (`listItems(serverApi, filter)`). A repository that only passes `serverApi` along is a pass-through. Add one only for real server-side logic, such as combining several endpoints or caching. Put small response handling, such as 404 → `null`, in `api.ts`, where both paths share it.

## Which path to use

| Case | Path |
|---|---|
| Data shown when the page opens | **Server:** a Server Component calls `api.ts` with `serverApi` |
| Forms and buttons that write data | **Server action** in `action.ts` |
| Data driven by client state without navigation (search-as-you-type, live filters) | **Client:** `hook.ts` |
| Polling, realtime, infinite scroll | **Client** |
| Optimistic updates on data in the client cache | **Client:** `useMutation` |
| Server renders first, client takes over | **Both:** fetch on the server into a `QueryClient`, then `HydrationBoundary` with the same query key |

**Why not read through actions:** Next.js dispatches server actions one at a time per client and sends them as POST. Reads that fire often, such as search-as-you-type, queue behind each other, cannot cancel stale requests, and get no cache. Use a hook for those.

**After any write, refresh both caches.** Refresh server-rendered parts with `refresh()` in the action or `router.refresh()` on the client, and invalidate the TanStack key (`invalidateQueries({ queryKey: itemKeys.all })`). If you forget one, the screen shows stale data.

**What the browser can see:** server-path calls never appear in the Network tab, and neither do the backend URL or the token. Everything that reaches the browser can be seen, though: RSC props, action arguments and return values, and JSON that passes through `/api/backend`. Map responses to UI types in `api.ts` so that only the fields the screen needs leave the server.

## Auth: tokens in httpOnly cookies, refreshed in the proxy

```
login action ── POST /auth/login ──▶ backend
   └─ sets httpOnly cookies: access_token (expires 30 s before the backend token) + refresh_token

every request ── proxy.ts
   ├─ access_token present        → continue
   ├─ missing, refresh_token set  → POST /auth/refresh → new tokens on this request + Set-Cookie on the response
   ├─ refresh rejected (4xx) / no tokens → clear cookies, /login (pages) or 401 (/api/backend)
   └─ backend down (5xx, network)  → let the request through, keep cookies (the page shows 500)

Server Component / action ── serverApi ── Bearer from cookie ──▶ backend
browser (hook, optional)  ── /api/backend/* (route adds Bearer) ──▶ backend
```

- **Refresh in `proxy.ts`, not in the API client.** A Server Component cannot set cookies. It could use a refreshed token for one render, but it could not store a rotated refresh token, and the next request would log the user out.
- **Dedupe concurrent refreshes.** Several parallel requests, such as link prefetches, share one refresh per process (`lib/api/refresh.ts`). With several instances, ask the backend to accept the previous refresh token for a few seconds after rotation.
- **`refresh.ts` must not import `server-only`.** The proxy does not run in the react-server environment.
- **A backend outage must not log users out.** `refreshTokens()` returns `null` only when the backend rejects the refresh token (4xx). On 5xx or a network error it throws, and the proxy lets the request through with the cookies intact.

## Which check a page needs

The backend checks the token and permission on every call, so a page that only reads backend data needs **nothing**. `serverApi` turns 401 into `/login` and 403 into `/forbidden`.

| Page | Add |
|---|---|
| Only reads backend data | nothing |
| Needs a specific permission | `const session = await requirePermission(PERMISSIONS.items.view)` |
| Needs user data (name, rights passed to components) | `await verifySession()`, or use the session `requirePermission` returned |
| Shows login-only content without calling the backend | `await verifySession()` (the proxy only saw a cookie) |

- `verifySession()` asks `GET /auth/me`, which is always fresh, and React `cache` keeps it to one call per request. To skip that call, decode the access-token JWT inside `verifySession()` instead, but **verify its signature** with the backend's key, because users can edit their own cookies.
- Hide buttons with `can(session.permissions, PERMISSIONS.items.edit)` passed down as props. This is UX only; the backend answers 403.
- Do not `.catch(() => {})` around `serverApi`: the catch swallows the redirect. Use `prefetch()`, or catch only the `ApiError` you expect.
- **Browser modes:**
  - **`NEXT_PUBLIC_API_MODE=proxy` (default):** the browser never holds a token, and no CORS setup is needed.
  - **`NEXT_PUBLIC_API_MODE=direct`:** the browser calls the backend with `credentials: "include"`. This needs three things:
    - `COOKIE_DOMAIN`, a parent domain both sides share;
    - a backend that reads the token from the cookie;
    - CORS that allows credentials.
    
    Also add the backend origin to CSP `connect-src`.

## Code

### lib/api/client.ts

```ts
export type ApiRequestInit = Omit<RequestInit, "body"> & { body?: BodyInit; json?: unknown };
export type ApiClient = <T>(path: string, init?: ApiRequestInit) => Promise<T>;

/** Backend error; body shape { code, message, fields? } */
export class ApiError extends Error {
  constructor(
    readonly status: number,
    message: string,
    readonly code?: string,
    readonly fields?: Record<string, string[] | undefined>,
  ) {
    super(message);
  }
}

type Options = {
  /** A function is read at call time (after getToken): env vars may be missing at build time. */
  baseUrl: string | (() => string);
  getToken?: () => string | undefined | Promise<string | undefined>;
  credentials?: RequestCredentials;
  timeoutMs?: number;
};

export function createApiClient({ baseUrl, getToken, credentials, timeoutMs = 15_000 }: Options): ApiClient {
  return async <T>(path: string, { json, body, headers: h, signal, ...init }: ApiRequestInit = {}) => {
    const headers = new Headers(h);
    // Token first: during prerender, cookies() suspends before the missing env var is read.
    const token = await getToken?.();
    if (token) headers.set("Authorization", `Bearer ${token}`);
    if (json !== undefined) headers.set("Content-Type", "application/json");

    const base = typeof baseUrl === "function" ? baseUrl() : baseUrl;
    const res = await fetch(`${base}${path}`, {
      ...init,
      headers,
      credentials,
      body: json !== undefined ? JSON.stringify(json) : body,
      signal: signal ?? AbortSignal.timeout(timeoutMs),
    });
    const data: unknown = res.status === 204 ? undefined : await res.json().catch(() => undefined);
    if (!res.ok) {
      const e = (data ?? {}) as { message?: string; code?: string; fields?: Record<string, string[]> };
      throw new ApiError(res.status, e.message ?? res.statusText, e.code, e.fields);
    }
    return data as T;
  };
}
```

Plain `fetch` covers what axios is usually added for: base URL, auth header, JSON, typed errors and timeout. It also works in Server Components, actions, route handlers, the proxy and the browser, and it can stream bodies, which the proxy route needs. Use XHR in one function only if an upload needs a progress bar.

### lib/api/config.ts

```ts
export const ACCESS_COOKIE = "access_token";
export const REFRESH_COOKIE = "refresh_token";
const ACCESS_SKEW_SECONDS = 30;

/** Response of /auth/login and /auth/refresh */
export type TokenSet = { accessToken: string; refreshToken: string; expiresIn: number; refreshExpiresIn: number };

type CookieOptions = { httpOnly: true; secure: boolean; sameSite: "lax"; path: "/"; maxAge: number; domain?: string };

/** Cookies for a TokenSet; used by the login action (cookies()) and proxy.ts (response.cookies). */
export function tokenCookies(t: TokenSet): [name: string, value: string, options: CookieOptions][] {
  const base = {
    httpOnly: true as const,
    secure: process.env.NODE_ENV === "production",
    sameSite: "lax" as const,
    path: "/" as const,
    domain: process.env.COOKIE_DOMAIN || undefined, // direct mode only
  };
  return [
    // The access cookie disappears just before the backend token expires, so the proxy refreshes in time.
    [ACCESS_COOKIE, t.accessToken, { ...base, maxAge: Math.max(t.expiresIn - ACCESS_SKEW_SECONDS, 1) }],
    [REFRESH_COOKIE, t.refreshToken, { ...base, maxAge: t.refreshExpiresIn }],
  ];
}

export function clearTokenCookies(store: { delete(options: { name: string; path: string; domain?: string }): unknown }) {
  for (const name of [ACCESS_COOKIE, REFRESH_COOKIE]) store.delete({ name, path: "/", domain: process.env.COOKIE_DOMAIN || undefined });
}

/** Backend base URL for server-side calls (never sent to the browser). */
export function apiUrl() {
  const url = process.env.API_URL;
  if (!url) throw new Error("API_URL is not set");
  return url.replace(/\/+$/, "");
}
```

### lib/api/server.ts and browser.ts

```ts
// server.ts
import "server-only";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { inActionScope } from "./action-scope";
import { ApiError, createApiClient, type ApiClient } from "./client";
import { ACCESS_COOKIE, apiUrl } from "./config";

// baseUrl is the function, not apiUrl(): `next build` (for example in Docker) has no API_URL.
const client = createApiClient({
  baseUrl: apiUrl,
  getToken: async () => (await cookies()).get(ACCESS_COOKIE)?.value,
});

/** 401 → /login · 403 while rendering → /forbidden · 403 in a server action → thrown, runAction shows a message */
export const serverApi: ApiClient = async (path, init) => {
  try {
    return await client(path, init);
  } catch (err) {
    if (err instanceof ApiError && err.status === 401) redirect("/login");
    if (err instanceof ApiError && err.status === 403 && !inActionScope()) redirect("/forbidden");
    throw err;
  }
};
```

```ts
// browser.ts
import { createApiClient } from "./client";

const direct = process.env.NEXT_PUBLIC_API_MODE === "direct";

export const browserApi = createApiClient(
  direct ? { baseUrl: process.env.NEXT_PUBLIC_API_URL ?? "", credentials: "include" } : { baseUrl: "/api/backend" },
);
```

### lib/api/refresh.ts

```ts
import { ApiError, createApiClient } from "./client";
import { apiUrl, type TokenSet } from "./config";

/** In-flight refresh per refresh token: parallel requests share one result instead of rotating twice. */
const inflight = new Map<string, Promise<TokenSet | null>>();

/**
 * New tokens · null = the backend rejected the refresh token (4xx) → sign in again
 * · throws = backend down (5xx, network) → keep the session. No "server-only": proxy.ts imports it.
 */
export function refreshTokens(refreshToken: string): Promise<TokenSet | null> {
  let pending = inflight.get(refreshToken);
  if (!pending) {
    pending = createApiClient({ baseUrl: apiUrl, timeoutMs: 10_000 })<TokenSet>("/auth/refresh", {
      method: "POST",
      json: { refreshToken },
    })
      .catch((err) => {
        if (err instanceof ApiError && err.status < 500) return null;
        throw err;
      })
      .finally(() => setTimeout(() => inflight.delete(refreshToken), 5_000));
    inflight.set(refreshToken, pending);
  }
  return pending;
}
```

### proxy.ts

```ts
import { NextResponse, type NextRequest } from "next/server";
import { ACCESS_COOKIE, clearTokenCookies, REFRESH_COOKIE, tokenCookies } from "@/lib/api/config";
import { refreshTokens } from "@/lib/api/refresh";

export default async function proxy(req: NextRequest) {
  const { pathname } = req.nextUrl;
  if (pathname === "/login") return NextResponse.next();
  if (req.cookies.has(ACCESS_COOKIE)) return NextResponse.next();

  const refresh = req.cookies.get(REFRESH_COOKIE)?.value;
  let tokens = null;
  try {
    tokens = refresh ? await refreshTokens(refresh) : null;
  } catch {
    return NextResponse.next(); // backend down: keep the cookies, the page shows an error
  }
  if (!tokens) {
    const res = pathname.startsWith("/api/")
      ? NextResponse.json({ code: "unauthorized", message: "Please sign in again" }, { status: 401 })
      : NextResponse.redirect(new URL("/login", req.nextUrl));
    if (refresh) clearTokenCookies(res.cookies);
    return res;
  }

  const cookies = tokenCookies(tokens);
  for (const [name, value] of cookies) req.cookies.set(name, value); // this request sees the new token
  const res = NextResponse.next({ request: { headers: req.headers } });
  for (const [name, value, options] of cookies) res.cookies.set(name, value, options); // the browser keeps it
  return res;
}

export const config = {
  // every page and /api/backend/*; not the health check or static files
  matcher: ["/((?!api/health|_next/static|_next/image|favicon.ico|.*\\.[\\w]+$).*)"],
};
```

### app/api/backend/[...path]/route.ts

```ts
import { cookies } from "next/headers";
import type { NextRequest } from "next/server";
import { ACCESS_COOKIE, apiUrl } from "@/lib/api/config";

async function forward(req: NextRequest, { params }: RouteContext<"/api/backend/[...path]">) {
  const { path } = await params;
  const base = new URL(`${apiUrl()}/`);
  const target = new URL(path.map(encodeURIComponent).join("/") + req.nextUrl.search, base);
  if (target.origin !== base.origin) return new Response("Bad path", { status: 400 });

  const headers = new Headers(req.headers);
  headers.delete("cookie");
  headers.delete("host");
  const token = (await cookies()).get(ACCESS_COOKIE)?.value;
  if (token) headers.set("Authorization", `Bearer ${token}`);

  const hasBody = !["GET", "HEAD"].includes(req.method);
  const res = await fetch(target, {
    method: req.method,
    headers,
    body: hasBody ? req.body : undefined,
    redirect: "manual",
    signal: AbortSignal.timeout(15_000),
    ...(hasBody ? { duplex: "half" } : {}),
  } as RequestInit);

  // fetch already decoded the body: drop headers that describe the encoded form; never pass backend cookies on
  const out = new Headers(res.headers);
  out.delete("content-encoding");
  out.delete("content-length");
  out.delete("set-cookie");
  return new Response(res.body, { status: res.status, headers: out });
}

export { forward as GET, forward as POST, forward as PUT, forward as PATCH, forward as DELETE };
```

### Login, logout and the session check

```ts
// features/auth/action.ts
"use server";

export async function login(_prev: LoginState, formData: FormData): Promise<LoginState> {
  const parsed = loginSchema.safeParse({ username: formData.get("username"), password: formData.get("password") });
  if (!parsed.success) return { error: parsed.error.issues[0].message };

  let tokens: TokenSet;
  try {
    tokens = await createApiClient({ baseUrl: apiUrl })<TokenSet>("/auth/login", { method: "POST", json: parsed.data });
  } catch (err) {
    if (err instanceof ApiError && err.status < 500) return { error: err.message };
    throw err;
  }
  const store = await cookies();
  for (const [name, value, options] of tokenCookies(tokens)) store.set(name, value, options);
  redirect("/items");
}

export async function logout() {
  const store = await cookies();
  const refreshToken = store.get(REFRESH_COOKIE)?.value;
  if (refreshToken) {
    // revoke on the backend; delete the cookies even if this fails
    await createApiClient({ baseUrl: apiUrl, timeoutMs: 5_000 })("/auth/logout", { method: "POST", json: { refreshToken } }).catch(() => {});
  }
  clearTokenCookies(store);
  redirect("/login");
}
```

```ts
// features/auth/domain.ts: one source for permission codes (must match the backend)
export const PERMISSIONS = {
  items: { view: "items.view", edit: "items.edit", delete: "items.delete" },
} as const;
type ValueOf<T> = T[keyof T];
export type Permission = ValueOf<{ [K in keyof typeof PERMISSIONS]: ValueOf<(typeof PERMISSIONS)[K]> }>;
export const can = (permissions: readonly string[], code: Permission) => permissions.includes(code);
```

```ts
// features/auth/session.ts: serverApi already redirects on 401
export const verifySession = cache(async (): Promise<Session> => {
  const me = await serverApi<{ id: number; username: string; name: string; permissions: string[] }>("/auth/me");
  return { userId: me.id, username: me.username, name: me.name, permissions: me.permissions };
});

export async function requirePermission(code: Permission): Promise<Session> {
  const session = await verifySession();
  if (!can(session.permissions, code)) redirect("/forbidden");
  return session;
}
```

### lib/api/action-scope.ts and lib/action-runner.ts

```ts
// lib/api/action-scope.ts: tells serverApi whether it runs inside runAction
// (403 → message) or during render (403 → /forbidden), without guessing from Next's internal headers
import "server-only";
import { AsyncLocalStorage } from "node:async_hooks";

const scope = new AsyncLocalStorage<true>();
export const runInActionScope = <T>(fn: () => Promise<T>) => scope.run(true, fn);
export const inActionScope = () => scope.getStore() === true;
```

```ts
// lib/action-runner.ts: runAction + ActionResult + ActionError in one file (they are always used together)
import "server-only";

export class ActionError extends Error {}
export type ActionResult<T extends object = object> =
  | ({ ok: true } & T)
  | { ok: false; error: string; fieldErrors?: Record<string, string[] | undefined> };

export async function runAction<T extends object = object>(fn: () => Promise<T | void>): Promise<ActionResult<T>> {
  try {
    const value = await runInActionScope(fn);
    return { ok: true, ...(value as T) };
  } catch (err) {
    if (err instanceof ActionError) return { ok: false, error: err.message };
    if (err instanceof ApiError && err.status === 401) redirect("/login");
    if (err instanceof ApiError && err.status < 500) return { ok: false, error: err.message, fieldErrors: err.fields };
    unstable_rethrow(err); // redirect / notFound must pass
    console.error("[action]", err); // 5xx, network, bug: log, and do not replace the page
    return { ok: false, error: "Something went wrong, please try again" };
  }
}
```

The backend checks the token on every call, so an action needs no `verifySession()` before calling it. It still validates its input with zod, because every `"use server"` export is a public endpoint.

### A feature: domain.ts, api.ts

```ts
// domain.ts: types the UI uses (hand-written, not the raw API shape) + query keys + UI rules
export const ITEM_STATUSES = ["draft", "active", "archived"] as const;
export type ItemStatus = (typeof ITEM_STATUSES)[number];
export type Item = { id: number; name: string; status: ItemStatus; updatedAt: Date };
export type ItemFilter = { q: string; status?: ItemStatus };

export const itemKeys = {
  all: ["items"] as const,
  list: (filter: ItemFilter) => ["items", "list", filter] as const,
};
```

```ts
// api.ts: reads and writes, called with serverApi (pages, actions) or browserApi (hooks, browser path)
import { ApiError, type ApiClient } from "@/lib/api/client";

type ItemDto = { id: number; name: string; status: ItemStatus; updated_at: string };
const toItem = (d: ItemDto): Item => ({ id: d.id, name: d.name, status: d.status, updatedAt: new Date(d.updated_at) });

export async function listItems(api: ApiClient, filter: ItemFilter, init?: { signal?: AbortSignal }) {
  const qs = new URLSearchParams({ ...(filter.q && { q: filter.q }), ...(filter.status && { status: filter.status }) });
  return (await api<ItemDto[]>(`/items${qs.size ? `?${qs}` : ""}`, init)).map(toItem);
}

/** Not found → null; the page calls notFound() */
export async function findItem(api: ApiClient, id: number) {
  try {
    return toItem(await api<ItemDto>(`/items/${id}`));
  } catch (err) {
    if (err instanceof ApiError && err.status === 404) return null;
    throw err;
  }
}
```

- **Inputs:** types come from zod (`z.infer`), so the schema and the type cannot drift apart.
- **Responses:** type them by hand. Parse with zod only where a wrong shape would be costly, such as money or permissions.
- **`domain.ts` rules** (which buttons to show) must mirror the backend, which makes the real decision and answers 409 or 422.

### action.ts and (browser path) hook.ts

```ts
// action.ts
"use server";

export async function createItem(_prev: CreateItemState, formData: FormData): Promise<CreateItemState> {
  const values = { name: String(formData.get("name") ?? ""), note: String(formData.get("note") ?? "") };
  const parsed = itemInputSchema.safeParse(values);
  if (!parsed.success) return { ok: false, error: "Check the form", fieldErrors: z.flattenError(parsed.error).fieldErrors, values };

  const result = await runAction(async () => ({ id: (await createItemApi(serverApi, parsed.data)).id }));
  if (!result.ok) return { ...result, values };
  refresh(); // server-rendered parts; the form also invalidates itemKeys.all for the TanStack cache
  return result;
}
```

```ts
// hook.ts
"use client";

export function useItems(filter: ItemFilter) {
  return useQuery({
    queryKey: itemKeys.list(filter),
    queryFn: ({ signal }) => listItems(browserApi, filter, { signal }), // stale requests are cancelled
    placeholderData: keepPreviousData, // keep the old list while typing
  });
}

export function useChangeItemStatus() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: ({ id, status }: { id: number; status: ItemStatus }) => changeItemStatus(browserApi, id, status),
    onSuccess: () => qc.invalidateQueries({ queryKey: itemKeys.all }),
  });
}
```

A client component uses the hook, never `browserApi` directly. It may also call server actions, which run on the server with `serverApi`. If server-rendered parts of the page show the same data, call `router.refresh()` after a client mutation too.

### A page on the server path (default)

```tsx
// app/(app)/items/page.tsx: the async part sits inside <Suspense> (cacheComponents); filters live in the URL (GET form)
async function Items({ searchParams }: Pick<PageProps<"/items">, "searchParams">) {
  const session = await requirePermission(PERMISSIONS.items.view);
  const filter = itemFilterSchema.parse(await searchParams);
  const items = await listItems(serverApi, filter); // 401/403 handled inside serverApi
  return (
    <>
      {can(session.permissions, PERMISSIONS.items.edit) && <ItemForm />}
      <ItemFilters filter={filter} />
      <ItemList items={items} />
    </>
  );
}
```

### (Browser path) Providers and server first → client hydration

```tsx
// components/providers.tsx
"use client";

export function Providers({ children }: { children: ReactNode }) {
  const router = useRouter();
  const [client] = useState(() => {
    // 401 from /api/backend (session over, refresh failed) → /login, for every hook at once
    const onError = (err: unknown) => {
      if (err instanceof ApiError && err.status === 401) router.replace("/login");
    };
    return new QueryClient({
      queryCache: new QueryCache({ onError }),
      mutationCache: new MutationCache({ onError }),
      defaultOptions: {
        queries: { staleTime: 30_000, retry: (count, err) => !(err instanceof ApiError && err.status < 500) && count < 2 },
      },
    });
  });
  return <QueryClientProvider client={client}>{children}</QueryClientProvider>;
}
```

```ts
// lib/query.ts: server prefetch (prefetchQuery is deprecated since TanStack 5.108)
export function prefetch<T, K extends QueryKey>(queryClient: QueryClient, options: { queryKey: K; queryFn: QueryFunction<T, K> }) {
  return queryClient.query(options).then(
    () => undefined,
    (err: unknown) => unstable_rethrow(err), // redirect/notFound pass; other errors: the client retries
  );
}
```

```tsx
// app/(app)/items/page.tsx: the async part sits inside <Suspense> (cacheComponents)
async function Items({ searchParams }: Pick<PageProps<"/items">, "searchParams">) {
  const session = await requirePermission(PERMISSIONS.items.view);
  const filter = itemFilterSchema.parse(await searchParams);
  const queryClient = new QueryClient();
  await prefetch(queryClient, { queryKey: itemKeys.list(filter), queryFn: () => listItems(serverApi, filter) });
  return (
    <>
      {can(session.permissions, PERMISSIONS.items.edit) && <ItemForm />}
      <HydrationBoundary state={dehydrate(queryClient)}>
        <ItemSearch initialFilter={filter} /> {/* useItems(filter) with the same key: no refetch on load */}
      </HydrationBoundary>
    </>
  );
}
```

A filter that the client drives can be written to the URL with `window.history.replaceState`. The link stays shareable, and the server does not re-render on every keystroke.

These examples target Next.js 16 (`proxy.ts`, `refresh()`, `RouteContext`), TanStack Query v5.108+ and zod 4.

### Status pages

```tsx
// app/(app)/error.tsx: render errors inside the app shell (backend 5xx, network, bugs)
"use client";

export default function AppError({ error, retry }: { error: unknown; retry: () => void }) {
  // production hides the message; digest matches the server log
  const digest = error instanceof Error && "digest" in error ? String(error.digest) : undefined;
  return (
    <StatusPage code="500" title="Something went wrong" description={digest && `Reference: ${digest}`}>
      <Button onClick={() => retry()}>Try again</Button>
    </StatusPage>
  );
}
```

- Add `app/(app)/forbidden/page.tsx`, `app/(app)/not-found.tsx` (for `notFound()` inside the shell), `app/not-found.tsx` (unknown URLs), `app/error.tsx` (errors from the `(app)` layout) and `app/global-error.tsx` (root layout; it needs its own `<html>`/`<body>` and CSS import).
- `error.tsx` does not wrap the layout of its own segment. A layout component that calls the backend, such as the user menu, catches its own errors: `verifySession().catch((err) => { unstable_rethrow(err); return null; })`.

The mock backend in the starter issues HS256 JWT access tokens with a `perms` claim and two roles (`admin`, `viewer`), and answers 403 on missing permissions. That is enough to test every path above.
