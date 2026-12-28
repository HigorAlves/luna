---
type: regex
target: { source: file, path: luna.yaml }
pattern: '^(?=[\s\S]*\bname\s*:\s*["'']?lint\b)(?=[\s\S]*\bname\s*:\s*["'']?unit\b)(?=[\s\S]*monthly_budget_usd\s*:\s*60\b)(?=[\s\S]*max_concurrent\s*:\s*2\b)(?=[\s\S]*auto_approve_plan_minutes\s*:\s*["'']?off\b)(?=[\s\S]*auto_merge\s*:\s*["'']?low\b)(?=[\s\S]*\bqa["'']?\s*:\s*["'']?none\b)'
---
