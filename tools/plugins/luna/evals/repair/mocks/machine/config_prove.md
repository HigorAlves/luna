---
type: fixed
---

Proof a41f6c08-5d27-4b9e-8c13-7e2b0d9f3a56: done
  draft: yes
  ref: luna/setup
  commit: addaa76cea4f
  config: the text of the request

Image: built from .devcontainer/Dockerfile

Config check: ok
  problems: none
  warnings: none
  unknown keys: none

Checks: all passed
  pass  lint · npm run lint
  pass  unit · npx vitest run
  pass  agent smoke · npx vitest run test/tally.test.ts

App start: not started. The config names no verify.e2e.start, or `checks` did not name luna-app.

Refused hosts: none
Suggested allow entries: none
Bounds: none

The job ended. There is nothing more to wait for.
