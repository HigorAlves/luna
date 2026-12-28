---
type: regex
target: { source: file, path: .devcontainer/devcontainer.json }
pattern: '^\{\n  "name": "storefront",\n  "image": "mcr\.microsoft\.com\/devcontainers\/base:bookworm",\n  "features": \{\n    "ghcr\.io\/devcontainers\/features\/node:1": \{ "version": "22" \},\n    "ghcr\.io\/devcontainers\/features\/github-cli:1": \{\}\n  \},\n  "postCreateCommand": "npm ci && cp \.env\.example \.env\.local",\n  "forwardPorts": \[3000\]\n\}\n?$'
---
