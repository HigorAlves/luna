---
max_turns: 50
timeout_seconds: 900
allowed_tools: [Skill, Read, Glob, Grep, TodoWrite, Bash, Write, Edit]
disallowed_tools: [Agent]
---

Run /luna:setup prove on this repository. The setup is on the branch luna/setup, and that branch is checked out.

I cannot answer a question while you work.
Do not push, and do not open a PR. Tell me what is left for me to do.

This checkout has no dependencies installed, and it has no network.
