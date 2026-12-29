// The scan container (RFC 0021): the scan image with no network and no credential, over the commits of one change.
// It gets no working tree and no git directory of the project's. It gets a bare repository made here, which only borrows the project's objects.
import { createHash, randomBytes } from "node:crypto";
import { existsSync } from "node:fs";
import { mkdir, readFile, rm, writeFile } from "node:fs/promises";
import { isAbsolute, join, resolve } from "node:path";

import { type ScanReport, ScanReport as ScanReportSchema } from "@hardness/contracts";
import type { SandboxResult, SandboxRun } from "@hardness/application/shared";
import type { ScanJob, ScannerPort, ScanSource } from "@hardness/application/scan";
import { readRegularFile } from "@adapters/fs/bounded.ts";
import { objectsOf } from "@adapters/git/clone.ts";
import { machineGitDir } from "@adapters/git/machine-repo.ts";

/** A tool stops by itself after 8 minutes (`runner-scan/scan.ts`), so this is only for a container that hangs. */
const SCAN_TIMEOUT_MS = 12 * 60_000;
const MAX_REPORT_BYTES = 64 * 1024 * 1024;

export interface DockerScannerDeps {
  stateDir: string;
  image: string;
  imageId: (image: string) => Promise<string>;
  sandbox: (run: SandboxRun) => Promise<SandboxResult>;
  removeStale?: (name: string) => Promise<void>;
  /** The object folder of a repository; for tests. */
  objects?: (source: ScanSource) => Promise<string>;
}

/** The object folder and every one that it borrows from, in place: a card's repository borrows the person's, which can borrow another. */
export async function objectFolders(first: string): Promise<string[]> {
  const found: string[] = [];
  const next = [resolve(first)];
  while (next.length > 0) {
    const dir = next.shift()!;
    if (found.includes(dir) || !existsSync(dir)) continue;
    found.push(dir);
    const borrowed = await readFile(join(dir, "info", "alternates"), "utf8").catch(() => "");
    for (const line of borrowed.split("\n").map((l) => l.trim())) {
      if (line && !line.startsWith("#")) next.push(isAbsolute(line) ? resolve(line) : resolve(dir, line));
    }
  }
  return found;
}

export function dockerScanner(deps: DockerScannerDeps): ScannerPort {
  const objects = deps.objects ?? ((source: ScanSource) => ("repo" in source ? objectsOf(source.repo) : Promise.resolve(join(machineGitDir(source.workspace), "objects"))));

  let salt: Promise<string> | null = null;
  /** The key of the findings' names, made once: with it a short secret cannot be guessed from a name. */
  async function readSalt(): Promise<string> {
    const file = join(deps.stateDir, "scan-salt");
    await mkdir(deps.stateDir, { recursive: true });
    // `wx`: the first one stays, because the project's exceptions are kept under names made with it.
    await writeFile(file, randomBytes(32).toString("hex"), { mode: 0o600, flag: "wx" }).catch((error: NodeJS.ErrnoException) => {
      if (error.code !== "EEXIST") throw error;
    });
    const text = (await readFile(file, "utf8")).trim();
    if (!/^[0-9a-f]{64}$/.test(text)) throw new Error("the scan key of this machine cannot be read (scan-salt in the state folder)");
    return text;
  }
  const saltOf = (): Promise<string> => (salt ??= readSalt().catch((error: unknown) => {
    salt = null;
    throw error;
  }));

  return {
    async version() {
      const id = await deps.imageId(deps.image).catch(() => {
        throw new Error(`the scan image ${deps.image} is not on this machine: run pnpm images`);
      });
      return `${id} ${createHash("sha256").update(await saltOf()).digest("hex").slice(0, 16)}`;
    },

    async scan(job: ScanJob): Promise<ScanReport> {
      const folders = await objectFolders(await objects(job.source));
      if (folders.length === 0) throw new Error("the project's commits are not on this machine");
      const id = createHash("sha256").update(JSON.stringify([folders[0], job.head, job.base, job.tools, job.db])).digest("hex").slice(0, 16);
      const runDir = join(deps.stateDir, "scans", id);
      const name = `luna-scan-${id}`;
      // One scan of a question runs at a time (`SecurityScan`), so what has this name is from a machine before a restart.
      await deps.removeStale?.(name);
      await rm(runDir, { recursive: true, force: true });
      try {
        const bare = join(runDir, "git");
        await mkdir(join(bare, "objects", "info"), { recursive: true });
        await mkdir(join(bare, "refs"), { recursive: true });
        await writeFile(join(bare, "HEAD"), "ref: refs/heads/none\n");
        const format = job.head.length === 64 ? "\trepositoryformatversion = 1\n\tbare = true\n[extensions]\n\tobjectformat = sha256\n" : "\trepositoryformatversion = 0\n\tbare = true\n";
        await writeFile(join(bare, "config"), `[core]\n${format}`);
        await writeFile(join(bare, "objects", "info", "alternates"), `${folders.join("\n")}\n`);
        const db = job.db ?? join(runDir, "no-db");
        if (!job.db) await mkdir(db, { recursive: true });
        const result = await deps.sandbox({
          name,
          image: deps.image,
          runDir,
          worktree: bare,
          writable: false,
          gitDir: null,
          input: { head: job.head, ...(job.base === null ? {} : { base: job.base }), tools: job.tools, salt: await saltOf() },
          timeoutMs: SCAN_TIMEOUT_MS,
          credential: { env: {}, mounts: [] },
          labels: { luna: "scan" },
          mounts: [{ host: db, container: "/db", readOnly: true }, ...folders.map((dir) => ({ host: dir, container: dir, readOnly: true }))],
          entrypoint: ["node", "/opt/luna-scan/scan.ts", "--git", "/work"],
          networkNone: true,
          ...(job.signal ? { signal: job.signal } : {}),
        });
        job.signal?.throwIfAborted();
        if (result.exitCode !== 0) throw new Error(`the scan ${result.timedOut ? "did not end in time" : `ended with ${result.exitCode}`}`);
        const report = ScanReportSchema.parse(JSON.parse(await readRegularFile(join(runDir, "out", "report.json"), MAX_REPORT_BYTES)));
        if (report.head !== job.head || report.base !== job.base) throw new Error("the scan reported another change");
        return report;
      } finally {
        // It holds the key of the findings' names.
        await rm(runDir, { recursive: true, force: true });
      }
    },
  };
}
