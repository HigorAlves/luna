// Scans a change, or a whole tree, with the four tools and writes `<out>/report.json` (RFC 0021). It runs in the scan image, with no network.
// Every tool ends in a state of its own: a scan that did not run never reads as a clean one.
import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";

import { type Change, type Raw, type ScanFinding, type Tool, type ToolState, TOOLS, isConfigFile, isIgnoreFile, isLockfile, keyed, newOnly, parseNameStatus, readGitleaks, readInlineIgnores, readOsv, readSemgrep, readTrivy, unlocked } from "./scan-lib.ts";

const flag = (name: string, fallback: string): string => {
  const at = process.argv.indexOf(`--${name}`);
  return at < 0 ? fallback : (process.argv[at + 1] ?? fallback);
};
const gitDir = flag("git", "/git");
const db = flag("db", "/db");
const out = flag("out", "/out");
interface Input { head: string; /** Absent: the whole tree of `head`. */ base?: string | null; tools?: Tool[]; salt?: string }
const input = JSON.parse(readFileSync(flag("input", "/in/stage.json"), "utf8")) as Input;
const SHA = /^(?:[0-9a-f]{40}|[0-9a-f]{64})$/;
const work = join(out, "tree");
const TIMEOUT_MS = 8 * 60_000;
/** The machine blanks SSL_CERT_FILE in each container, and Semgrep stops on an empty one. */
const CERTIFICATES = "/etc/ssl/certs/ca-certificates.crt";
const MAX = 256 * 1024 * 1024;

function git(args: string[], stdin?: string, env: Record<string, string> = {}): string {
  const ran = spawnSync("git", ["-c", "core.symlinks=false", "-c", "core.quotePath=false", `--git-dir=${gitDir}`, ...args], { encoding: "utf8", input: stdin, maxBuffer: MAX, env: { ...process.env, ...env } });
  if (ran.status !== 0) throw new Error(`git ${args[0]}: ${(ran.stderr || String(ran.error ?? "")).trim().slice(0, 300)}`);
  return ran.stdout;
}

const filesOf = (sha: string): string[] => git(["ls-tree", "-r", "-z", "--name-only", sha]).split("\0").filter(Boolean);

/** Writes `paths` of `sha` under `to`. A link becomes a plain file, and no attribute of the repository leaves a file out, as `git archive` would. */
function exportFiles(sha: string, paths: readonly string[], to: string): void {
  mkdirSync(to, { recursive: true });
  if (paths.length === 0) return;
  const env = { GIT_INDEX_FILE: join(out, `index-${sha.slice(0, 12)}`) };
  if (!existsSync(env.GIT_INDEX_FILE)) git(["read-tree", sha], undefined, env);
  git([`--work-tree=${to}`, "checkout-index", "-f", "-z", "--stdin"], `${paths.join("\0")}\0`, env);
}

interface Ran { code: number | null; stdout: string; stderr: string }
function run(cmd: string, args: string[], cwd: string, env: Record<string, string> = {}): Promise<Ran> {
  return new Promise((done) => {
    const child = spawn(cmd, args, { cwd, env: { ...process.env, ...env }, stdio: ["ignore", "pipe", "pipe"], timeout: TIMEOUT_MS, killSignal: "SIGKILL" });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (d: Buffer) => (stdout += d));
    child.stderr.on("data", (d: Buffer) => (stderr = (stderr + d).slice(-8000)));
    child.on("error", (error) => done({ code: null, stdout, stderr: error.message }));
    child.on("close", (code) => done({ code, stdout, stderr: stderr.replace(/\u001b\[[0-9;]*m/g, "") }));
  });
}
class ToolError extends Error {}
const failed = (tool: string, ran: Ran): never => {
  const said = ran.stderr.trim().split("\n").at(-1) ?? "";
  throw new ToolError(`${tool} ${ran.code === null ? "did not finish" : `ended with ${ran.code}`}${said ? `: ${said.slice(0, 300)}` : ""}`);
};
const parse = (tool: string, text: string): any => {
  try {
    return JSON.parse(text);
  } catch {
    throw new ToolError(`${tool} wrote no report`);
  }
};

const osv = async (root: string): Promise<Raw[]> => {
  const ran = await run("osv-scanner", ["scan", "source", "-r", "--offline", "--no-resolve", "--no-ignore", "--format", "json", root], root, { OSV_SCANNER_LOCAL_DB_CACHE_DIRECTORY: db });
  // 128: no package source was found.
  if (ran.code === 128) return [];
  if (ran.code !== 0 && ran.code !== 1) failed("osv-scanner", ran);
  return readOsv(parse("osv-scanner", ran.stdout), root);
};
const trivy = async (root: string): Promise<Raw[]> => {
  const ran = await run("trivy", ["config", "--config", "", "--cache-dir", join(out, "trivy-cache"), "--skip-check-update", "--disable-telemetry", "--skip-version-check", "--quiet", ...(existsSync(join(root, ".trivyignore")) ? ["--ignorefile", ".trivyignore"] : []), "--format", "json", "."], root);
  if (ran.code !== 0) failed("trivy", ran);
  return readTrivy(parse("trivy", ran.stdout), root);
};
const semgrep = async (root: string, marks: boolean): Promise<Raw[]> => {
  const rules = join(db, "semgrep-rules", "default.yaml");
  if (!existsSync(rules)) throw new ToolError("semgrep has no rules yet");
  const ran = await run("semgrep", ["scan", "--metrics", "off", "--disable-version-check", ...(marks ? [] : ["--disable-nosem"]), "--jobs", "2", "--config", rules, "--json", "--quiet", "."], root, { SEMGREP_SETTINGS_FILE: join(out, "semgrep-settings.yml"), SEMGREP_LOG_FILE: join(out, "semgrep.log"), SSL_CERT_FILE: CERTIFICATES });
  if (ran.code !== 0) failed("semgrep", ran);
  return readSemgrep(parse("semgrep", ran.stdout), root);
};

async function main(): Promise<void> {
  const { head, base = null } = input;
  const tools = new Set(input.tools ?? TOOLS);
  const salt = input.salt ?? "luna";
  // gitleaks reads a range that does not exist as "no leaks found": both commits are checked first.
  for (const sha of base === null ? [head] : [head, base]) {
    if (!SHA.test(sha)) throw new Error(`not a commit id: ${JSON.stringify(sha)}`);
    git(["cat-file", "-e", `${sha}^{commit}`]);
  }
  rmSync(work, { recursive: true, force: true });
  const states: Partial<Record<Tool, ToolState>> = {};
  const found: ScanFinding[] = [];
  const tree = filesOf(head);
  const baseTree = base === null ? [] : filesOf(base);
  const change: Change = base === null ? { head: tree, base: [], moved: new Map() } : parseNameStatus(git(["diff", "--name-status", "-z", "-M", base, head]));

  const lines = new Map<string, string[]>();
  const lineOf = (sha: string, path: string, line: number): string => {
    const at = `${sha}:${path}`;
    if (!lines.has(at)) {
      try {
        lines.set(at, git(["cat-file", "blob", at]).split("\n"));
      } catch {
        lines.set(at, []);
      }
    }
    return lines.get(at)![line - 1] ?? "";
  };

  /** The same files on both sides, each with the ignore files of the base, and what only the head has. */
  const compare = async (tool: Tool, wanted: (path: string) => boolean, whole: boolean, scan: (root: string) => Promise<Raw[]>): Promise<ScanFinding[]> => {
    const pick = (changed: readonly string[], all: readonly string[]): string[] => (whole ? all : changed).filter((p) => wanted(p) && !isIgnoreFile(p));
    const side = async (sha: string, changed: readonly string[], all: readonly string[], name: string): Promise<ScanFinding[]> => {
      const root = join(work, `${tool}-${name}`);
      const paths = pick(changed, all);
      if (paths.length === 0) return [];
      exportFiles(sha, paths, root);
      const from = base ?? head;
      exportFiles(from, (base === null ? tree : baseTree).filter(isIgnoreFile), root);
      return (await scan(root)).map((raw) => {
        const text = lineOf(sha, raw.path, raw.line);
        // A moved file keeps its findings: at the base it is read under the path that it has now.
        return keyed(name === "base" ? { ...raw, path: change.moved.get(raw.path) ?? raw.path } : raw, text, salt);
      });
    };
    const now = await side(head, change.head, tree, "head");
    return base === null || now.length === 0 ? now : newOnly(now, await side(base, change.base, baseTree, "base"));
  };

  const scans: Record<Tool, () => Promise<{ findings: ScanFinding[]; note?: string } | null>> = {
    gitleaks: async () => {
      const root = join(work, "gitleaks");
      const from = base ?? head;
      exportFiles(from, (base === null ? tree : baseTree).filter((p) => p === ".gitleaks.toml" || p === ".gitleaksignore"), root);
      const own = join(root, ".gitleaks.toml");
      // Named always: without it gitleaks would look for a config of its own choice.
      if (!existsSync(own)) writeFileSync(own, "[extend]\nuseDefault = true\n");
      const report = join(work, "gitleaks.json");
      const common = ["--config", own, "--gitleaks-ignore-path", root, "--redact=100", "--no-banner", "--report-format", "json", "--report-path", report, "--exit-code", "0"];
      if (base === null) {
        const all = join(work, "gitleaks-tree");
        exportFiles(head, tree, all);
        const ran = await run("gitleaks", ["dir", all, ...common], root);
        if (ran.code !== 0) failed("gitleaks", ran);
        return { findings: readGitleaks(parse("gitleaks", readFileSync(report, "utf8")), all).map((raw) => keyed(raw, lineOf(head, raw.path, raw.line), salt)) };
      }
      // gitleaks counts only the commits that add text: with none, its "0 commits scanned" is not a scan that failed.
      const adds = git(["log", "--format=", "--numstat", `${base}..${head}`]).split("\n").some((row) => Number.parseInt(row, 10) > 0);
      if (!adds) return null;
      const ran = await run("gitleaks", ["git", gitDir, `--log-opts=${base}..${head}`, "--ignore-gitleaks-allow", ...common], root);
      if (ran.code !== 0 || !/\b[1-9]\d* commits scanned/.test(ran.stderr)) failed("gitleaks", ran);
      return {
        findings: readGitleaks(parse("gitleaks", readFileSync(report, "utf8")), gitDir).map((raw) => {
          const text = lineOf(raw.secret!.commit!, raw.path, raw.line);
          lineOf(head, raw.path, 1);
          return keyed({ ...raw, secret: { ...raw.secret!, atHead: lines.get(`${head}:${raw.path}`)!.includes(text) } }, text, salt);
        }),
      };
    },
    osv: async () => {
      const open = unlocked(change.head, tree);
      const note = open.length > 0 ? `not read, no lockfile: ${open.slice(0, 5).join(", ")}` : undefined;
      if (!change.head.some(isLockfile)) return note ? { findings: [], note } : null;
      return { findings: await compare("osv", isLockfile, false, osv), ...(note ? { note } : {}) };
    },
    trivy: async () => {
      if (!change.head.some(isConfigFile)) return null;
      // A chart or a Terraform module is many files: all of them are read when one changed.
      const findings = await compare("trivy", isConfigFile, true, trivy);
      if (base === null) return { findings };
      const marks = readInlineIgnores(git(["diff", "-M", "--unified=0", "--no-color", "--no-ext-diff", "--no-textconv", base, head, "--"])).filter((m) => isConfigFile(m.path));
      return { findings: [...findings, ...marks.map((m) => keyed(m, lineOf(head, m.path, m.line), salt))] };
    },
    semgrep: async () => {
      if (change.head.length === 0) return null;
      return { findings: await compare("semgrep", () => true, false, (root) => semgrep(root, base === null)) };
    },
  };
  await Promise.all(
    TOOLS.filter((t) => tools.has(t)).map(async (tool) => {
      try {
        const got = await scans[tool]();
        states[tool] = got === null ? { state: "nothing" } : { state: "ran", ...(got.note ? { note: got.note } : {}) };
        found.push(...(got?.findings ?? []));
      } catch (error) {
        states[tool] = { state: "failed", note: (error instanceof Error ? error.message : String(error)).slice(0, 400) };
      }
    }),
  );
  const order = (f: ScanFinding): string => `${TOOLS.indexOf(f.tool)}\n${f.path}\n${String(f.line).padStart(8, "0")}\n${f.rule}`;
  found.sort((a, b) => (order(a) < order(b) ? -1 : 1));
  writeFileSync(join(out, "report.json"), JSON.stringify({ schema: 1, head, base, tools: states, findings: found }));
}

try {
  await main();
} catch (error) {
  console.error(`scan: ${error instanceof Error ? error.message : String(error)}`);
  process.exitCode = 1;
} finally {
  // The trees hold the project's code, and may hold a secret.
  for (const name of ["tree", "trivy-cache", "semgrep-settings.yml", "semgrep.log"]) rmSync(join(out, name), { recursive: true, force: true });
  for (const sha of [input.head, input.base ?? ""]) if (sha) rmSync(join(out, `index-${sha.slice(0, 12)}`), { force: true });
}
