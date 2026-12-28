---
type: regex
target: { source: file, path: .devcontainer/Dockerfile }
pattern: '(?:^|\n)\s*FROM\s+(?:--\S+\s+)*\S*(?:golang|go):(?:\d+-)?1\.23(?![\w.-]*alpine)|(?:^|\n)\s*ARG\s+\w*GO\w*=["'']?1\.23\b'
---
