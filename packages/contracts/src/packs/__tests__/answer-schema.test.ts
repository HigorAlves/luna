import { describe, expect, it } from "vitest";
import { answerJsonSchema, PACKS, SETUP_FILE_MAX, SetupAnswer } from "../packs.ts";

/** Keywords the Claude CLI's strict `--json-schema` check rejects, which broke the setup stage on the live machine. */
const REJECTED = ["prefixItems"];

function keywords(node: unknown, found = new Set<string>()): Set<string> {
  if (Array.isArray(node)) node.forEach((item) => keywords(item, found));
  else if (node && typeof node === "object") {
    for (const [key, value] of Object.entries(node)) {
      found.add(key);
      keywords(value, found);
    }
  }
  return found;
}

describe("answerJsonSchema", () => {
  it("names no keyword the Claude CLI rejects, for every pack", () => {
    for (const pack of Object.values(PACKS)) {
      const found = keywords(answerJsonSchema(pack));
      for (const word of REJECTED) expect(found.has(word), `${pack.id}: ${word}`).toBe(false);
    }
  });

  it("keeps a tuple as a bounded array in the setup answer", () => {
    const schema = JSON.stringify(answerJsonSchema(PACKS.setup));
    expect(schema).not.toContain("prefixItems");
    expect(schema).toContain('"maxItems":2');
  });
});

describe("the setup answer's devcontainer (RFC 0019)", () => {
  const proposal = { kind: "proposal", summary: "a Python service", config: {} };
  const files = { dir: ".devcontainer", json: '{ "build": { "dockerfile": "Dockerfile", "context": ".." } }', dockerfile: "FROM python:3.12.8-bookworm\n" };

  it("takes the three files in one of the two folders the machine reads, and a proposal with none", () => {
    expect(SetupAnswer.safeParse(proposal).success).toBe(true);
    expect(SetupAnswer.parse({ ...proposal, devcontainer: files }).devcontainer).toEqual(files);
    expect(SetupAnswer.safeParse({ ...proposal, devcontainer: { ...files, dir: ".devcontainer/luna", dockerignore: "*\n!requirements.txt\n" } }).success).toBe(true);
  });

  it("refuses any other folder, a missing file and a text over its bound", () => {
    expect(SetupAnswer.safeParse({ ...proposal, devcontainer: { ...files, dir: ".devcontainer/../.github" } }).success).toBe(false);
    expect(SetupAnswer.safeParse({ ...proposal, devcontainer: { dir: ".devcontainer", json: files.json } }).success).toBe(false);
    expect(SetupAnswer.safeParse({ ...proposal, devcontainer: { ...files, dockerfile: "x".repeat(SETUP_FILE_MAX + 1) } }).success).toBe(false);
  });

  it("says the folders and the bounds in the schema the model answers on", () => {
    const schema = JSON.stringify(answerJsonSchema(PACKS.setup));
    expect(schema).toContain('"enum":[".devcontainer",".devcontainer/luna"]');
    expect(schema).toContain(`"maxLength":${SETUP_FILE_MAX}`);
  });
});
