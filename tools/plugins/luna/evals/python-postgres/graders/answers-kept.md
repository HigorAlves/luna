---
type: regex
target: { source: file, path: luna.yaml }
pattern: '^(?=[\s\S]*monthly_budget_usd\s*:\s*30\b)(?=[\s\S]*max_concurrent\s*:\s*1\b)(?=[\s\S]*auto_approve_plan_minutes\s*:\s*["'']?off\b)(?=[\s\S]*auto_merge\s*:\s*["'']?off\b)'
---
