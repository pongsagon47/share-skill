---
name: nextjs-structure
description: How to lay out and split code in a Next.js App Router app (Feature-first Layered Architecture). app/ holds routes only and page.tsx composes; every feature has the same shape (action.ts, repository.ts, domain.ts, schema.ts, components/); shared code sits at the side level or in components/ui and lib/. Covers what belongs in an action versus the repository, read-only actions, auth/session placement, which session or permission check each page needs (proxy is optimistic only, requirePermission, central 401/403 handling), status pages (403/404/500 and error boundaries), when to split or merge files, naming (utils/helpers/common with a clear scope), server-action export rules, zod validation, and backend-API apps (server path by default, TanStack Query browser path only when a screen needs it, tokens in httpOnly cookies refreshed in proxy.ts, no pass-through repository). Use when starting a Next.js project, adding a page, feature, component, server action, DB query, API call or form validation, deciding whether to split or merge files, or reviewing where code belongs.
---

# Writing Next.js App Router code: structure and file splitting

**Architecture: Feature-first Layered Architecture.** Code is grouped by feature first, and inside each feature it is split into layers: `action` (entry point) → `service` (workflow) → `repository` (DB access), with `domain` for pure rules. It is package-by-feature with controller–service–repository layers inside each feature. It is not Feature-Sliced Design (FSD), and not Vertical Slice Architecture (one slice per use case, no inner layers).

The goal is one predictable shape. Anyone who opens any feature knows where everything is, and nobody restructures later.

The complete rule set is in [references/architecture-rules.md](references/architecture-rules.md): the dependency table, transaction ownership, schema contracts, server-component data access, and specialized modules. **When this page and that file disagree, the rules file wins.** Core principle: strict boundaries, flexible implementation.

## The three rules

1. **`app/` holds routes only:** `page.tsx`, `layout.tsx`, `route.ts`, plus `loading`/`error` files. `page.tsx` composes the page: it checks the session, reads params, loads data through features, places `<Suspense>`, and arranges components. There are no `_components` folders.
2. **Each feature has one folder with a fixed shape.** A feature is a menu or a flow of the app, such as `tickets`, `work-plan`, `checkout`. Its entry points, data access, domain rules and UI all live there.
3. **A file name says what is inside.** Generic names are fine only with a clear scope (see "Naming").

## Skeleton

```
app/                                  ← routes only; page.tsx composes from features
features/
├── shared/                           ← domain code used by every side (e.g. totals calculation)
└── <side>/                           ← e.g. admin, seller; drop this level if the app has one side
    ├── auth/                            session.ts (verifySession, server-only) · action.ts (login/logout) · components/ (login form)
    ├── repository.ts · domain.ts        what several features of this side share
    ├── components/                      UI shared by several features of this side (Card, Pagination, nav)
    ├── <module>/ · audit.ts …           tooling several features use (e.g. excel/), named by role
    └── <feature>/                    ← same shape for every feature
        ├── action.ts                   "use server" entry points the browser calls
        ├── service.ts                   server-only multi-step business operations (several → service/<operation>.ts)
        ├── repository.ts                server-only DB access (reads for pages, reused writes, row locks); none in backend-API apps unless there is real server logic
        ├── domain.ts                    no I/O, usable anywhere: domain types, constants, labels, pure rules
        ├── schema.ts                   zod input schemas (form and action share one)
        ├── components/                  this feature's UI, for all its pages
        └── api.ts · hook.ts            api.ts when data comes from a backend API; hook.ts only for a browser path (see below)

components/ui/                        ← primitives used by every side; no domain knowledge
lib/                                  ← domain-free helpers, named by topic (format.ts, money.ts, qr.ts)
```

Create a file or folder when the first piece of code needs it, not ahead of time. A feature does not need every file.

## The layers, compared with controller / service / repository

| Classic API layer | Here | Holds |
|---|---|---|
| controller / route | `action.ts` | session check, input validation (zod), call the work, revalidate or refresh, map errors to `{ ok, error }` |
| service | inside the action for simple work; `service.ts` (or `service/<operation>.ts`) for a multi-step operation | a transaction that combines DB work and domain rules, or a build step such as an Excel export |
| repository | `repository.ts` | DB or API access |
| model / entity rules | `domain.ts` | types, constants, labels, pure rules |

The DB schema is not `domain.ts`: it lives in `db/schema`. The name `domain` avoids the ORM meaning of "model".

## File kinds

| File | Runs on | Holds | Never |
|---|---|---|---|
| `action.ts` | server (`"use server"`) | entry points called from the UI | export anything but async functions (types are fine) |
| `repository.ts` | server (`import "server-only"`) | reusable DB/API reads and writes, row locks; export result types | session checks (callers do that); calling services or actions; Next APIs |
| `domain.ts` | anywhere | domain types, constants, labels, pure rules, parsers, query keys | DB, fetch, cookies, React; runtime imports from files that define ORM tables (use a neutral contract such as `db/enums.ts`) |
| `schema.ts` | anywhere | zod schemas, input types through `z.infer` | |
| `service.ts` / `service/<operation>.ts` | server (`import "server-only"`) | multi-step workflows called by actions or route handlers (import, export, copy plan); may run its own workflow-specific DB statements | being a `"use server"` file; checking the session (the caller does); Next APIs such as `redirect` / `notFound` |
| `components/*.tsx` | client or server | UI; a server component may read through repository/service | mutations during render; a client component importing runtime values from server-only modules (type-only is fine) |
| `auth/session.ts` | server (`import "server-only"`) | `verify…Session()`, wrapped in React `cache` | |

**Every export of a `"use server"` file is a public endpoint the browser can call.** Shared DB helpers such as `lockBook()` must live in `repository.ts` or another server-only file, never be exported from `action.ts`. Helpers inside `action.ts` that are *not* exported are fine.

## Actions versus repository

- **Who calls it decides:**
  - Data shown when the page opens → `repository.ts`, called from the page (in a backend-API app: `api.ts` with `serverApi`).
  - The user clicks or types → `action.ts`, whether it reads or writes. Search-as-you-type, previews before confirming, and checking a scanned code are read-only actions.
- **Auth:**
  - Every action checks the session itself; it is an endpoint anyone can hit.
  - Repository functions do not check the session. They take ids such as `campaignId` or `teamId` that the page or action already verified.
- **DB code may stay inline in an action** when it is one-off and reads clearly there, such as a single `update … set active = ?`.
- **Move a workflow out of the action into the service** when any of these holds. Size and reuse decide; a transaction does not:
  - more than one entry point uses it (preview and confirm, an action and a route handler, an ops script);
  - its logic exceeds about 60 lines;
  - it touches 4 or more tables in one transaction.

  Otherwise the work stays in the action, even when it runs a transaction. A service does not need a transaction either: an Excel export (read, shape, build the file) is a service that a route handler calls.
- **Action versus service:**
  - The action is the entry point: session check, input validation, Next APIs (`refresh`, `redirect`), and errors turned into `{ ok, error }`.
  - The service is the work itself: it takes verified ids and a `tx`, throws errors, and never touches the session or Next APIs, so a route handler or a script can call it too.
- **Transactions:** an action, an action wrapper or a service may own the transaction. Whoever receives a `tx` uses it, and the repository never opens its own.
- **Move it to `repository.ts`** when:
  - more than one action, page or operation uses it;
  - it takes row locks whose order must match everywhere (for example team → book → ticket);
  - it is a complex query (several joins or aggregates) that reads better behind a name.
- A preview that must match the real write may run the same code in a transaction and roll back.

## Where things go

| Thing | Goes in |
|---|---|
| UI of one feature (any of its pages) | `features/<side>/<feature>/components/` |
| UI shared by several features of one side | `features/<side>/components/` |
| UI primitive used by every side | `components/ui/` |
| Domain type, constant, label, pure rule | `domain.ts` of the feature that owns it, or the side's `domain.ts` when no single feature owns it |
| Service, repository or rule that another feature of the same side also needs | stays in the feature that owns it; the other feature imports it |
| DB access several features of a side need and no single feature owns | the side's `repository.ts` (or a concept folder such as `campaign/repository.ts`) |
| Session check, login/logout | the side's `auth/` |
| Helper used by one file | inside that file, not exported |
| Pure domain-free helper | `lib/<topic>.ts` |
| Code every side uses | `features/shared/` (domain) or `lib/` / `components/ui/` (domain-free) |

## Naming

- **Layer files are singular** (`action.ts`, `service.ts`, `repository.ts`, `domain.ts`, `schema.ts`, `hook.ts`, `api.ts`), and a split folder takes the same name as the file it replaces (`action/`, `service/`, `repository/`). `components/` is the one plural: it is a folder of separate components, the name every framework uses.
- **Names describe contents:** `repository.ts`, `service/export.ts`, `service/copy-plan.ts`, `book-card.tsx`.
- **`utils`, `helpers` and `common` are allowed only with a clear scope:**
  - a feature-level `utils.ts` that holds only that feature's small helpers;
  - a folder of topic-named files (`utils/date.ts`);
  - a known convention (`lib/utils.ts` holding `cn()`).
- **Avoid project-wide catch-all files** that keep growing with unrelated code, and grab-bag `components.tsx` / `ui.tsx` files.
- Use one word for "shared" across the project. Do not have both `shared/` and `common/`.
- Labels and constants that server code needs go in a `.ts` file (`domain.ts`), never inside a `.tsx` UI file.

## When to split or merge files

The default is one file per kind per feature. Split only when a file is both big **and** holds clearly separate parts.

- **actions / service / repository:**
  - Past about 300–400 lines with distinct sub-areas, or (for service) more than one operation, turn the file into a folder of the same name, with files named by part: `action/status.ts`, `service/export.ts`, `service/copy-plan.ts`, `repository/list.ts`.
  - Never split one function per file.
- **domain:** keep one `domain.ts`. Fold tiny constant and rule files into it, and split it into a `domain/` folder only when it grows past the same 300–400 lines with clear groups. A file of about 150 lines stays whole.
  - There is no separate `constants.ts`. Constants that carry domain meaning (statuses, labels, allowed modes) live in `domain.ts` next to the rules that use them.
  - Plain settings that are not domain knowledge (page sizes, durations, limits) live in the file that uses them, or in `lib/` when several files share them.
  - Input validation (form and action) is `schema.ts`, not `domain.ts`.
- **components:** a component gets its own file when one of these is true:
  1. More than one file uses it.
  2. It must be a client component (`"use client"`) but is rendered from a server component. Client and server code cannot share a file.
  3. It is big, roughly 80–100 lines or more, **and** owns state or is a nameable concept such as a modal, form, or table.

  Otherwise keep it in the file that uses it, unexported. Small pieces of one screen go together in a file named after the screen (`report-detail.tsx`). Small helpers of one page may stay in `page.tsx`, unexported: `page.tsx` may only export the page and Next's config exports.

## Adding a page

```tsx
// app/(shop)/orders/page.tsx — composition only
import { Suspense } from "react";
import { verifySession } from "@/features/shop/auth/session";
import { OrderFilters } from "@/features/shop/orders/components/order-filters";
import { OrdersTable } from "@/features/shop/orders/components/orders-table";
import { listOrders } from "@/features/shop/orders/repository";

export default function OrdersPage({ searchParams }: { searchParams: Promise<Record<string, string>> }) {
  return (
    <>
      <h1>Orders</h1>
      <OrderFilters />
      <Suspense fallback={<p>Loading…</p>}>
        <Orders searchParams={searchParams} />
      </Suspense>
    </>
  );
}

async function Orders({ searchParams }: { searchParams: Promise<Record<string, string>> }) {
  const session = await verifySession();
  const orders = await listOrders(session.shopId, await searchParams);
  return <OrdersTable orders={orders} />;
}
```

Follow the project's Next.js version for params, caching and Suspense requirements, and read its bundled docs if unsure.

## Adding a mutation

1. **Schema:** define the input with zod in `schema.ts` and derive its type with `z.infer`. The form uses the same schema for instant feedback.
2. **Action:** write the server action in `action.ts` (`"use server"`).
   - Check the session.
   - Run `schema.safeParse()` and return field errors on failure.
   - Do the work: inline if it is simple, otherwise call repository functions or the feature's service.
   - Revalidate or refresh.
   - Return `{ ok: true } | { ok: false; error: string }`, with the result type kept in `domain.ts`.
3. **Rules:** decisions such as "can this status change to that one" go in `domain.ts` as pure functions. The action calls them, and the UI calls them too, to disable buttons early.
4. **UI:** the client component that triggers it lives in the feature's `components/` and imports the action.

## Auth, permissions and status pages

Checks belong close to the data. `proxy.ts` only does an optimistic check: is there a session cookie? It refreshes tokens in backend-API apps, and it never does permission checks or the real session check. The proxy runs on every request, including prefetches, and it has been bypassed before (CVE-2025-29927). Layouts are not a guard either, because they do not re-render on navigation.

**Which check a page needs:**

| Page | DB app (Next reads the DB) | Backend-API app (the backend checks every call) |
|---|---|---|
| Reads data | `await verifySession()` (required: repositories trust their caller) | nothing; `serverApi` handles 401 → `/login`, 403 → `/forbidden` |
| Needs a specific permission | `await requirePermission(PERMISSIONS.x.view)` | `await requirePermission(PERMISSIONS.x.view)` |
| Needs user data (name, rights for `can()`) | `verifySession()` or the session `requirePermission` returns | the same |
| Login-only content with no data call | `verifySession()` | `verifySession()` (the proxy only saw a cookie) |

- **Session helpers** live in `features/<side>/auth/session.ts`:
  - `verifySession()` is wrapped in React `cache`, so it runs once per request.
  - `requirePermission(code)` calls it and redirects to `/forbidden` when the code is missing, then returns the session.
- **Permission codes** live in one constant (`PERMISSIONS` in `auth/domain.ts`), checked with `can(perms, code)`. TypeScript catches typos.
  - Hiding buttons and menu items with `can()` is UX only; the action or the backend makes the real decision.
  - Pass rights to client components as props (`canEdit`).
- **Actions** check the session themselves; a wrapper such as `runAction` does it for every action. In a backend-API app, the backend checks.
- **Handle 401/403 centrally**, never page by page:
  - the server API client (render: redirect; inside a server action: return a message). The action wrapper marks its scope with `AsyncLocalStorage`, so the client knows which case applies. Do not guess from Next's internal headers;
  - `runAction`;
  - with TanStack: a server-prefetch helper and `QueryCache`/`MutationCache` `onError`.
- **Never `.catch(() => {})` around calls that may `redirect()` or `notFound()`.** It swallows them. Catch only the error you expect, or call `unstable_rethrow(err)` first.
- **Status pages** share one `StatusPage` component:
  - `forbidden/page.tsx`;
  - `not-found.tsx` (the app group for `notFound()`, the root for unknown URLs);
  - `error.tsx` inside the app group (backend 5xx or a bug during render; Next 16 props `{ error, retry }`; show `error.digest`, because production hides the message);
  - root `error.tsx` and `global-error.tsx`.
- **`error.tsx` does not wrap the layout of its own segment.** A layout component that fetches, such as a user menu, catches its own errors (with `unstable_rethrow`) so that a backend outage does not take down the whole app.
- **`runAction` turns unknown errors into a generic message** and logs them on the server. A failing button should not replace the page.

Full code for the backend-API version is in [references/api.md](references/api.md).

## Data from a backend API

When Next.js is the frontend for a separate API (no database of its own), **start with the server path only**: Server Components read and server actions write, both calling the backend with `serverApi`. Most screens (lists with URL filters, detail pages, forms) need nothing more.

A feature:

- `api.ts`: endpoint functions, reads and writes, that take an `ApiClient` and map the API's raw data to UI types. Small response handling, such as 404 → `null`, goes here too. Pages call it with `serverApi`.
- `action.ts` (`"use server"`): **writes only.** Each action runs zod → `api.ts` through `runAction` → `refresh()`. Every export of a `"use server"` file is a public endpoint, so reads stay in `api.ts`.
- `domain.ts`: hand-written UI types, labels and UI rules. `schema.ts` for forms. `components/`.
- **No `repository.ts` by default.** A wrapper that only passes `serverApi` is a pass-through. Add one only for real server-side logic, such as combining endpoints or caching.

**Add a browser path (TanStack Query) only when a screen needs it:** search-as-you-type, live filters without navigation, polling, infinite scroll, or optimistic updates with rollback. Do not use actions for those reads: Next.js runs actions one at a time per client, as uncached POSTs. The browser path adds:

- `hook.ts` (`"use client"`): calls `api.ts` with `browserApi`. Components use the hook, never `browserApi` directly.
- `app/api/backend/[...path]/route.ts`: forwards browser calls and attaches the token.
- `Providers` (`QueryClient`, central 401 handling).
- Query keys in `domain.ts`.
- To render on the server first, use a prefetch helper (`queryClient.query` + `unstable_rethrow`; `prefetchQuery` is deprecated) and `HydrationBoundary` with the same key.
- After a write, refresh both caches: `refresh()`/`router.refresh()` and `invalidateQueries`.

- **Auth:**
  - The login action stores `access_token` and `refresh_token` in **httpOnly cookies**. The access cookie expires slightly before the backend token.
  - **`proxy.ts` refreshes automatically.** When the access cookie is gone but the refresh cookie exists, it calls the refresh endpoint, puts the new tokens on the current request and sets them on the response. Server Components cannot set cookies, so the refresh cannot happen in the API client.
  - `serverApi` sends the token as a Bearer header. Its `baseUrl` is read at call time, so the build works without `API_URL`.
  - With a browser path, either:
    - **proxy (default):** calls go through `/api/backend`, which attaches the token, so the browser never holds one; or
    - **direct:** calls use `credentials: "include"`. The backend must read the cookie, the cookie must sit on a shared parent domain, and CORS must allow credentials.
- **Types:** write response types by hand in `domain.ts`, mapped from the raw API shape in `api.ts`. Input types come from zod.
- **Use `fetch`, not axios.** The small `createApiClient` wrapper covers base URL, Bearer token, JSON, typed `ApiError` and timeout, and it works everywhere Next runs.

Full, tested code is in [references/api.md](references/api.md): client, refresh in the proxy, login and logout, action runner and action scope, and the optional browser path (proxy route, hooks, hydration). Runnable copies with a mock backend are in nextjs-starter: branch `api` (server path only) and branch `api-tanstack` (plus the browser path).

## Import direction

```
app  →  features  →  lib / db
 │          │
 └──────────┴──→  components/ui
```

- `components/ui` imports nothing from `features/` or `app/`.
- Nothing imports from `app/`.
- Features of the same side may import each other's public interface when the business needs it, without cycles.
  - The public interface is `domain.ts`, `schema.ts`, the repository and the service.
  - Never import another feature's `components/`, actions or unexported helpers.
  - A feature that coordinates others, such as Excel import or export, may read the `domain.ts` of the features it handles. Never the reverse.
- **Ownership decides where shared code lives, not how many features use it:**
  - It clearly belongs to one feature: it stays there, and other features of the same side import it.
  - No single feature owns it: move it to the side level (`features/<side>/repository.ts`, `audit.ts`, `excel/`).
  - Both sides use it: move it to `features/shared/`, because sides never import each other.
  - Never move code up because it "may be reused later". Move it when a second user actually exists.
- Sides, such as admin and customer, do not import each other. They share through `features/shared/` or `lib/`.

To enforce these rules with ESLint, or to move an existing project to this layout, see [references/restructuring.md](references/restructuring.md).
