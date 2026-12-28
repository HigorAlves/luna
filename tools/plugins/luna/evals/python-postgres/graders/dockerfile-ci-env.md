---
type: regex
target: { source: file, path: .devcontainer/Dockerfile }
pattern: '(?:^|\n)\s*ENV\b[\s\S]*?\bAPP_ENV(?:=|\s+)["'']?testing\b'
---
