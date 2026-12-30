// The databases of the scan (RFC 0021), downloaded once a day to `<stateDir>/scan-db/<version>/`. The scan itself has no network.
// A request names an ecosystem or a rule pack, never a project. A version is never changed: a scan reads one version for both of its commits.
import { createHash } from "node:crypto";
import { createWriteStream } from "node:fs";
import { link, mkdir, open, readFile, readdir, rename, rm, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { Readable, Transform } from "node:stream";
import { pipeline } from "node:stream/promises";

import type { ScanDbPort } from "@hardness/application/scan";

const ECOSYSTEMS = ["npm", "PyPI", "Go", "crates.io", "Maven", "NuGet", "RubyGems", "Packagist", "SwiftURL", "Pub", "Hex"];
export interface ScanSourceFile { path: string; url: string; /** What the first bytes of a good file have. */ starts: RegExp }
/** Semgrep's licence allows use inside one's own business and forbids distribution, so Luna downloads the rules here and ships none. */
export const SCAN_FILES: readonly ScanSourceFile[] = [
  ...ECOSYSTEMS.map((name) => ({ path: `osv-scalibr/${name}/all.zip`, url: `https://osv-vulnerabilities.storage.googleapis.com/${name}/all.zip`, starts: /^PK\u0003\u0004/ })),
  { path: "semgrep-rules/default.yaml", url: "https://semgrep.dev/c/p/default", starts: /^\s*(?:(?:#[^\n]*\n\s*)*rules:|\{\s*"rules":)/ },
];

const HOUR = 3_600_000;
const FILE_TIMEOUT_MS = 10 * 60_000;
/** How long a scan waits for the first set. After that it runs without: `gitleaks` and `trivy` need none. */
const FIRST_WAIT_MS = 10 * 60_000;
const MAX_FILE_BYTES = 1024 * 1024 * 1024;
/** The version in use, and the one before: a scan that started on it can still read it. */
const KEEP = 2;
const VERSION = /^\d{17}$/;

interface Stamp {
  /** When to look for newer files, in ms. */
  due: number;
  files: Record<string, { etag: string | null; sha256: string }>;
}

export interface ScanDbDeps {
  stateDir: string;
  fetch?: typeof fetch;
  now?: () => number;
  files?: readonly ScanSourceFile[];
  log?: (line: string) => void;
}

export function scanDb(deps: ScanDbDeps): ScanDbPort {
  const root = join(deps.stateDir, "scan-db");
  const get = deps.fetch ?? fetch;
  const now = deps.now ?? Date.now;
  const files = deps.files ?? SCAN_FILES;
  const log = deps.log ?? ((line: string) => console.warn(line));
  let running: Promise<void> | null = null;
  let retryAt = 0;

  async function newest(): Promise<{ dir: string; stamp: string; about: Stamp } | null> {
    const versions = (await readdir(root).catch(() => [])).filter((name) => VERSION.test(name)).sort().reverse();
    for (const stamp of versions) {
      try {
        return { dir: join(root, stamp), stamp, about: JSON.parse(await readFile(join(root, stamp, "stamp.json"), "utf8")) as Stamp };
      } catch {
        // Not a version that a refresh ended: the one before it.
      }
    }
    return null;
  }

  const writeStamp = async (dir: string, about: Stamp): Promise<void> => {
    await writeFile(join(dir, "stamp.json.tmp"), JSON.stringify(about));
    await rename(join(dir, "stamp.json.tmp"), join(dir, "stamp.json"));
  };

  /** Null: the file did not change. */
  async function download(file: ScanSourceFile, to: string, etag: string | null): Promise<{ etag: string | null; sha256: string } | null> {
    const response = await get(file.url, { headers: etag ? { "if-none-match": etag } : {}, signal: AbortSignal.timeout(FILE_TIMEOUT_MS) });
    if (response.status === 304) return null;
    if (!response.ok || !response.body) throw new Error(`HTTP ${response.status}`);
    const hash = createHash("sha256");
    let bytes = 0;
    const measured = new Transform({
      transform(chunk: Buffer, _encoding, done) {
        bytes += chunk.length;
        hash.update(chunk);
        done(bytes > MAX_FILE_BYTES ? new Error("the file is too large") : null, chunk);
      },
    });
    await pipeline(Readable.fromWeb(response.body as Parameters<typeof Readable.fromWeb>[0]), measured, createWriteStream(to));
    const handle = await open(to, "r");
    const { buffer, bytesRead } = await handle.read(Buffer.alloc(4096), 0, 4096, 0).finally(() => handle.close());
    if (!file.starts.test(buffer.subarray(0, bytesRead).toString("latin1"))) throw new Error("not the file that was expected");
    return { etag: response.headers.get("etag"), sha256: hash.digest("hex") };
  }

  async function refresh(): Promise<void> {
    await mkdir(root, { recursive: true });
    const old = await newest();
    const building = join(root, "building");
    await rm(building, { recursive: true, force: true });
    const about: Stamp = { due: 0, files: {} };
    const missed: string[] = [];
    let changed = false;
    for (const file of files) {
      const to = join(building, file.path);
      const had = old?.about.files[file.path];
      await mkdir(dirname(to), { recursive: true });
      try {
        const got = await download(file, to, had?.etag ?? null);
        if (got && got.sha256 !== had?.sha256) {
          about.files[file.path] = got;
          changed = true;
          continue;
        }
      } catch (error) {
        missed.push(`${file.path} (${error instanceof Error ? error.message : String(error)})`);
      }
      // The same file as before, or a download that failed: the file of the last version stays in use.
      await rm(to, { force: true });
      if (!had) continue;
      await link(join(old!.dir, file.path), to);
      about.files[file.path] = had;
    }
    if (missed.length > 0) log(`security scan: ${missed.length} of ${files.length} databases did not download: ${missed.join(", ").slice(0, 600)}`);
    about.due = now() + (missed.length > 0 ? HOUR : 24 * HOUR);
    if (!changed) {
      await rm(building, { recursive: true, force: true });
      if (!old) throw new Error("no database could be downloaded");
      // The same version, so the reports kept under it are still good.
      await writeStamp(old.dir, { ...old.about, due: about.due });
      return;
    }
    await writeStamp(building, about);
    await rename(building, join(root, new Date(now()).toISOString().replace(/\D/g, "")));
    const versions = (await readdir(root)).filter((name) => VERSION.test(name)).sort().reverse();
    for (const name of versions.slice(KEEP)) await rm(join(root, name), { recursive: true, force: true });
  }

  const start = (): Promise<void> => (running ??= refresh()
    .catch((error: unknown) => {
      retryAt = now() + HOUR / 6;
      throw error;
    })
    .finally(() => (running = null)));

  return {
    async current(signal) {
      let have = await newest();
      const due = (have?.about.due ?? 0) <= now() && retryAt <= now();
      if (have) {
        if (due) void start().catch((error: unknown) => log(`security scan: the databases were not refreshed: ${error instanceof Error ? error.message : String(error)}`));
      } else if (due || running) {
        const limit = AbortSignal.any([AbortSignal.timeout(FIRST_WAIT_MS), ...(signal ? [signal] : [])]);
        await Promise.race([start(), new Promise<void>((done) => limit.addEventListener("abort", () => done(), { once: true }))]).catch((error: unknown) => log(`security scan: no database: ${error instanceof Error ? error.message : String(error)}`));
        have = await newest();
      }
      return have ? { dir: have.dir, stamp: have.stamp } : null;
    },
  };
}
