---
type: regex
target: { source: file, path: .devcontainer/Dockerfile }
pattern: '(?:^|\n)\s*FROM\s+(?:--\S+\s+)*\S*node:(?:\d+-)?20(?![\w.-]*alpine)|(?:^|\n)\s*ARG\s+\w*NODE\w*=["'']?20\b'
---
