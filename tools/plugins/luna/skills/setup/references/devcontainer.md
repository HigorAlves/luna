# The repository's sandbox image: `.devcontainer/`

Every setup ends with a devcontainer. It is the one definition of what the repository needs to run, and it stays in the repository.
The machine builds the container of each stage and each check from it.

## Which file to write

Read what the repository has first: `.devcontainer/devcontainer.json`, `.devcontainer.json` and `.devcontainer/luna/devcontainer.json`.

- **No devcontainer.** Write `.devcontainer/devcontainer.json` and `.devcontainer/Dockerfile`.
- **A devcontainer that the machine applies whole.** It has only `image`, or `build.dockerfile` with `context` and `args`, and
  `containerEnv`. Fields that only an editor reads (`name`, `customizations`, `forwardPorts`) do not count. Keep it. Change it only when a check needs a tool, a version or an env value that it lacks. Write a changed
  base as a Dockerfile (`FROM <image>`), not as `image`: a draft proof builds a Dockerfile, and a new `image` waits for its merge.
- **A devcontainer with a field that the machine does not apply.** Leave it as it is: people open it in their editors. Write
  `.devcontainer/luna/devcontainer.json` and `.devcontainer/luna/Dockerfile` beside it. The machine reads the `luna` one first.

## What the machine does with it

- It reads `.devcontainer/luna/devcontainer.json`, then `.devcontainer/devcontainer.json`, then `.devcontainer.json`. JSONC is fine.
- A ticket reads the file from the default branch of the person's repository. A file on another branch waits for its merge.
- A draft proof reads the file at the commit under proof. So a setup is proven before any merge.
- `sandbox.image.base` in the settings wins over the devcontainer. Leave it out of `luna.yaml`.
- `image` is a base that the person approves. `build.dockerfile` (with `context` and `args`) is used when there is no `image`.
- **Nothing builds until the person approves the Dockerfile.** The approval covers the exact file, the sorted `build.args`, the
  context path and the ignore file. Any edit asks again.
- An approved file stays approved on every branch. So the merge needs no second approval.
- The build runs with open network access and no secrets. The machine then adds its own layer on top.
- `containerEnv` (plain strings) reaches the repository's install, checks and app, **not the agent stages**. A Dockerfile `ENV` is in
  the image, so every container gets it.
- These fields are not applied: `features`, the lifecycle commands (`postCreateCommand` and the rest), `mounts`, `runArgs`,
  `remoteUser`, `containerUser` and `dockerComposeFile`.

## What to write

`devcontainer.json`:

```jsonc
{
  "name": "<repo> (Luna sandbox)",
  // The context is the repository root, so the Dockerfile can copy the lockfiles.
  "build": { "dockerfile": "Dockerfile", "context": ".." }
}
```

In `.devcontainer/luna/`, the repository root is `"context": "../.."`.

`Dockerfile`:

1. **Pin the toolchain** to the version that CI and production use (`FROM python:3.11.15-bookworm`, `FROM node:22.12-bookworm`).
   The base must be Linux with glibc 2.31 or newer, the machine's architecture, a shell and git. An Alpine base does not work.
2. **Add the system tools that the tests call**, at the version their service needs (`postgresql-client-18` for a `postgres:18`
   service). Use the PGDG apt repository when Debian's version is older.
3. **Put CI's test env as `ENV`**: the values that CI's workflow sets for the test job. Then an agent that runs one test file sees
   what CI sees. Write **only values that CI itself commits** (dummy keys, `ENV=testing`). Never write a real secret: the file is
   committed, and the build has no secrets. A value that a service gives (a database URL) goes in the service's `exports`.
4. **Install the dependencies from the lockfiles alone.** Copy them in before anything else, so the layer is cached until a lockfile
   changes:

   ```dockerfile
   COPY requirements.txt requirements-dev.txt /tmp/requirements/
   RUN pip install -r /tmp/requirements/requirements-dev.txt
   ```

   The machine still installs in each clone. This layer makes that install fast.

`Dockerfile.dockerignore` beside the Dockerfile, **when the repository's root `.dockerignore` hides a file that the image needs**
(often the lockfiles or `requirements*.txt`). It replaces the root file for this build. Allow only what the Dockerfile copies:

```
*
!requirements.txt
!requirements-dev.txt
```

## Translate what the machine does not apply

| In the devcontainer | Write instead |
|---|---|
| `features` for a language (`node`, `python`, `go`, `rust`, `java`) | A base image of that language at the pinned version, or the tool's own install lines |
| `features` for a CLI (`github-cli`, `aws-cli`, `terraform`) | The CLI's apt or download lines in the Dockerfile |
| `docker-in-docker`, `docker-outside-of-docker` | Nothing: no container has Docker inside. A test that needs it reads a service's URL instead |
| `postCreateCommand`, `onCreateCommand`, `updateContentCommand` | `sandbox.prepare` lines in `luna.yaml`, 10 at most. Not the install of dependencies: the machine installs from the lockfile |
| `postStartCommand`, `postAttachCommand` | Nothing, unless a check needs it. Then a `sandbox.prepare` line |
| `dockerComposeFile` with services | `services` in `luna.yaml`, each with `ready` and `exports` |
| `remoteUser`, `containerUser` | Nothing: the machine runs each container as its own user |
| `mounts`, `runArgs` | Nothing. Say in the PR what was left out |
| `containerEnv` with `${localEnv:NAME}` | A throwaway value as `ENV`, or a secret's name in the settings |

## The approval and the build

A setup never approves an image: the approval trusts the image with a stage's credential.

1. A proof of the branch answers `blocked`, with the Dockerfile's path and key, while the file has no approval.
2. The person approves it in Luna, where they approve any image.
3. The next proof builds the image and runs the checks in it. A build that fails says why: correct the Dockerfile. An edit changes
   the key, so the approval is asked again.
