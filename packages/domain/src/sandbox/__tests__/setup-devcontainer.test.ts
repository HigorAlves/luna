import { describe, expect, it } from "vitest";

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
  it("is the proposal's own when it is the Dockerfile in the proposal's folder", () => {
    expect(setupDockerfileMismatch(proposed, ".devcontainer/Dockerfile")).toBeNull();
    expect(setupDockerfileMismatch({ dir: ".devcontainer/luna" }, ".devcontainer/luna/Dockerfile")).toBeNull();
  });

  it("is another file when the repository has a devcontainer that the machine reads first, and the reason says what to change", () => {
    // The default branch has `.devcontainer/luna/`: the machine reads it before the proposal's `.devcontainer/devcontainer.json`.
    const why = setupDockerfileMismatch(proposed, ".devcontainer/luna/Dockerfile");
    expect(why).toMatch(/would build \.devcontainer\/luna\/Dockerfile, not the proposal's \.devcontainer\/Dockerfile/);
    expect(why).toMatch(/dir: "\.devcontainer\/luna"/);
    expect(why).toMatch(/leave the devcontainer out/);
    expect(setupDockerfileMismatch(proposed, `docker/x\ny${"z".repeat(400)}`)!.length).toBeLessThan(700);
    expect(setupDockerfileMismatch(proposed, "docker/x\ny")).not.toMatch(/\n/);
  });
});
