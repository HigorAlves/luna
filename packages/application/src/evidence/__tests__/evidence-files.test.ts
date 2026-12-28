import type { EvidencePack } from "@hardness/contracts";
import { mkdtempSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { beforeEach, describe, expect, it } from "vitest";

import { fsPort } from "@hardness/testing/adapters/fs";
import { publishedFiles } from "../evidence-files.ts";
import { EvidenceStore } from "../evidence-store.ts";

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "files-"));
});
const put = (name: string, text = "data") => {
  writeFileSync(join(dir, name), text);
  return join(dir, name);
};
const web = (n: number) => `https://github.com/o/a/releases/download/luna-evidence/${n}.png`;
const filesOf = (media: EvidencePack["media"]) => publishedFiles({ fs: fsPort })({ media } as EvidencePack, dir);
const shown = async (media: EvidencePack["media"]) => Promise.all((await filesOf(media)).map(async (f) => [f.label, f.url, f.file?.name ?? null, f.file?.contentType ?? null, f.file ? (await f.file.read()).toString() : null]));

describe("the files of a published Evidence Pack", () => {
  it("hands each published picture, film and report with a name a person can read", async () => {
    expect(
      await shown([
        { kind: "screenshot", label: "Login page: error shown", url: web(1), localPath: put("a.png", "png") },
        { kind: "video", label: "walkthrough", url: web(2), localPath: put("b.mp4", "mp4") },
        { kind: "report", label: "terminal.txt", url: web(3), localPath: put("c.txt", "ok") },
      ]),
    ).toEqual([
      ["Login page: error shown", web(1), "evidence-1-login-page-error-shown.png", "image/png", "png"],
      ["walkthrough", web(2), "evidence-2-walkthrough.mp4", "video/mp4", "mp4"],
      ["terminal.txt", web(3), "evidence-3-terminal.txt", "text/plain", "ok"],
    ]);
  });

  it("leaves out what the pull request never got, and what is no evidence by itself", async () => {
    expect(
      await shown([
        { kind: "screenshot", label: "unread", url: put("u.png"), scanned: false },
        { kind: "har", label: "network", url: put("n.har") },
        { kind: "captions", label: "captions", url: web(4), localPath: put("c.vtt") },
        { kind: "cover", label: "cover", url: web(5), localPath: put("cover.png") },
      ]),
    ).toEqual([]);
  });

  it("checks a text file again, and keeps one with a finding, a link out of the folder and a lost copy to their link", async () => {
    const outside = join(mkdtempSync(join(tmpdir(), "outside-")), "x.png");
    writeFileSync(outside, "x");
    symlinkSync(outside, join(dir, "link.png"));
    const token = "gh" + "p_" + "f".repeat(36);
    const files = await filesOf([
      { kind: "report", label: "log", url: web(1), localPath: put("log.txt", `Authorization: Bearer ${token}`) },
      { kind: "screenshot", label: "link", url: web(2), localPath: join(dir, "link.png") },
      { kind: "screenshot", label: "lost", url: web(3), localPath: join(dir, "gone.png") },
      { kind: "screenshot", label: "old pack", url: web(4) },
    ]);
    expect(files.map((f) => [f.label, f.url, f.file])).toEqual([["log", web(1), null], ["link", web(2), null], ["lost", web(3), null], ["old pack", web(4), null]]);
  });

  it("sends the text that it checked, also when the file changes afterwards", async () => {
    const [log] = await filesOf([{ kind: "report", label: "log", url: web(1), localPath: put("log.txt", "12 passed") }]);
    put("log.txt", "something else");
    expect((await log!.file!.read()).toString()).toBe("12 passed");
  });

  it("finds the files of a pack that Ship stamped with a later commit: they stay in the folder of the first one", async () => {
    const store = new EvidenceStore(dir, fsPort);
    const [kept] = await store.keep("t1", "aaa1111", [{ label: "cart.png", path: put("cart.png", "png") }]);
    const pack = { commitSha: "bbb2222", media: [{ kind: "screenshot", label: "cart.png", url: web(1), localPath: kept!.path }] } as EvidencePack;
    const [file] = await publishedFiles({ fs: fsPort })(pack, store.taskDir("t1"));
    expect((await file!.file!.read()).toString()).toBe("png");
  });

  it("has a folder for one path segment only", () => {
    expect(() => new EvidenceStore(dir, fsPort).taskDir("../t1")).toThrow(/not a safe evidence path segment/);
  });
});
