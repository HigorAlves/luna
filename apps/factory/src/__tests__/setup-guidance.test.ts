// The setup pack and the `luna` plugin's `setup` skill give one result because they read one guidance (RFC 0019): the references of the
// factory skill `repo-setup` are the plugin's, byte for byte. A skill cannot include a file of another folder, so the text is kept twice and
// this test fails when the two differ. Change a reference in both folders in the same commit.
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

import { PACKS } from "@hardness/contracts";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..", "..", "..", "..");
const PLUGIN = join(ROOT, "tools", "plugins", "luna", "skills", "setup", "references");
const SKILL = join(ROOT, "apps", "factory", "plugin", "skills", "repo-setup");
const FACTORY = join(SKILL, "references");

describe("the setup guidance of the pack and of the plugin's skill", () => {
  it("is the same files", () => {
    expect(readdirSync(FACTORY).sort()).toEqual(readdirSync(PLUGIN).sort());
    expect(readdirSync(PLUGIN).sort()).toEqual(["check-splitting.md", "devcontainer.md", "luna-yaml.md"]);
  });

  it.each(["check-splitting.md", "devcontainer.md", "luna-yaml.md"])("%s is byte-for-byte equal in both folders", (name) => {
    expect(readFileSync(join(FACTORY, name)).equals(readFileSync(join(PLUGIN, name))), `${name} differs: copy the changed file to the other folder`).toBe(true);
  });

  it("is a skill of the setup pack, and its SKILL.md names each reference", () => {
    expect(PACKS.setup.kind === "agent" && PACKS.setup.skills).toContain("repo-setup");
    const text = readFileSync(join(SKILL, "SKILL.md"), "utf8");
    expect(text).toMatch(/^---\nname: repo-setup\n/);
    for (const name of readdirSync(FACTORY)) expect(text, name).toContain(`references/${name}`);
  });
});
