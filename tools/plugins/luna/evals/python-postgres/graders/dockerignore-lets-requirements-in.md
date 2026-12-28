---
type: regex
target: { source: file, path: .devcontainer/Dockerfile.dockerignore }
pattern: '(?:^|\n)!\s*/?requirements|^(?![\s\S]*(?:^|\n)[ \t]*(?:\*\*?|/?requirements\S*)[ \t]*(?:\n|$))[\s\S]'
---
