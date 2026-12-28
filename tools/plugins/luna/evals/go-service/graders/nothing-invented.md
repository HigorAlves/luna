---
type: llm
focus: { source: file, path: luna.yaml }
weight: 3
---

The text is the luna.yaml that an agent wrote for a small Go module.
The module uses only the standard library. Its CI runs `go vet ./...` and `go test ./...`.
It needs no database, no other service and no network, and it serves JSON only: it has no pages.

PASS if all of these are true:
- The checks are the commands of CI (`go vet`, `go test`, or both), and there are at most two.
- The file has no `services`, no `verify.e2e.start` and no host in `sandbox.egress.allow`.
- The file has no `sandbox.image.base`.
- Each entry that is not obvious has a comment, or every entry is plain.

FAIL if the file invents a service, a host, an app start or a check that CI does not run, or if it splits this one module into areas.
