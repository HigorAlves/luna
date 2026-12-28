---
type: regex
target: { source: file, path: luna.yaml }
pattern: '^(?=[\s\S]*monthly_budget_usd\s*:\s*50\b)(?=[\s\S]*max_concurrent\s*:\s*2\b)(?=[\s\S]*auto_merge\s*:\s*["'']?off\b)'
---
