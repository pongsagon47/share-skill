## Next.js (App Router)

- Structure and file splitting follow the `nextjs-structure` skill. Load it before creating, splitting, merging or moving pages, components, server actions or queries.
  - It is feature-first: `app/` holds routes only, and each feature is `features/<side>/<feature>/{action.ts, repository.ts, domain.ts, schema.ts, components/}`.
  - Generic names (`utils`, `helpers`, `common`) are used only with a clear scope.
  - A project's own CLAUDE.md wins where it differs.
