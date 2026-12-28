---
type: regex
target: { source: file, path: luna.yaml }
pattern: '^(?=[\s\S]*monthly_budget_usd\s*:\s*40\b)(?=[\s\S]*max_concurrent\s*:\s*1\b)(?=[\s\S]*auto_approve_plan_minutes\s*:\s*15\b)(?=[\s\S]*auto_merge\s*:\s*["'']?off\b)'
---
