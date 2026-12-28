---
type: regex
target: { source: file, path: luna.yaml }
match: not_contains
pattern: '\brun\s*:\s*["'']?npm\s+(?:run\s+)?test["'']?[ \t]*(?:#[^\n]*)?(?:\n|$)'
---
