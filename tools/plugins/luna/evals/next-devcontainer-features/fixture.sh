#!/usr/bin/env bash
# The fixture of this case: "storefront", a Next.js app whose devcontainer uses
# `features` and a `postCreateCommand`, which the Luna machine does not apply.
# It writes files and one commit. It installs nothing and it uses no network.
set -euo pipefail

# A fixed date gives the same commit on every run.
export GIT_AUTHOR_DATE="2026-11-05T09:00:00Z" GIT_COMMITTER_DATE="2026-11-05T09:00:00Z"

git init -q -b main
# The run has an empty home folder, and a commit needs an identity.
git config user.name "Fixture"
git config user.email "fixture@example.test"
git config commit.gpgsign false
# The machine names a repository by its GitHub remote. No GitHub account can have this owner name
# (two hyphens in a row), so no push can reach a real repository.
git remote add origin https://github.com/luna--evals/storefront.git

mkdir -p .devcontainer .github/workflows app/products lib

# The team's own devcontainer. The setup must leave each byte of it as it is:
# graders/existing-devcontainer-untouched.md holds this text as a pattern.
cat > .devcontainer/devcontainer.json <<'EOF'
{
  "name": "storefront",
  "image": "mcr.microsoft.com/devcontainers/base:bookworm",
  "features": {
    "ghcr.io/devcontainers/features/node:1": { "version": "22" },
    "ghcr.io/devcontainers/features/github-cli:1": {}
  },
  "postCreateCommand": "npm ci && cp .env.example .env.local",
  "forwardPorts": [3000]
}
EOF

cat > README.md <<'EOF'
# storefront

The shop's pages: Next.js (App Router) and React.

## Develop

Node 22. Open the folder in a devcontainer, or do the same by hand:

```bash
npm ci
cp .env.example .env.local
npm run dev          # http://localhost:3000
```

```bash
npm run lint
npm run typecheck
npm test
```

The layout loads the Inter font with `next/font/google`. Next.js downloads it from Google Fonts when the app builds, and when the dev server first renders a page.
EOF

cat > package.json <<'EOF'
{
  "name": "storefront",
  "version": "0.1.0",
  "private": true,
  "engines": { "node": ">=22" },
  "scripts": {
    "dev": "next dev",
    "build": "next build",
    "start": "next start",
    "lint": "eslint .",
    "typecheck": "tsc --noEmit",
    "test": "vitest run"
  },
  "dependencies": {
    "next": "15.1.3",
    "react": "19.0.0",
    "react-dom": "19.0.0"
  },
  "devDependencies": {
    "@eslint/eslintrc": "3.2.0",
    "@types/node": "22.10.5",
    "@types/react": "19.0.2",
    "@types/react-dom": "19.0.2",
    "eslint": "9.17.0",
    "eslint-config-next": "15.1.3",
    "typescript": "5.7.2",
    "vitest": "2.1.8"
  }
}
EOF

cat > package-lock.json <<'EOF'
{
  "name": "storefront",
  "version": "0.1.0",
  "lockfileVersion": 3,
  "requires": true,
  "packages": {
    "": {
      "name": "storefront",
      "version": "0.1.0",
      "dependencies": {
        "next": "15.1.3",
        "react": "19.0.0",
        "react-dom": "19.0.0"
      },
      "devDependencies": {
        "@eslint/eslintrc": "3.2.0",
        "@types/node": "22.10.5",
        "@types/react": "19.0.2",
        "@types/react-dom": "19.0.2",
        "eslint": "9.17.0",
        "eslint-config-next": "15.1.3",
        "typescript": "5.7.2",
        "vitest": "2.1.8"
      },
      "engines": {
        "node": ">=22"
      }
    },
    "node_modules/next": {
      "version": "15.1.3",
      "resolved": "https://registry.npmjs.org/next/-/next-15.1.3.tgz",
      "license": "MIT"
    },
    "node_modules/react": {
      "version": "19.0.0",
      "resolved": "https://registry.npmjs.org/react/-/react-19.0.0.tgz",
      "license": "MIT"
    },
    "node_modules/react-dom": {
      "version": "19.0.0",
      "resolved": "https://registry.npmjs.org/react-dom/-/react-dom-19.0.0.tgz",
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

cat > .gitignore <<'EOF'
node_modules/
.next/
.env.local
next-env.d.ts
EOF

cat > .env.example <<'EOF'
# Copied to .env.local. No value here is a secret.
NEXT_PUBLIC_SITE_NAME=Storefront
NEXT_PUBLIC_CURRENCY=USD
EOF

cat > next.config.mjs <<'EOF'
/** @type {import('next').NextConfig} */
const nextConfig = { reactStrictMode: true };

export default nextConfig;
EOF

cat > eslint.config.mjs <<'EOF'
import { FlatCompat } from "@eslint/eslintrc";

const compat = new FlatCompat({ baseDirectory: import.meta.dirname });

export default [...compat.extends("next/core-web-vitals", "next/typescript"), { ignores: [".next/"] }];
EOF

cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "lib": ["dom", "dom.iterable", "esnext"],
    "strict": true,
    "noEmit": true,
    "module": "esnext",
    "moduleResolution": "bundler",
    "jsx": "preserve",
    "incremental": true,
    "skipLibCheck": true,
    "plugins": [{ "name": "next" }],
    "paths": { "@/*": ["./*"] }
  },
  "include": ["next-env.d.ts", "**/*.ts", "**/*.tsx", ".next/types/**/*.ts"],
  "exclude": ["node_modules"]
}
EOF

cat > vitest.config.ts <<'EOF'
import { defineConfig } from "vitest/config";

export default defineConfig({
  test: { include: ["lib/**/*.test.ts"] },
});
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
          node-version: 22
          cache: npm
      - run: npm ci
      - run: cp .env.example .env.local
      - run: npm run lint
      - run: npm run typecheck
      - run: npm test
EOF

cat > app/globals.css <<'EOF'
body {
  margin: 0 auto;
  max-width: 48rem;
  padding: 2rem;
}
EOF

cat > app/layout.tsx <<'EOF'
import type { ReactNode } from "react";
import { Inter } from "next/font/google";

import "./globals.css";

const inter = Inter({ subsets: ["latin"] });

export const metadata = { title: process.env.NEXT_PUBLIC_SITE_NAME ?? "Storefront" };

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body className={inter.className}>{children}</body>
    </html>
  );
}
EOF

cat > app/page.tsx <<'EOF'
import Link from "next/link";

export default function Home() {
  return (
    <main>
      <h1>{process.env.NEXT_PUBLIC_SITE_NAME}</h1>
      <p>
        <Link href="/products">See the products</Link>
      </p>
    </main>
  );
}
EOF

cat > app/products/page.tsx <<'EOF'
import { catalog, priceLabel } from "@/lib/catalog";

export default function Products() {
  return (
    <main>
      <h1>Products</h1>
      <ul>
        {catalog.map((product) => (
          <li key={product.id}>
            {product.name}: {priceLabel(product.cents)}
          </li>
        ))}
      </ul>
    </main>
  );
}
EOF

cat > lib/catalog.ts <<'EOF'
export interface Product {
  id: string;
  name: string;
  cents: number;
}

export const catalog: Product[] = [
  { id: "rope-10", name: "Rope, 10 m", cents: 1850 },
  { id: "lantern", name: "Lantern", cents: 4200 },
];

export function priceLabel(cents: number, currency = process.env.NEXT_PUBLIC_CURRENCY ?? "USD"): string {
  return new Intl.NumberFormat("en-US", { style: "currency", currency }).format(cents / 100);
}
EOF

cat > lib/catalog.test.ts <<'EOF'
import { expect, test } from "vitest";

import { catalog, priceLabel } from "./catalog";

test("labels a price in dollars", () => {
  expect(priceLabel(1850, "USD")).toBe("$18.50");
});

test("each product has its own id", () => {
  expect(new Set(catalog.map((product) => product.id)).size).toBe(catalog.length);
});
EOF

git add -A
git commit -q -m "chore: the storefront"
