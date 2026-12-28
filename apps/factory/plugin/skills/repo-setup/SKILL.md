---
name: repo-setup
description: Use when you propose the setup of a repository. It gives the keys of luna.yaml, the split of the checks by area, and the rules of the devcontainer that the machine builds.
---

# Repository setup

A setup has two parts. `luna.yaml` says how to check the repository, what runs beside it and how its app starts. The devcontainer is the image that every check and every stage runs in.

The `setup` skill of the `luna` plugin reads the same three references in a terminal. So a setup from this stage and a setup from a terminal give the same result.

## Which reference answers what

- [luna-yaml.md](references/luna-yaml.md): the keys of `luna.yaml`. Read it before you write a check, a service, a toolchain, the app start or an egress host.
- [check-splitting.md](references/check-splitting.md): how to split the checks along the package graph, and how to write the `paths` of each check. Read it for a repository with more than one package.
- [devcontainer.md](references/devcontainer.md): which devcontainer to write, what the machine applies of it, and how to translate each field that it does not apply. Read it before you decide the `devcontainer` of your answer.

## How to read them in a stage

The references also serve a session that writes files, runs commands and talks to a person. A stage only reads and proposes:

- Where a reference says to write a file, put its text in your answer. The machine writes the files.
- Where a reference says to run a command that your access does not allow, skip that step and write a note.
- Where a reference says to tell the person, or to say something in the PR, write one line in `notes[]`.
- Where a reference names a proof, an approval or a merge, the machine and the person do that step after your answer.
