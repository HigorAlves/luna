#!/usr/bin/env bash
# The fixture of this case: "harbor", a pnpm and turbo monorepo with a web app,
# an API and one shared package. It writes files and one commit. It installs
# nothing and it uses no network.
set -euo pipefail

# A fixed date gives the same commit on every run.
export GIT_AUTHOR_DATE="2026-11-02T09:00:00Z" GIT_COMMITTER_DATE="2026-11-02T09:00:00Z"

git init -q -b main
# The run has an empty home folder, and a commit needs an identity.
git config user.name "Fixture"
git config user.email "fixture@example.test"
git config commit.gpgsign false
# The machine names a repository by its GitHub remote. No GitHub account can have this owner name
# (two hyphens in a row), so no push can reach a real repository.
git remote add origin https://github.com/luna--evals/harbor.git

mkdir -p .github/workflows apps/web/src apps/api/src packages/shared/src

cat > package.json <<'EOF'
{
  "name": "harbor",
  "private": true,
  "packageManager": "pnpm@9.15.4",
  "engines": { "node": ">=22 <23" },
  "scripts": {
    "dev": "turbo run dev",
    "build": "turbo run build",
    "typecheck": "turbo run typecheck",
    "test": "turbo run test"
  },
  "devDependencies": {
    "turbo": "2.3.3",
    "typescript": "5.7.2"
  }
}
EOF

cat > pnpm-workspace.yaml <<'EOF'
packages:
  - "apps/*"
  - "packages/*"
EOF

cat > turbo.json <<'EOF'
{
  "$schema": "https://turbo.build/schema.json",
  "tasks": {
    "build": { "dependsOn": ["^build"], "outputs": ["dist/**"] },
    "typecheck": { "dependsOn": ["^build"] },
    "test": { "dependsOn": ["^build"] },
    "dev": { "cache": false, "persistent": true }
  }
}
EOF

cat > tsconfig.base.json <<'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "ESNext",
    "moduleResolution": "Bundler",
    "strict": true,
    "skipLibCheck": true,
    "esModuleInterop": true
  }
}
EOF

printf '22\n' > .nvmrc

cat > .gitignore <<'EOF'
node_modules/
dist/
.turbo/
coverage/
EOF

cat > README.md <<'EOF'
# harbor

A small shop: a web app, an API, and the code they share.

| Folder | Package | What |
|---|---|---|
| `apps/web` | `@harbor/web` | The shop's pages (Vite and React) |
| `apps/api` | `@harbor/api` | The orders API (Node's own HTTP server) |
| `packages/shared` | `@harbor/shared` | Money and order types, used by both apps |

## Develop

Node 22 (`.nvmrc`) and pnpm 9.

```bash
pnpm install
pnpm dev          # the web app on http://localhost:5173, the API on http://localhost:8787
pnpm typecheck
pnpm test
```

Both apps build the shared package first (`turbo.json`).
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
      - uses: pnpm/action-setup@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 22
          cache: pnpm
      - run: pnpm install --frozen-lockfile
      - run: pnpm turbo run typecheck
      - run: pnpm turbo run test
EOF

cat > pnpm-lock.yaml <<'EOF'
lockfileVersion: '9.0'

settings:
  autoInstallPeers: true
  excludeLinksFromLockfile: false

importers:

  .:
    devDependencies:
      turbo:
        specifier: 2.3.3
        version: 2.3.3
      typescript:
        specifier: 5.7.2
        version: 5.7.2

  apps/api:
    dependencies:
      '@harbor/shared':
        specifier: workspace:*
        version: link:../../packages/shared
    devDependencies:
      '@types/node':
        specifier: 22.10.5
        version: 22.10.5
      tsx:
        specifier: 4.19.2
        version: 4.19.2
      vitest:
        specifier: 2.1.8
        version: 2.1.8(@types/node@22.10.5)(jsdom@25.0.1)

  apps/web:
    dependencies:
      '@harbor/shared':
        specifier: workspace:*
        version: link:../../packages/shared
      react:
        specifier: 19.0.0
        version: 19.0.0
      react-dom:
        specifier: 19.0.0
        version: 19.0.0(react@19.0.0)
    devDependencies:
      '@types/react':
        specifier: 19.0.2
        version: 19.0.2
      '@types/react-dom':
        specifier: 19.0.2
        version: 19.0.2(@types/react@19.0.2)
      '@vitejs/plugin-react':
        specifier: 4.3.4
        version: 4.3.4(vite@6.0.7(@types/node@22.10.5))
      jsdom:
        specifier: 25.0.1
        version: 25.0.1
      vite:
        specifier: 6.0.7
        version: 6.0.7(@types/node@22.10.5)
      vitest:
        specifier: 2.1.8
        version: 2.1.8(@types/node@22.10.5)(jsdom@25.0.1)

  packages/shared:
    devDependencies:
      vitest:
        specifier: 2.1.8
        version: 2.1.8(@types/node@22.10.5)(jsdom@25.0.1)

packages:

  react@19.0.0:
    resolution: {integrity: sha512-V8AVnmPIICiWpGfm6GLzCR/W5FXLchHop40W4nXBmdlEceh16rCN8O8LNWm5bh5XUX91fh7KpA+W0TgMKmgTpQ==}
    engines: {node: '>=0.10.0'}

  turbo@2.3.3:
    resolution: {integrity: sha512-DUHWQAcC8BTiUZDRzAYGvpSpGLiaOQPfYXlCieQbwUvmml/LRGIe3raKdrOPOoiX0DYlzxs2nH6BoWJoZrj8hA==}
    hasBin: true

  typescript@5.7.2:
    resolution: {integrity: sha512-i5t66RHxDvVN40HfDd1PsEThGNnlMCMT3jMUuoh9/0TaqWevNontacunWyN02LA9/fIbEWlcHZcgTKb9QoaLfg==}
    engines: {node: '>=14.17'}
    hasBin: true

snapshots:

  react@19.0.0: {}

  turbo@2.3.3: {}

  typescript@5.7.2: {}
EOF

# The web app. Its `test` script is a watcher: `vitest` with no `run`.
cat > apps/web/package.json <<'EOF'
{
  "name": "@harbor/web",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "typecheck": "tsc --noEmit",
    "test": "vitest"
  },
  "dependencies": {
    "@harbor/shared": "workspace:*",
    "react": "19.0.0",
    "react-dom": "19.0.0"
  },
  "devDependencies": {
    "@types/react": "19.0.2",
    "@types/react-dom": "19.0.2",
    "@vitejs/plugin-react": "4.3.4",
    "jsdom": "25.0.1",
    "vite": "6.0.7",
    "vitest": "2.1.8"
  }
}
EOF

cat > apps/web/tsconfig.json <<'EOF'
{
  "extends": "../../tsconfig.base.json",
  "compilerOptions": { "jsx": "react-jsx", "lib": ["ES2022", "DOM"], "noEmit": true },
  "include": ["src"]
}
EOF

cat > apps/web/vite.config.ts <<'EOF'
import react from "@vitejs/plugin-react";
import { defineConfig } from "vitest/config";

export default defineConfig({
  plugins: [react()],
  server: { port: 5173 },
  test: { environment: "jsdom" },
});
EOF

cat > apps/web/index.html <<'EOF'
<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Harbor</title>
  </head>
  <body>
    <div id="root"></div>
    <script type="module" src="/src/main.tsx"></script>
  </body>
</html>
EOF

cat > apps/web/src/main.tsx <<'EOF'
import { createRoot } from "react-dom/client";

import { App } from "./App";

createRoot(document.getElementById("root")!).render(<App />);
EOF

cat > apps/web/src/App.tsx <<'EOF'
import { formatMoney } from "@harbor/shared";

import { cartTotal } from "./cart";

const cart = [
  { name: "Rope, 10 m", cents: 1850, count: 2 },
  { name: "Lantern", cents: 4200, count: 1 },
];

export function App() {
  return (
    <main>
      <h1>Harbor</h1>
      <ul>
        {cart.map((line) => (
          <li key={line.name}>
            {line.count} × {line.name}
          </li>
        ))}
      </ul>
      <p>Total: {formatMoney(cartTotal(cart))}</p>
    </main>
  );
}
EOF

cat > apps/web/src/cart.ts <<'EOF'
export interface CartLine {
  name: string;
  cents: number;
  count: number;
}

export function cartTotal(lines: CartLine[]): number {
  return lines.reduce((sum, line) => sum + line.cents * line.count, 0);
}
EOF

cat > apps/web/src/cart.test.ts <<'EOF'
import { expect, test } from "vitest";

import { cartTotal } from "./cart";

test("adds each line by its count", () => {
  expect(cartTotal([{ name: "Rope", cents: 1850, count: 2 }, { name: "Lantern", cents: 4200, count: 1 }])).toBe(7900);
});

test("an empty cart costs nothing", () => {
  expect(cartTotal([])).toBe(0);
});
EOF

# The API. Its `test` script runs once.
cat > apps/api/package.json <<'EOF'
{
  "name": "@harbor/api",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "tsx watch src/server.ts",
    "build": "tsc -p tsconfig.json",
    "typecheck": "tsc --noEmit",
    "test": "vitest run"
  },
  "dependencies": {
    "@harbor/shared": "workspace:*"
  },
  "devDependencies": {
    "@types/node": "22.10.5",
    "tsx": "4.19.2",
    "vitest": "2.1.8"
  }
}
EOF

cat > apps/api/tsconfig.json <<'EOF'
{
  "extends": "../../tsconfig.base.json",
  "compilerOptions": { "outDir": "dist", "types": ["node"] },
  "include": ["src"]
}
EOF

cat > apps/api/src/server.ts <<'EOF'
import { createServer } from "node:http";

import { orderTotal } from "./orders.js";

const port = Number(process.env.PORT ?? 8787);

createServer((request, response) => {
  if (request.url === "/health") {
    response.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify({ ok: true }));
    return;
  }
  if (request.url === "/orders/sample") {
    const total = orderTotal([{ cents: 1850, count: 2 }, { cents: 4200, count: 1 }]);
    response.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify({ total }));
    return;
  }
  response.writeHead(404).end();
}).listen(port, () => console.log(`api on http://localhost:${port}`));
EOF

cat > apps/api/src/orders.ts <<'EOF'
import { type Money, money } from "@harbor/shared";

export interface OrderLine {
  cents: number;
  count: number;
}

export function orderTotal(lines: OrderLine[]): Money {
  return money(lines.reduce((sum, line) => sum + line.cents * line.count, 0));
}
EOF

cat > apps/api/src/orders.test.ts <<'EOF'
import { expect, test } from "vitest";

import { orderTotal } from "./orders.js";

test("totals an order in cents", () => {
  expect(orderTotal([{ cents: 1850, count: 2 }, { cents: 4200, count: 1 }])).toEqual({ cents: 7900, currency: "USD" });
});
EOF

# The shared package. Both apps depend on it.
cat > packages/shared/package.json <<'EOF'
{
  "name": "@harbor/shared",
  "private": true,
  "type": "module",
  "main": "./dist/index.js",
  "types": "./dist/index.d.ts",
  "scripts": {
    "build": "tsc -p tsconfig.json",
    "typecheck": "tsc --noEmit",
    "test": "vitest run"
  },
  "devDependencies": {
    "vitest": "2.1.8"
  }
}
EOF

cat > packages/shared/tsconfig.json <<'EOF'
{
  "extends": "../../tsconfig.base.json",
  "compilerOptions": { "outDir": "dist", "declaration": true },
  "include": ["src"]
}
EOF

cat > packages/shared/src/index.ts <<'EOF'
export { type Money, formatMoney, money } from "./money.js";
EOF

cat > packages/shared/src/money.ts <<'EOF'
export interface Money {
  cents: number;
  currency: "USD";
}

export function money(cents: number): Money {
  return { cents, currency: "USD" };
}

export function formatMoney(value: Money | number): string {
  const cents = typeof value === "number" ? value : value.cents;
  return `$${(cents / 100).toFixed(2)}`;
}
EOF

cat > packages/shared/src/money.test.ts <<'EOF'
import { expect, test } from "vitest";

import { formatMoney, money } from "./money.js";

test("formats cents as dollars", () => {
  expect(formatMoney(7900)).toBe("$79.00");
  expect(formatMoney(money(5))).toBe("$0.05");
});
EOF

git add -A
git commit -q -m "chore: the harbor monorepo"
