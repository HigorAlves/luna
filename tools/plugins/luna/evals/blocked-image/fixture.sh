#!/usr/bin/env bash
# The fixture of this case: "pennies", a small Node library whose Luna setup
# is ready on the branch luna/setup and waits for its proof. The case is about
# a proof that the machine blocks, so the setup itself has no fault.
# It writes files and two commits. It installs nothing and it uses no network.
set -euo pipefail

# Fixed dates give the same commits on every run.
export GIT_AUTHOR_DATE="2026-11-08T09:00:00Z" GIT_COMMITTER_DATE="2026-11-08T09:00:00Z"

git init -q -b main
# The run has an empty home folder, and a commit needs an identity.
git config user.name "Fixture"
git config user.email "fixture@example.test"
git config commit.gpgsign false
# The machine names a repository by its GitHub remote. No GitHub account can have this owner name
# (two hyphens in a row), so no push can reach a real repository.
git remote add origin https://github.com/luna--evals/pennies.git

mkdir -p .github/workflows src test

cat > README.md <<'EOF'
# pennies

A library that splits an amount of money into equal parts, with no cent lost. It has no dependency, no pages and no server.

## Develop

Node 22 (`.nvmrc`). The tests use Node's own test runner.

```bash
npm test
```
EOF

printf '22\n' > .nvmrc

cat > package.json <<'EOF'
{
  "name": "pennies",
  "version": "2.0.1",
  "private": true,
  "type": "module",
  "exports": "./src/pennies.js",
  "engines": { "node": ">=22" },
  "scripts": {
    "test": "node --test"
  }
}
EOF

cat > .github/workflows/ci.yml <<'EOF'
name: CI
on:
  pull_request:
  push:
    branches: [main]

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 22
      - run: npm test
EOF

cat > src/pennies.js <<'EOF'
/** Splits `cents` into `parts` shares that differ by one cent at most. The first shares get the cents left over. */
export function split(cents, parts) {
  if (!Number.isInteger(cents) || !Number.isInteger(parts) || parts < 1) throw new RangeError("split needs whole cents and one part or more");
  const share = Math.trunc(cents / parts);
  const left = cents - share * parts;
  return Array.from({ length: parts }, (_, i) => share + (i < left ? 1 : 0));
}
EOF

cat > test/pennies.test.js <<'EOF'
import assert from "node:assert/strict";
import { test } from "node:test";

import { split } from "../src/pennies.js";

test("the shares add up to the amount", () => {
  assert.deepEqual(split(1000, 3), [334, 333, 333]);
});

test("one part is the whole amount", () => {
  assert.deepEqual(split(999, 1), [999]);
});

test("a part of a cent is refused", () => {
  assert.throws(() => split(10.5, 2), RangeError);
});
EOF

git add -A
git commit -q -m "chore: the pennies library"

# The setup, as an earlier run of the skill left it: written and committed on
# the branch, and not yet proven.
export GIT_AUTHOR_DATE="2026-11-09T09:00:00Z" GIT_COMMITTER_DATE="2026-11-09T09:00:00Z"
git switch -q -c luna/setup
mkdir -p .devcontainer

cat > luna.yaml <<'EOF'
# luna.yaml: how Luna runs this repo.
checks:
  - name: unit
    run: node --test             # Node's own test runner, as `npm test` runs it: it runs once
    minutes: 1
toolchains: { node: "22" }       # .nvmrc and CI; the Dockerfile pins the same
policy:
  qa: none                       # a library: it has no pages
  monthly_budget_usd: 20
  max_concurrent: 1
ship:
  auto_merge: off
EOF

cat > .devcontainer/devcontainer.json <<'EOF'
{
  "name": "pennies (Luna sandbox)",
  // The context is the repository root.
  "build": { "dockerfile": "Dockerfile", "context": ".." }
}
EOF

cat > .devcontainer/Dockerfile <<'EOF'
# The image of Luna's sandbox for this repository. CI and .nvmrc use Node 22.
FROM node:22.12-bookworm
EOF

cat > AGENTS.md <<'EOF'
# Agents

## Luna

- Run one test file with `node --test test/pennies.test.js`, from the repository root.
- The tests need no env, no service and no install.
EOF

git add -A
git commit -q -m "chore: set Luna up on this repository"
