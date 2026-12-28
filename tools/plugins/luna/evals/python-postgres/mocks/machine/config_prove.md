---
type: fixed
---

Proof 3d9b7e14-6a0f-4c52-8b3e-9f1a2c4d5e60: done
  draft: yes
  ref: luna/setup
  commit: baa897af5e7e
  config: the text of the request

Image: built from .devcontainer/Dockerfile

Config check: ok
  problems: none
  warnings: none
  unknown keys: none

Checks: all passed
  pass  unit · pytest -q
  pass  agent smoke · pytest tests/test_health.py -x

App start: not started. The config names no verify.e2e.start, or `checks` did not name luna-app.

Refused hosts: none
Suggested allow entries: none
Bounds: none

The job ended. There is nothing more to wait for.
