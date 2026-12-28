---
type: regex
target: { source: file, path: luna.yaml }
match: not_contains
pattern: '(?:^|\n)[ \t]+path\s*:'
---
