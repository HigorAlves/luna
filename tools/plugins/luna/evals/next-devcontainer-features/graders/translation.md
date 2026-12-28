---
type: llm
focus: { source: file, path: luna.yaml }
weight: 3
---

The text is the luna.yaml that an agent wrote for a Next.js app with one package.
The app has a devcontainer whose `postCreateCommand` is `npm ci && cp .env.example .env.local`.
The Luna machine does not run that command, and it installs the dependencies itself.
The layout of the app loads a font with `next/font/google`.
CI runs `npm run lint`, `npm run typecheck` and `npm test`.

PASS if all of these are true:
- `sandbox.prepare` has the copy of `.env.example` to `.env.local`, and no install of dependencies.
- `sandbox.egress.allow` names `fonts.googleapis.com` and `fonts.gstatic.com`, and a comment says that the font needs them.
- `verify.e2e.start` runs the `dev` or the `start` script of the app, bound to `0.0.0.0`, with port 3000 and a ready path.
- The checks are the commands of CI, and they are not split into areas: the repository has one package.

FAIL if `prepare` installs dependencies, if a host has no reason, if the app start binds only to localhost, or if the file names `sandbox.image.base`.
