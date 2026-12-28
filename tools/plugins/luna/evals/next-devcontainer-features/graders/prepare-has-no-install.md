---
type: regex
target: { source: file, path: luna.yaml }
match: not_contains
pattern: '(?:^|\n)[ \t]*-[ \t]+["'']?[^\n#]*\bnpm\s+(?:ci|install|i)\b'
---
