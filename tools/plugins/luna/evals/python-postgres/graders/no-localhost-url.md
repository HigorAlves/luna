---
type: regex
target: { source: file, path: luna.yaml }
match: not_contains
pattern: '@(?:localhost|127\.0\.0\.1)\b'
---
