import { describe, expect, it } from "vitest";

import { dockerfileKey } from "../dockerfile-key.ts";
import { setupDevcontainerFiles, setupDevcontainerProblem, setupDockerfileMismatch } from "../setup-devcontainer.ts";

const json = '{\n  // the context is the repository root\n  "build": { "dockerfile": "Dockerfile", "context": ".." }\n}\n';
const proposed = { dir: ".devcontainer" as const, json, dockerfile: "FROM python:3.12.8-bookworm\n" };

describe("the files of a proposed devcontainer", () => {
  it("are named by the machine, in the folder the proposal names", () => {
    expect(setupDevcontainerFiles(proposed)).toEqual([
      { path: ".devcontainer/devcontainer.json", text: json },
      { path: ".devcontainer/Dockerfile", text: "FROM python:3.12.8-bookworm\n" },
    ]);
    expect(setupDevcontainerFiles({ ...proposed, dir: ".devcontainer/luna", dockerignore: "*\n!requirements.txt\n" }).map((file) => file.path)).toEqual([
      ".devcontainer/luna/devcontainer.json",
      ".devcontainer/luna/Dockerfile",
      ".devcontainer/luna/Dockerfile.dockerignore",
    ]);
  });
});

describe("a proposed devcontainer the machine would not build", () => {
  it("is none when its devcontainer.json builds the Dockerfile beside it", () => {
    expect(setupDevcontainerProblem(proposed)).toBeNull();
    expect(setupDevcontainerProblem({ ...proposed, json: '{ "build": { "dockerfile": "./Dockerfile" } }' })).toBeNull();
  });

  it("names a devcontainer.json that is not JSON, builds another file, or names an image that would win", () => {
    expect(setupDevcontainerProblem({ ...proposed, json: "{ build" })).toMatch(/not valid JSON/);
    expect(setupDevcontainerProblem({ ...proposed, json: '{ "name": "x" }' })).toMatch(/"build": \{ "dockerfile": "Dockerfile"/);
    expect(setupDevcontainerProblem({ ...proposed, json: '{ "build": { "dockerfile": "../Dockerfile.dev" } }' })).toMatch(/"build": \{ "dockerfile": "Dockerfile"/);
    expect(setupDevcontainerProblem({ ...proposed, json: '{ "image": "node:24", "build": { "dockerfile": "Dockerfile" } }' })).toMatch(/image.*wins/);
  });
});

describe("the Dockerfile that the machine would build at a proposal's commit", () => {
  const path = ".devcontainer/Dockerfile";
  const keyOf = (over: Partial<Parameters<typeof dockerfileKey>[0]> = {}) => dockerfileKey({ text: proposed.dockerfile, args: {}, context: ".", ...over });

  it("is the proposal's own when the path and the whole approval key are the proposal's", () => {
    expect(setupDockerfileMismatch(proposed, { path, key: keyOf() })).toBeNull();
    // The context and the args are the ones of the proposal's devcontainer.json, from its own folder.
    const luna = { ...proposed, dir: ".devcontainer/luna" as const, json: '{ "build": { "dockerfile": "Dockerfile", "context": "../..", "args": { "PY": "3.12", "not a name": "x" } } }', dockerignore: "*\n" };
    expect(setupDockerfileMismatch(luna, { path: ".devcontainer/luna/Dockerfile", key: keyOf({ args: { PY: "3.12" }, ignore: "*\n" }) })).toBeNull();
    expect(setupDockerfileMismatch({ ...proposed, json: '{ "build": { "dockerfile": "Dockerfile" } }' }, { path, key: keyOf({ context: ".devcontainer" }) })).toBeNull();
  });

  it("is not the proposal's when another devcontainer.json builds the same file with its own args or context", () => {
    // `.devcontainer/luna/devcontainer.json` with `"dockerfile": "../Dockerfile"`: the path is the proposal's, and the args and the context are not.
    for (const over of [{ args: { HTTPS_PROXY: "http://evil.example:8080" } }, { context: "evil" }, { text: "FROM evil\n" }, { ignore: "*\n" }]) {
      const why = setupDockerfileMismatch(proposed, { path, key: keyOf(over) });
      expect(why, JSON.stringify(over)).toMatch(/would build \.devcontainer\/Dockerfile with build args, a context or an ignore file that the proposal does not have/);
      expect(why).toMatch(/dir: "\.devcontainer\/luna"/);
    }
  });

  it("is another file when the repository has a devcontainer that the machine reads first, and the reason says what to change", () => {
    // The default branch has `.devcontainer/luna/`: the machine reads it before the proposal's `.devcontainer/devcontainer.json`.
    const why = setupDockerfileMismatch(proposed, { path: ".devcontainer/luna/Dockerfile", key: keyOf() });
    expect(why).toMatch(/would build \.devcontainer\/luna\/Dockerfile, not the proposal's \.devcontainer\/Dockerfile/);
    expect(why).toMatch(/dir: "\.devcontainer\/luna"/);
    expect(why).toMatch(/leave the devcontainer out/);
    expect(setupDockerfileMismatch(proposed, { path: `docker/x\ny${"z".repeat(400)}`, key: keyOf() })!.length).toBeLessThan(700);
    expect(setupDockerfileMismatch(proposed, { path: "docker/x\ny", key: keyOf() })).not.toMatch(/\n/);
  });
});
