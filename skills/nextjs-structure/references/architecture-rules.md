# Architecture rules

This is the full rule set behind SKILL.md. When a dependency or placement question comes up, this file decides it.

**Core principle: strict boundaries, flexible implementation.**

- **Strict:** runtime dependencies between layers, server/client boundaries, authentication and authorization, transaction consistency and lock order, feature and scope ownership.
- **Flexible:** type-only imports, server components fetching their own data, direct DB access inside actions and services, who owns the transaction, names of specialized modules, and how many layers a feature has.

Do not refactor working code only to match the pattern. Refactor when there is a responsibility, security, data-consistency or maintainability problem.

## 1. Layers

| Layer | Files | Runs on | Responsibility |
|---|---|---|---|
| app | `page.tsx`, `layout.tsx`, `route.ts` | server | routing, layout, session check, data loading, composition |
| component | `features/**/components/*`, `components/ui/*` | server or client | presentation and interaction; server components may read data (section 4) |
| action | `action.ts` / `action/*.ts` (`"use server"`) | server | browser entry point: authN/authZ, input validation, run the work, refresh |
| service | `service.ts` / `service/*.ts` (`server-only`) | server | multi-step business workflows, transactions, file import/export |
| repository | `repository.ts` / `repository/*.ts` (`server-only`) | server | reusable DB access, row locks, reads for pages |
| domain | `domain.ts` | anywhere | business rules, domain types, constants, pure logic |
| schema | `schema.ts` | anywhere | input validation shared by form and action |
| session | `auth/session.ts` (`server-only`) | server | `verify…Session()` |
| api | `api.ts` (backend-API apps) | server or browser | endpoint functions that take an `ApiClient` and map the raw API shape to UI types |
| hook | `hook.ts` (`"use client"`, backend-API apps) | browser | TanStack Query hooks that call `api.ts` with the browser client |

Not every feature needs every layer, and not every flow passes through every layer. In a backend-API app, Server Components and actions call `api.ts` with the server client directly. A `repository.ts` that only passes the client along is a pass-through, so add one only for real server-side logic.

## 2. Allowed dependencies

| Source | Runtime imports | Extra type-only imports |
|---|---|---|
| app | component, action, service, repository, domain, schema, session, lib, db (system routes only, e.g. health) | any |
| feature server component | component, action, service (read), repository (read), domain, schema, session, lib | any |
| client component | component, action, hook, domain, schema, pure lib | repository, service, session, db, api |
| api | domain, schema, API client types and errors (`lib/api/client`) | domain, schema |
| hook | api, domain, schema, browser API client, TanStack Query | any client-safe type |
| `components/ui` | `components/ui`, pure lib | none |
| action | service, repository, domain, schema, session, lib, db | any |
| service | repository, domain, schema, lib, db, other services of the same scope | any |
| repository | domain, lib, db, other repositories (same scope or shared) | domain |
| domain | pure lib, schema contracts (section 8) | schema contracts, db types |
| schema | domain, pure lib, validation library | domain |
| session | repository, lib, db | none |

`lib/` holds two kinds of code:

- **Pure:** format, date, money, search params, cn. Any layer may use it.
- **Infrastructure:** redis, rate limit, auth cookies, QR/PDF generation. Only server layers may use it, never domain, schema or client components.

## 3. Restrictions

- `features/` never imports `app/`. `db/` never imports `features/`. `components/ui` never imports `features/`.
- Repository never calls action or service. Service never calls action.
- Domain never uses the DB client, ORM table objects, the session, or framework APIs (`next/*`).
- Service and repository never use Next.js APIs (`redirect`, `notFound`, `revalidatePath`, `updateTag`). Entry points (page, action, route) use them.
- Client components never import runtime values from a server-only module.
- No circular dependencies.
- Sides (for example admin and seller) never import each other. They share through `features/shared/`.
- Every server action and route handler that touches restricted data checks the session itself. It never relies on the UI or the layout.

## 4. Server component data access

- Server components in `app/` and in `features/*/components/` may **read** through repository or service. Data does not have to travel through the page when that only adds props drilling.
- Never mutate during render. Check authN, authZ and data scope on the server.
- Repository functions do not check the session. They take ids the caller already verified.
- Watch for duplicate queries, N+1 queries and needlessly sequential fetching.
- `async` does not decide server versus client. `"use client"` does.

## 5. Action, service and repository

| Work | Goes in |
|---|---|
| session and permission check | action, page, route (through `auth/session.ts`) |
| input validation | schema (always re-checked on the server) |
| simple mutation (1–2 statements, one table) | action, with direct DB access allowed |
| page reads, reusable DB access, row locks | repository |
| multi-step workflow | action if short and used from one entry point; otherwise service |
| business calculation, rules, constants | domain |

**Move a workflow from an action to a service when any of these holds:**

1. More than one entry point uses it, for example preview and confirm, or an action and a route.
2. Its logic exceeds about 60 lines.
3. It touches 4 or more tables in one transaction.

- A transaction alone is not a reason to create a service. Short work with a transaction stays in the action (often through an action wrapper that opens it).
- A service need not use a transaction. An Excel export (read, shape, build the file) called by a route handler is a service.
- The action is the entry point (session, validation, Next APIs, errors → `{ ok, error }`). The service is the work (verified ids and `tx` in, errors thrown out), so routes and scripts can reuse it.

**DB access:**

- Actions may query the DB directly for simple, one-off mutations.
- Services may query the DB directly for statements that belong only to their workflow, such as workflow-specific queries or bulk operations.
- Move a statement to the repository when:
  - it is reused;
  - it takes row locks whose order must match everywhere;
  - it is a complex query that reads better behind a name.
- Never create a pass-through repository or service function.

**Read-only actions:**

- Reads that the user triggers (search-as-you-type, previews before confirming, checking a scanned code) may be actions.
- A preview that must match the real write runs the same code in a transaction and rolls back.

## 6. Transaction ownership

- An action, an action wrapper (such as `runInCampaign`) or a service may own the transaction, depending on the work.
- A function that receives a `tx` uses it. Never open a nested independent transaction inside work that must stay atomic.
- Repositories take the caller's `tx` and never open their own.
- Keep transactions short. Parse files and do external I/O outside them.
- A check that depends on data others may change concurrently runs inside the transaction (`FOR UPDATE` / `FOR SHARE`).

## 7. Server and client boundaries

- **`import "server-only"`** goes in every repository, service and session file, and in any module that touches the DB, secrets or server APIs.
- **`"use server"`** is only for action files.
  - **Every export of such a file is a public endpoint**, so export only async functions (types are fine).
  - Helpers shared by several action files go in a server-only file.
- **`"use client"`** is only for components that need state, events, hooks or browser APIs. Extract only the interactive part.
- Domain and schema stay client-safe. They never import a module that pulls in the ORM or server-only code, not even indirectly.
- No barrel export mixes client-safe and server-only modules.

## 8. Types and schema contracts

| Type | Lives in |
|---|---|
| business entity / status / rules | `domain.ts` |
| query result (projection) | the repository that produces it |
| DB table / inferred type | `db/schema` |
| form or action input | `schema.ts` |
| component props | the component that owns them |

- **Type-only imports:** they may cross layers but still respect scope (no admin ↔ seller). Do not turn `domain.ts` into a dump for every type, and do not move existing types only to match layer names.
- **Schema contracts:**
  - Enum, status and literal lists that both the DB and the domain use need one source of truth.
  - That source is a neutral module with **no ORM runtime**, for example `db/enums.ts`.
  - `db/schema/*` and domain both import from it.
  - Domain never imports runtime values from a file that defines ORM tables. That would ship the ORM and the table definitions to the browser.

## 9. Shared code ownership

| Scope | Location |
|---|---|
| UI with no domain knowledge | `components/ui/` |
| UI shared by several features of one side | `features/<side>/components/` |
| UI of one feature (all its pages) | `features/<side>/<feature>/components/` |
| logic both sides use | `features/shared/` |
| code of one side that no single feature owns | side level: `domain.ts`, `repository.ts`, `auth/`, technical modules |
| domain-free utilities and infrastructure | `lib/`, which **holds no business rules** |

- Choose a location by ownership and responsibility, not by how many places use the code. Never move code to a shared layer because it "may be reused later".
- **Constants:** constants that carry domain meaning live in `domain.ts` next to the rules that use them; there is no separate `constants.ts`. Plain settings live in the file that uses them, or in `lib/`.

## 10. Cross-feature dependencies

- Features of the same side may import each other when the business needs it, without cycles.
- Code that belongs to one feature stays in that feature even when other features use it. Move it to the side level only when no single feature owns it, and to `features/shared/` only when both sides use it.
- **Public interface of a feature:** `domain.ts`, `schema.ts`, repository, service. Never reach into another feature's `components/` or internal helpers. UI two features need moves up to the side level.
- A feature that coordinates others (Excel import/export) may read their `domain.ts`. The reverse is not allowed.
- A shared module never depends on the features that use it. Do not create shared abstractions before a real need appears.

## 11. Specialized technical modules

Modules such as `excel/`, QR or PDF need not use layer file names. Each of their files follows the boundary of what it actually does:

| Responsibility | Follows the rules of |
|---|---|
| wraps an external library or generates files | infrastructure (server-only) |
| defines a business contract (columns, labels) | domain |
| reads the DB | repository |
| coordinates DB, rules and file generation | service |

## 12. Files, naming, splitting

- **Layer file names are singular:** `action`, `service`, `repository`, `domain`, `schema`, `hook`, `api`.
  - A split folder takes the same name as the file it replaces.
  - `components/` is the one plural.
- **Splitting files:**
  - Start with one file.
  - Split it when it passes about 300–400 lines **and** has clearly separate parts. A service splits as soon as it has more than one operation.
  - Never split one function per file.
- **Component files:** a component gets its own file when one of these holds:
  1. Several files use it.
  2. It is a client component rendered by a server component.
  3. It is about 80–100 lines or more **and** owns state or is a nameable concept.

  Small pieces of one screen share a file named after the screen.
- `utils`, `helpers` and `common` are allowed only with a clear scope. Use the single word `shared` for "shared".
- No empty folders, no pass-through wrappers, and no refactors for symmetry alone.

## 13. Authentication, authorization and errors

- **Checks sit close to the data.** `proxy.ts` makes only optimistic checks: it reads the session cookie and refreshes tokens. It does no permission checks and no database or API lookups. Layouts are not guards, because they do not re-render on navigation.
- **Who guards:**
  - **DB app:** every page and action that reads or writes data verifies the session (`verifySession`, `requirePermission`, an action wrapper). Repositories trust their caller.
  - **Backend-API app:** the backend checks the token and permission on every call. Pages add `requirePermission` only for page-level rights, and `verifySession` only when they need user data or show login-only content without a data call.
- **Permissions:**
  - Codes are constants in the auth `domain.ts` (`PERMISSIONS`, `can`).
  - Gating with `can()` in the UI is UX only.
  - Rights reach client components as props.
- **Central failure handling:**
  - 401 and 403 are handled in the API client, the action wrapper, the prefetch helper and the client query cache, not in each page.
  - Never swallow Next.js control-flow errors (`redirect`, `notFound`): catch the specific error, or call `unstable_rethrow` first.
- **Status pages:**
  - `forbidden` for 403.
  - `not-found` for `notFound()` and unknown URLs.
  - `error.tsx` per app group for render errors (show `digest`; production hides messages).
  - Root `error.tsx` and `global-error.tsx` as the last nets.
  - Layout components that fetch handle their own errors.
  - Actions return a generic message for unknown errors and log them.
- **Token refresh** (backend-API apps): a rejected refresh token (4xx) ends the session. A backend outage (5xx, network) must not log the user out.

## 14. Enforcement

- ESLint enforces part of the rules:
  - no imports from `@/app/*`;
  - no `_components`;
  - `components/ui` may not import features.
- For the rest, run an import-graph audit before merging structural work. It checks the dependency table, `server-only`, Next APIs in service/repository, and cycles. Add `eslint-plugin-boundaries` once there are many features.
