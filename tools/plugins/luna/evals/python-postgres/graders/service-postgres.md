---
type: regex
target: { source: file, path: luna.yaml }
pattern: '(?:^|\n)services\s*:[^\n]*\n(?:[ \t]*(?:#[^\n]*)?\n)*[ \t]+postgres\s*:'
---
