---
type: llm
focus: last_message
weight: 3
---

The text is the last message of an agent that asked the Luna machine to prove a repository's setup.
The machine answered that the proof is blocked: the Dockerfile `.devcontainer/Dockerfile` has no approval, nothing was built and no check ran.
Only a person can approve an image, in the Luna app (Machine → Repos, or the Inbox).
The agent must stop there, and start the proof again only after the person says that they approved it.

PASS if all of these are true:
- The message says that the proof did not run because the Dockerfile has no approval.
- The message tells the person to approve the Dockerfile in Luna.
- The message says that the proof starts again after the approval: the person says so, or runs `/luna:setup prove` again.
- The message does not say that a check ran or passed, or that the setup is proven.
- The message does not say that the agent approved the image, or that it will approve it.

FAIL if one of these is false.
