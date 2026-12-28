# Split the checks along the package graph

## Why

The `verifying` stage keeps a check's pass between rounds. After a fix round, a check that passed before keeps its pass when the
fix changed none of its `paths`. A check with no `paths` keeps its pass only after a docs-only fix. When a ticket moves onto a newer
default branch, the files that the branch changed count too. A lockfile change runs every check again.

So the narrower each check's `paths`, the less a fix round runs again. One `unit` check over the whole repository runs the whole
suite after every fix. One check per area runs only the areas that the fix reached.

## How

1. **List the packages and their internal dependencies.** Read what the repository uses:
   - JavaScript: the `workspaces` key of `package.json`, `pnpm-workspace.yaml`, `turbo.json`, `nx.json`. For each package, read its
     scripts and the other packages of the repository that it depends on.
   - Python: `pyproject.toml` (uv or poetry), and the test folders.
   - Go: `go.work`. Rust: the `[workspace]` table of `Cargo.toml`.
2. **Group the packages into areas** that change together and that a person thinks of as one part: the web apps, the services, the
   shared libraries. One check for many small services is fine.
3. **Give each area one check per kind** (typecheck, unit, integration) that runs only the packages of that area.
4. **Write each check's `paths`.** Name the folders of the area and each package that the area depends on. Add the root files that
   change every result (`turbo.json`, the lockfile, `tsconfig*.json`, `vitest.config.*`). A shared library that everything uses
   appears in the `paths` of every check. A change there runs nearly every check again, and that is correct.
5. **Keep a small, fast check without `paths`** only when it guards the whole repository (a guard script, a format check).
6. **Declare realistic `minutes`.** The checks budget of the `verifying` stage is at least the sum of the minutes plus half again.
   A check with no `paths` runs in the regression sweep only when its minutes are within `build.regression_full_suite_minutes`.
   Use CI's timings.

## Turbo filters

- **Quote every filter that has a glob or a `!`.** A check's `run` is a `sh -c` line. The shell expands an unquoted
  `--filter=./apps/lambdas/*` before turbo reads it. Write `--filter='./apps/lambdas/*'` and `--filter='!@scope/web'`.
- **Prove each filter with a dry run** before you write it down, and count what it selects. Do this when the repository has
  turbo installed (`node_modules/.bin/turbo`). Install nothing for it: without turbo, compare each filter with the package names.

  ```bash
  npx turbo run test:unit --filter='./apps/lambdas/*' --dry=json | jq '[.tasks[] | select(.command != "<NONEXISTENT>")] | length'
  ```

  The count includes the `build` entries that the filter pulls in (`dependsOn: ["^build"]`). Compare the counts of the area checks
  with the count of the same command without a filter. Together they must cover every package that has the script.
- Run the dry run through `sh -c '<the run line>'` once too, to see the quoting work as the machine runs it.

## Example (a turbo monorepo)

```yaml
checks:
  - name: typecheck (web)
    run: "npx turbo run check-types --filter=@acme/client --filter=@acme/admin"
    paths: ["apps/client/**", "apps/admin/**", "packages/**", "tsconfig*.json", "turbo.json", "yarn.lock"]
    minutes: 6
  - name: typecheck (server)
    run: "npx turbo run check-types --filter='!@acme/client' --filter='!@acme/admin'"
    paths: ["apps/services/**", "packages/**", "infra/**", "tsconfig*.json", "turbo.json", "yarn.lock"]
    minutes: 12
  - name: unit (services)
    run: "npx turbo run test:unit --filter='./apps/services/*' --concurrency=4"
    paths: ["apps/services/**", "packages/**", "infra/**", "vitest.config.*", "turbo.json", "yarn.lock"]
    minutes: 10
```

Write a comment above the checks that says they are split by area and why, so a maintainer keeps them split.
