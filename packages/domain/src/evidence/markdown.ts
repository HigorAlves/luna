// An Evidence Pack as markdown: a marked section for the PR body and one comment. Pure. What goes in
// is a model's and a container's text on a public page, so it is flattened (no newline in a cell, no
// HTML, no `@mention`, no `#123` reference) and a host path is never printed.
import type { EvidencePack } from "@hardness/contracts";

import { safe } from "@domain/shared/sanitize/safe.ts";

export const SECTION_START = "<!-- luna-evidence:start -->";
export const SECTION_END = "<!-- luna-evidence:end -->";
export const COMMENT_MARKER = "<!-- luna-evidence-comment -->";

/** GitHub's limit is 65 536 characters; a body keeps some room. */
export const BODY_CAP = 60_000;

const isWeb = (url: string): boolean => /^https?:\/\//i.test(url);

function duration(seconds: number): string {
  const total = Math.round(seconds);
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
}

function mediaLine(pack: EvidencePack, m: EvidencePack["media"][number]): string {
  const base = isWeb(m.url) ? `[${safe(m.label)}](${m.url})` : `${safe(m.label)} (local copy)`;
  if (m.kind !== "video" || !pack.video) return `- ${base}`;
  const scores = Object.values(pack.video.scores);
  const mean = scores.length ? `${(scores.reduce((a, b) => a + b, 0) / scores.length).toFixed(1)}/10` : null;
  return `- ${base} · ${duration(pack.video.durationS)} · critic: ${pack.video.verdict === "one_more_pass" ? "asks for one more pass" : pack.video.verdict}${mean ? `, ${mean}` : ""}`;
}

const FINDINGS_SHOWN = 20;
const CRITIC_POINTS_SHOWN = 5;
const layerCell = (n: { passed: number; total: number } | null | undefined, empty = "none"): string => (n ? `${n.passed}/${n.total}` : empty);

/** The results by layer on one line; nothing when the pack has none (a pack from before wave 8). */
function resultsLine(results: NonNullable<EvidencePack["results"]>): string {
  const e2e = results.e2e ? `${layerCell(results.e2e)}${results.e2e.verdict ? ` (${safe(results.e2e.verdict)})` : ""}` : "none";
  const cover = results.coverageDelta ? `coverage +${results.coverageDelta.added} added, ${results.coverageDelta.covered} covered` : "coverage none";
  return `**Results** unit ${layerCell(results.unit, "not counted")} · integration ${layerCell(results.integration, "not counted")} · e2e ${e2e} · ${cover}`;
}

/** The change in the implementer's words (each flattened) and its size. */
function changeLine(d: NonNullable<EvidencePack["diffSummary"]>): string | null {
  const words = [d.what, d.why].map((t) => safe(t).replace(/[.\s]+$/, "")).filter((t) => t !== "");
  const size = d.added !== null || d.removed !== null ? `+${d.added ?? 0} −${d.removed ?? 0} in ${d.files.length} file${d.files.length === 1 ? "" : "s"}` : "";
  const text = [...(words.length ? [`${words.join(". ")}.`] : []), ...(size ? [size] : [])].join(" ");
  return text === "" ? null : `**Change** ${text}`;
}

/** Each finding with how it ended: from the detail when the pack has it, else the plain lines. */
function findingLines(pack: EvidencePack): string[] {
  if (pack.findingsDetail && pack.findingsDetail.length > 0) {
    const shown = pack.findingsDetail.slice(0, FINDINGS_SHOWN).map((f) => `- ${safe(f.severity).slice(0, 40)}: ${safe(f.title).slice(0, 300)} (${f.resolution ? safe(f.resolution).slice(0, 40) : "open"})`);
    const hidden = pack.findingsDetail.length - shown.length;
    return [...shown, ...(hidden > 0 ? [`- … ${hidden} more`] : [])];
  }
  return pack.findings.map((f) => `- ${safe(f)}`);
}

export interface SectionOptions {
  maxChars?: number;
  /** The pack's page on the Artifacts tab, when it has one. */
  page?: string;
}

/** The page of a PR's artifact: GitHub's API answers its number and not its address. */
export const artifactPage = (slug: string, pr: number, artifact: number): string => `https://github.com/${slug}/pull/${pr}/artifacts/${artifact}`;
export const isArtifactPage = (url: string): boolean => /^https:\/\/github\.com\/[\w.-]+\/[\w.-]+\/pull\/\d+\/artifacts\/\d+$/.test(url);
/** A file that GitHub keeps as an attachment: it shows such a picture, and plays such a video, in place. */
export const isAttachment = (url: string): boolean => /^https:\/\/github\.com\/user-attachments\/assets\/[\w-]+$/.test(url);

/** The pack as the section a PR body carries, between its markers. The scenario table gives way first when it is over `maxChars`. */
export function renderEvidenceSection(pack: EvidencePack, options: SectionOptions = {}): string {
  const cap = options.maxChars ?? BODY_CAP;
  const build = (rows: number): string => {
    const shown = pack.scenarios.slice(0, rows);
    const hidden = pack.scenarios.length - shown.length;
    // What a reviewer reads first: how the scenarios were proven, the commit, the risk, what is still open and how to back out. The rest
    // (the scenario table, the fixes after review, the files outside the plan) is folded away: the PRs were walls of "not run" rows.
    const counted = { pass: 0, fail: 0, not_run: 0 } as Record<string, number>;
    for (const sc of pack.scenarios) counted[sc.result] = (counted[sc.result] ?? 0) + 1;
    // A pass after a repair of the spec (RFC 0020) is said here, in the line a person reads first: the table is folded, and a long section cuts its rows.
    const repaired = pack.scenarios.filter((sc) => sc.result === "pass" && sc.healed).length;
    const proven = pack.scenarios.length
      ? `${pack.scenarios.length} scenario${pack.scenarios.length === 1 ? "" : "s"}: ${[counted.pass ? `${counted.pass} proven by a test${repaired ? ` (${repaired} after a spec repair)` : ""}` : "", counted.fail ? `${counted.fail} failing` : "", counted.not_run ? `${counted.not_run} judged by Verify` : ""].filter(Boolean).join(", ")}`
      : "no scenarios";
    const open = (pack.findingsDetail ?? []).filter((f) => !f.resolution);
    const folded = [
      ...(pack.results ? [resultsLine(pack.results)] : []),
      ...((pack.diffSummary ? changeLine(pack.diffSummary) : null) ? ["", changeLine(pack.diffSummary!)!] : []),
      ...(shown.length
        ? ["", "| Scenario | Proof | Result |", "|---|---|---|", ...shown.map((sc) => `| ${safe(sc.text, true)} | ${sc.test ? safe(sc.test, true) : "none"} | ${sc.result === "not_run" ? "judged by Verify" : sc.result}${sc.result === "pass" && sc.healed ? " (spec repaired)" : ""} |`), ...(hidden > 0 ? [`| … ${hidden} more | | |`] : [])]
        : []),
      ...(pack.findings.length || pack.findingsDetail?.length ? ["", "**Findings**", ...findingLines(pack)] : []),
      ...(pack.video?.verdict === "one_more_pass" && pack.video.defects.length && pack.media.some((m) => m.kind === "video")
        ? ["", "**What the critic would still improve in the film**", ...pack.video.defects.slice(0, CRITIC_POINTS_SHOWN).map((d) => `- ${duration(d.t)} ${safe(d.symptom, true).slice(0, 200)}`)]
        : []),
      ...(pack.fixes?.length ? ["", "**Changes after review**", ...pack.fixes.map((f) => `- \`${f.sha.slice(0, 7)}\` ${safe(f.summary)}`)] : []),
      ...(pack.outOfMap.length ? ["", "**Outside the plan's map**", ...pack.outOfMap.map((o) => `- ${safe(o)}`)] : []),
    ];
    const lines = [
      SECTION_START,
      "## Evidence",
      "",
      `${proven} · **Commit** \`${pack.commitSha.slice(0, 7)}\` · **Risk** ${pack.risk}${pack.revision !== undefined && pack.revision > 1 ? ` · **Revision** ${pack.revision}` : ""}`,
      ...(pack.note ? ["", `> Degraded: ${safe(pack.note)}`] : []),
      ...(open.length ? ["", "**Open findings**", ...open.slice(0, 10).map((f) => `- ${safe(f.severity).slice(0, 40)}: ${safe(f.title).slice(0, 200)}`)] : []),
      "",
      `**Rollback.** ${safe(pack.rollback).slice(0, 300)}`,
      `**How to verify.** ${safe(pack.howToVerify).slice(0, 300)}`,
      ...(options.page ? ["", `**Pictures, videos and output.** [Evidence artifact](${options.page})`] : []),
      ...(pack.media.length ? ["", ...pack.media.map((m) => mediaLine(pack, m))] : []),
      ...(folded.length ? ["", "<details><summary>Details</summary>", "", ...folded, "", "</details>"] : []),
      SECTION_END,
    ];
    return lines.join("\n");
  };
  let rows = pack.scenarios.length;
  let text = build(rows);
  // Table rows first: halve until it fits, then settle by single rows.
  while (text.length > cap && rows > 0) {
    rows = text.length > cap * 1.5 ? Math.floor(rows / 2) : rows - 1;
    text = build(rows);
  }
  if (text.length <= cap) return text;
  // Something other than the table is too big: cut the middle and keep the end marker.
  const tail = `\n… (cut to fit)\n${SECTION_END}`;
  return text.slice(0, cap - tail.length) + tail;
}

/** The body without a previously merged section, and the blank lines it left. */
export function stripSection(body: string): string {
  const start = body.indexOf(SECTION_START);
  if (start === -1) return body;
  const end = body.indexOf(SECTION_END, start);
  if (end === -1) return body;
  const before = body.slice(0, start).replace(/\n+$/, "");
  const after = body.slice(end + SECTION_END.length).replace(/^\n+/, "");
  return before && after ? `${before}\n\n${after}` : `${before}${after}`;
}

/** The body's marked section (both markers included), or null when it has none. */
export function sectionOf(body: string): string | null {
  const start = body.indexOf(SECTION_START);
  const end = start === -1 ? -1 : body.indexOf(SECTION_END, start);
  return start !== -1 && end !== -1 ? body.slice(start, end + SECTION_END.length) : null;
}

/** Replaces the body's marked section with `section`, or appends it. */
export function mergeSection(body: string, section: string): string {
  const start = body.indexOf(SECTION_START);
  const end = start === -1 ? -1 : body.indexOf(SECTION_END, start);
  if (start !== -1 && end !== -1) return body.slice(0, start) + section.replace(/\n+$/, "") + body.slice(end + SECTION_END.length);
  const trimmed = body.replace(/\s+$/, "");
  return trimmed ? `${trimmed}\n\n${section}` : section;
}

/** The comment Ship upserts: the section plus a marker to find it by. */
export function renderEvidenceComment(pack: EvidencePack, options: SectionOptions = {}): string {
  return `${renderEvidenceSection(pack, { ...options, maxChars: (options.maxChars ?? BODY_CAP) - COMMENT_MARKER.length - 1 })}\n${COMMENT_MARKER}`;
}

/** A text as a code block that nothing in it can end. */
function block(text: string): string[] {
  const longest = Math.max(0, ...Array.from(text.matchAll(/`+/g), (run) => run[0].length));
  const fence = "`".repeat(Math.max(3, longest + 1));
  // GitHub refuses a body with a NUL in it.
  return [fence, text.replaceAll("\u0000", "").replace(/\n+$/, ""), fence];
}

/** The pack as the page of an artifact: what the section says, then the pictures and the videos in place and the text output. `texts`: the output to print, by
 *  its index in the pack's media, already redacted and checked. */
export function renderEvidencePage(pack: EvidencePack, texts: ReadonlyMap<number, string>): string {
  const videos: string[] = [];
  const pictures: string[] = [];
  const output: string[] = [];
  const files: string[] = [];
  for (const [i, m] of pack.media.entries()) {
    const text = texts.get(i);
    if (text !== undefined) output.push("", `<details><summary>${safe(m.label)}</summary>`, "", ...block(text), "", "</details>");
    // An output an earlier version of this page printed, and whose file is gone since.
    else if (isArtifactPage(m.url)) continue;
    // GitHub plays a video whose address is a whole paragraph.
    else if (m.kind === "video" && isAttachment(m.url)) videos.push("", mediaLine(pack, m), "", m.url);
    else if (isAttachment(m.url)) pictures.push("", `**${safe(m.label)}**`, "", `![${safe(m.label.replace(/[[\]]/g, ""))}](${m.url})`);
    else files.push(mediaLine(pack, m));
  }
  const part = (title: string, lines: string[]) => (lines.length ? ["", `### ${title}`, ...lines] : []);
  const shown = [...part("Video", videos), ...part("Pictures", pictures), ...part("Output", output), ...part("Files", files.length ? ["", ...files] : [])].join("\n");
  const section = renderEvidenceSection({ ...pack, media: [] }, { maxChars: BODY_CAP - shown.length - 1 });
  // The artifact has a name of its own, and only the PR body needs the markers.
  const said = section.slice(SECTION_START.length, -SECTION_END.length).replace("## Evidence", "").trim();
  return `${said}\n${shown}`.trimEnd();
}
