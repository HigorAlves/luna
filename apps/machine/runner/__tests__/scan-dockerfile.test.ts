import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const machineDir = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const read = (...path: string[]): string => readFileSync(join(machineDir, ...path), "utf8");

describe("the scan image", () => {
  const dockerfile = read("runner-scan", "Dockerfile");

  it("pins each tool by version and by a checksum for each architecture", () => {
    for (const tool of ["GITLEAKS", "OSV_SCANNER", "TRIVY"]) {
      expect(dockerfile).toMatch(new RegExp(`ARG ${tool}_VERSION=\\d+\\.\\d+\\.\\d+\\n`));
      for (const arch of ["AMD64", "ARM64"]) expect(dockerfile).toMatch(new RegExp(`ARG ${tool}_SHA256_${arch}=[0-9a-f]{64}\\n`));
    }
    expect(dockerfile).toContain("sha256sum -c -");
    expect(dockerfile).toContain("--require-hashes");
    expect(read("runner-scan", "requirements.lock")).toMatch(/^semgrep==\d+\.\d+\.\d+ \\$/m);
  });

  it("runs as a plain user and holds no Semgrep rule: their licence forbids it", () => {
    expect([...dockerfile.matchAll(/^USER\s+(\S+)/gm)].at(-1)?.[1]).toBe("node");
    expect(dockerfile).not.toMatch(/semgrep\.dev|semgrep-rules/);
    expect(read("runner-scan", "Dockerfile.dockerignore")).toMatch(/^\*$/m);
  });

  it("is built by build.sh --scan and by pnpm images", () => {
    expect(read("runner", "build.sh")).toContain('-f "$here/../runner-scan/Dockerfile"');
    expect(JSON.parse(read("..", "..", "package.json")).scripts.images).toContain("--scan");
  });
});
