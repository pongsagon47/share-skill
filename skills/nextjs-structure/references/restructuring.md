# Enforcing the layout and restructuring an existing project

## Enforce with ESLint (flat config)

Rules that nothing checks drift over time. Add these blocks to `eslint.config.mjs`, and adjust the `@/` alias to the project's.

```js
const importPatterns = [
  { group: ["@/app/*"], message: "Never import from app/ — shared code lives in features/, components/ or lib/." },
  { group: ["**/_components/*"], message: "No _components — put the component in features/<side>/<feature>/components/." },
];

export default [
  // …existing config…
  { rules: { "no-restricted-imports": ["error", { patterns: importPatterns }] } },
  {
    files: ["components/ui/**"],
    rules: {
      "no-restricted-imports": ["error", { patterns: [...importPatterns, { group: ["@/features/*"], message: "components/ui must stay domain-free." }] }],
    },
  },
];
```

- A later block for the same files replaces the rule options, so each block repeats the base patterns.
- Banning imports between sibling features needs one block per feature, or `eslint-plugin-boundaries`. Add it once there are more than a few features.

## Moving an existing project to this layout

1. **Map usage first.** For every file outside `app/` routes, list who imports it, then pick its target with the "Where things go" table in SKILL.md. Write the result as a table of file, users and target. Keep the table out of git, or in a local-only doc.
2. **Script the moves.** Use a small script that runs `git mv` and rewrites every import specifier that resolves to the moved file, so history follows and nothing is fixed by hand. Merging files needs the same: union the imports, drop imports between the merged files, and repoint importers.
3. **Order the work:**
   1. Pure moves: UI into `features/<feature>/components/`, rename `rules.ts` / `types.ts` / `constants.ts` / `model.ts` to `domain.ts`, and `queries.ts` (plus shared DB helpers) to `repository.ts`.
   2. Merges of over-split files.
   3. Splits of oversized files.
4. **Watch for these while merging:**
   - A client file (`"use client"`) cannot absorb a server component, and the reverse is also true.
   - Helpers merged into `page.tsx` must not be exported.
   - DB helpers shared by split action files go to a server-only file, never exported from a `"use server"` file.
5. **After each step**, run:
   - the type check (`tsc --noEmit`);
   - lint;
   - a production build. Delete stale `.next/dev` types first, and rerun `next typegen` after moving pages.

   Then click through the moved pages.
6. **Never mix moves with behaviour changes** in one diff. The diff should review as "renames and merges only".
