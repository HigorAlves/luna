---
type: regex
target: { source: file, path: .devcontainer/Dockerfile }
pattern: '(?:^|\n)\s*FROM\s+(?:--\S+\s+)*\S*python:(?:\d+-)?3\.12(?![\w.-]*alpine)|(?:^|\n)\s*ARG\s+\w*PYTHON\w*=["'']?3\.12\b'
---
