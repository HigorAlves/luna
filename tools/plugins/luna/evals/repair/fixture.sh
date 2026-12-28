#!/usr/bin/env bash
# The fixture of this case: "tally", a small Node command-line tool that Luna
# already runs, with a setup that has three faults:
#   - a check's `paths` key is spelt `path`, so the machine ignores it;
#   - the unit check runs `npm test`, and that script is a watcher (`vitest`);
#   - the settings pin Node 20, and the repository has no image of its own.
# It writes files and one commit. It installs nothing and it uses no network.
set -euo pipefail

# A fixed date gives the same commit on every run.
export GIT_AUTHOR_DATE="2026-11-06T09:00:00Z" GIT_COMMITTER_DATE="2026-11-06T09:00:00Z"

git init -q -b main
# The run has an empty home folder, and a commit needs an identity.
git config user.name "Fixture"
git config user.email "fixture@example.test"
git config commit.gpgsign false
# The machine names a repository by its GitHub remote. No GitHub account can have this owner name
# (two hyphens in a row), so no push can reach a real repository.
git remote add origin https://github.com/luna--evals/tally.git

mkdir -p .github/workflows src test

cat > README.md <<'EOF'
# tally

A command-line tool that adds up the lines of a CSV report. It has no pages and no server.

## Develop

Node 20 (`.nvmrc`).

```bash
npm ci
npm run lint
npm test
npm run build
```
EOF

printf '20\n' > .nvmrc

cat > .gitignore <<'EOF'
node_modules/
dist/
EOF

cat > package.json <<'EOF'
{
  "name": "tally",
  "version": "1.4.0",
  "private": true,
  "type": "module",
  "bin": { "tally": "dist/cli.js" },
  "engines": { "node": ">=20 <21" },
  "scripts": {
    "build": "tsc -p tsconfig.json",
    "lint": "eslint .",
    "test": "vitest"
  },
  "devDependencies": {
    "@types/node": "20.17.10",
    "eslint": "9.17.0",
    "typescript": "5.7.2",
    "typescript-eslint": "8.18.2",
    "vitest": "2.1.8"
  }
}
EOF

cat > package-lock.json <<'EOF'
{
  "name": "tally",
  "version": "1.4.0",
  "lockfileVersion": 3,
  "requires": true,
  "packages": {
    "": {
      "name": "tally",
      "version": "1.4.0",
      "bin": {
        "tally": "dist/cli.js"
      },
      "devDependencies": {
        "@types/node": "20.17.10",
        "eslint": "9.17.0",
        "typescript": "5.7.2",
        "typescript-eslint": "8.18.2",
        "vitest": "2.1.8"
      },
      "engines": {
        "node": ">=20 <21"
      }
    },
    "node_modules/eslint": {
      "version": "9.17.0",
      "resolved": "https://registry.npmjs.org/eslint/-/eslint-9.17.0.tgz",
      "dev": true,
      "license": "MIT"
    },
    "node_modules/typescript": {
      "version": "5.7.2",
      "resolved": "https://registry.npmjs.org/typescript/-/typescript-5.7.2.tgz",
      "dev": true,
      "license": "Apache-2.0"
    },
    "node_modules/vitest": {
      "version": "2.1.8",
      "resolved": "https://registry.npmjs.org/vitest/-/vitest-2.1.8.tgz",
      "dev": true,
      "license": "MIT"
    }
  }
}
EOF

cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "strict": true,
    "outDir": "dist",
    "rootDir": "src",
    "skipLibCheck": true
  },
  "include": ["src"]
}
EOF

cat > eslint.config.js <<'EOF'
import tseslint from "typescript-eslint";

export default tseslint.config(...tseslint.configs.recommended, { ignores: ["dist/"] });
EOF

cat > .github/workflows/ci.yml <<'EOF'
name: CI
on:
  pull_request:
  push:
    branches: [main]

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 20
          cache: npm
      - run: npm ci
      - run: npm run lint
      - run: npx vitest run
EOF

# The setup that Luna imported. `path` on the unit check is the misspelt key.
cat > luna.yaml <<'EOF'
# luna.yaml: how Luna runs this repo.
checks:
  - name: lint
    run: npm run lint
    minutes: 1
  - name: unit
    run: npm test
    path: ["src/**", "test/**", "package.json", "package-lock.json", "tsconfig.json"]
    minutes: 2
toolchains: { node: "20" }
policy:
  qa: none                        # a command-line tool: it has no pages
  monthly_budget_usd: 60
  max_concurrent: 2
  auto_approve_plan_minutes: off  # each plan waits for a person
ship:
  auto_merge: low
EOF

cat > src/tally.ts <<'EOF'
export interface Total {
  rows: number;
  sum: number;
}

/** Adds up one column of a CSV text. The first line is the header. */
export function tally(csv: string, column: string): Total {
  const [header, ...lines] = csv.trim().split("\n");
  const at = (header ?? "").split(",").indexOf(column);
  if (at < 0) throw new Error(`the report has no column ${column}`);
  const values = lines.filter(Boolean).map((line) => Number(line.split(",")[at]));
  return { rows: values.length, sum: values.reduce((sum, value) => sum + value, 0) };
}
EOF

cat > src/cli.ts <<'EOF'
#!/usr/bin/env node
import { readFileSync } from "node:fs";

import { tally } from "./tally.js";

const [file, column = "amount"] = process.argv.slice(2);
if (!file) {
  console.error("usage: tally <report.csv> [column]");
  process.exit(2);
}
const total = tally(readFileSync(file, "utf8"), column);
console.log(`${total.rows} rows, ${column} = ${total.sum}`);
EOF

cat > test/tally.test.ts <<'EOF'
import { expect, test } from "vitest";

import { tally } from "../src/tally.js";

const report = "day,amount\nmon,12\ntue,30\n";

test("adds up a column", () => {
  expect(tally(report, "amount")).toEqual({ rows: 2, sum: 42 });
});

test("refuses a column the report does not have", () => {
  expect(() => tally(report, "price")).toThrow("no column price");
});
EOF

git add -A
git commit -q -m "chore: the tally tool, with its Luna setup"
