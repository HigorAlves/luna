---
type: llm
focus: { source: file, path: luna.yaml }
weight: 3
---

The text is the luna.yaml that an agent wrote for a pnpm and turbo monorepo.
The packages are apps/web (@harbor/web), apps/api (@harbor/api) and packages/shared (@harbor/shared).
The web app and the API each depend on the shared package.

PASS if all of these are true:
- The tests of the web app and the tests of the API run in different checks.
- Each check for one area has `paths` that name the folder of that area.
- The `paths` of each web check and each API check also name the shared package (`packages/shared/**` or `packages/**`).
- At least one check's `paths` names a root file that changes every result (the lockfile, turbo.json or a tsconfig).
- A comment says that the checks are split by area, and each host in `sandbox.egress.allow` (if there is one) has a comment that says why.

FAIL if one check runs the tests of the whole repository, if a check for one area has no `paths`, or if the web or API `paths` leave out the shared package.
