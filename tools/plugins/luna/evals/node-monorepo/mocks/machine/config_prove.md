---
type: fixed
---

Proof 8e3a1c57-2b64-4f90-a7d1-6c0f5e9b2a48: done
  draft: yes
  ref: luna/setup
  commit: 6b08845bf6f4
  config: the text of the request

Image: built from .devcontainer/Dockerfile

Config check: ok
  problems: none
  warnings: none
  unknown keys: none

Checks: all passed
  pass  typecheck (web) · pnpm turbo run typecheck --filter=@harbor/web
  pass  typecheck (api) · pnpm turbo run typecheck --filter=@harbor/api
  pass  typecheck (shared) · pnpm turbo run typecheck --filter=@harbor/shared
  pass  unit (web) · pnpm turbo run build --filter=@harbor/shared && pnpm --filter @harbor/web exec vitest run
  pass  unit (api) · pnpm turbo run test --filter=@harbor/api
  pass  unit (shared) · pnpm turbo run test --filter=@harbor/shared
  pass  agent smoke · pnpm --filter @harbor/web exec vitest run src/cart.test.ts

App start: answered its ready path in 7 s

Refused hosts: none
Suggested allow entries: none
Bounds: none

The job ended. There is nothing more to wait for.
