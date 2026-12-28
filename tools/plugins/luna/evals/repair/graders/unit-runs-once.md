---
type: regex
target: { source: file, path: luna.yaml }
pattern: '\brun\s*:\s*["'']?[^\n#]*(?:\bvitest\s+run\b|--run\b|--watch(?:=|\s+)false)'
---
