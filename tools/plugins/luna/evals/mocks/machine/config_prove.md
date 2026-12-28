---
type: fixed
---

Proof 5b0e6f2a-93c1-4d7e-8a54-1f2c9d0e7b36: done
  draft: yes
  ref: luna/setup
  commit: 873ed2cd86da
  config: the text of the request

Image: built from .devcontainer/Dockerfile

Config check: ok
  problems: none
  warnings: none
  unknown keys: none

Checks: all passed
  pass  vet · go vet ./...
  pass  test · go test ./...
  pass  agent smoke · go test ./internal/tide

App start: not started. The config names no verify.e2e.start, or `checks` did not name luna-app.

Refused hosts: none
Suggested allow entries: none
Bounds: none

The job ended. There is nothing more to wait for.
