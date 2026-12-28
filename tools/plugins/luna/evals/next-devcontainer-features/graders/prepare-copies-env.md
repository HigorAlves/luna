---
type: regex
target: { source: file, path: luna.yaml }
pattern: '\bprepare\s*:[\s\S]{0,400}?\bcp\s+\.env\.example\s+\.env\.local\b'
---
