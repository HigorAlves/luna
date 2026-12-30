// The security scan of a change to this repository, for CI (RFC 0021): the scan image, the databases and the rules that the machine uses on a project.
//   tsx --conditions=development scripts/scan-change.ts <base> <head>
// It ends with 1 for a new serious problem. A tool that did not run is a warning, as it is on a ticket.
import { execFileSync } from "node:child_process";
import { appendFileSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { FACTORY_DEFAULTS, type Finding } from "@hardness/contracts";
import { imageId, removeContainer, runSandbox } from "@hardness/adapters/docker";
import { answerKeep } from "@hardness/adapters/fs";
import { dockerScanner, scanDb } from "@hardness/adapters/scan";
import { SecurityScan } from "@hardness/application/scan";
import { scanVerdict } from "@hardness/domain/scan";

const git = (...args: string[]): string => execFileSync("git", args, { encoding: "utf8" }).trim();
const [from, to = "HEAD"] = process.argv.slice(2);
if (!from) throw new Error("usage: scan-change.ts <base> <head>");
const repo = git("rev-parse", "--show-toplevel");
const head = git("rev-parse", `${to}^{commit}`);
// What the branch adds, not what the base branch got since.
const base = git("merge-base", from, head);

const stateDir = process.env.SCAN_STATE_DIR ?? join(tmpdir(), "luna-ci-scan");
mkdirSync(stateDir, { recursive: true });
const image = process.env.MACHINE_RUNNER_SCAN_IMAGE ?? "hardness-runner-scan:dev";
const scan = new SecurityScan({ enabled: true, scanner: dockerScanner({ stateDir, image, imageId, sandbox: runSandbox, removeStale: removeContainer }), db: scanDb({ stateDir }), keep: answerKeep(stateDir, "security_scan") });
const report = await scan.run({ source: { repo }, head, base, tools: FACTORY_DEFAULTS.security.tools });
const { serious, notes, lines } = scanVerdict(report, FACTORY_DEFAULTS.security);

/** GitHub reads `%`, a new line, `:` and `,` in a command as its own. */
const escaped = (text: string): string => text.replace(/%/g, "%25").replace(/\r/g, "%0D").replace(/\n/g, "%0A");
const field = (text: string): string => escaped(text).replace(/:/g, "%3A").replace(/,/g, "%2C");
const said = (level: "error" | "notice", f: Finding): void => console.log(`::${level} file=${field(f.path)},line=${f.line},title=${field(f.title)}::${escaped(f.body)}`);
for (const f of serious) said("error", f);
for (const f of notes) said("notice", f);
for (const line of lines) console.log(line.includes(": not scanned") ? `::warning::${escaped(line)}` : line);

if (process.env.GITHUB_STEP_SUMMARY) {
  const row = (f: Finding): string => `- \`${f.path.replace(/`/g, "")}:${f.line}\` ${f.title.replace(/[<>`|]/g, "")}`;
  appendFileSync(process.env.GITHUB_STEP_SUMMARY, ["## Security scan of the change", "", ...lines.map((l) => `- ${l}`), ...(serious.length > 0 ? ["", "### Stops the change", "", ...serious.map(row)] : []), ...(notes.length > 0 ? ["", "### Notes", "", ...notes.map(row)] : []), ""].join("\n"));
}
if (serious.length > 0) {
  console.log(`${serious.length} new serious problem(s). For a false alarm, merge over this check: the next change does not get the same finding.`);
  process.exitCode = 1;
}
