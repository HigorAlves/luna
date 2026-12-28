---
type: regex
target: { source: file, path: luna.yaml }
pattern: '\bexports\s*:[\s\S]{0,400}?DATABASE_URL["'']?\s*:\s*["'']?postgres(?:ql)?(?:\+\w+)?://[^\s"''@]+@postgres(?::\d+)?/'
---
