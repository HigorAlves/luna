---
type: regex
target: { source: file, path: .devcontainer/luna/Dockerfile }
pattern: '(?:^|\n)\s*FROM\s+(?:--\S+\s+)*\S*node:(?:\d+-)?22(?![\w.-]*alpine)|(?:^|\n)\s*ARG\s+\w*NODE\w*=["'']?22\b'
---
