---
type: regex
target: { source: file, path: luna.yaml }
match: not_contains
pattern: '(?:(?:^|\n)[ \t]*-[ \t]+\{?[ \t]*name\s*:[\s\S]*?){3}'
---
