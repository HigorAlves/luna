import { describe, expect, it, vi } from "vitest";

import { fakeGitHub } from "@hardness/testing/github";
import { GitHubError } from "../../shared/github.ts";
import { GitHubAvatars } from "../github-avatars.ts";

const photo = { bytes: new Uint8Array([1, 2, 3]), contentType: "image/png" };

function wire() {
  const asks: string[] = [];
  const github = fakeGitHub({ avatar: async (login) => (asks.push(login), login === "octocat" ? photo : null) });
  let at = Date.parse("2026-12-01T10:00:00Z");
  const avatars = new GitHubAvatars({ github, now: () => new Date(at) });
  return { avatars, asks, github, later: (ms: number) => void (at += ms) };
}

describe("a GitHub person's photo", () => {
  it("asks GitHub once for two asks, and once for a person with no photo until the miss runs out", async () => {
    const { avatars, asks, later } = wire();
    expect(await avatars.avatar("octocat")).toEqual(photo);
    expect(await avatars.avatar("octocat")).toEqual(photo);
    expect(await avatars.avatar("nobody")).toBeNull();
    expect(await avatars.avatar("nobody")).toBeNull();
    expect(asks).toEqual(["octocat", "nobody"]);
    later(31 * 60_000);
    await avatars.avatar("nobody");
    await avatars.avatar("octocat");
    expect(asks).toEqual(["octocat", "nobody", "nobody"]);
    later(6 * 3_600_000);
    await avatars.avatar("octocat");
    expect(asks).toEqual(["octocat", "nobody", "nobody", "octocat"]);
  });

  it("keys the cache by the lowercase login", async () => {
    const { avatars, asks } = wire();
    await avatars.avatar("OctoCat");
    await avatars.avatar("octocat");
    expect(asks).toEqual(["OctoCat"]);
  });

  it("keeps 300 photos at most", async () => {
    const { avatars, asks } = wire();
    await avatars.avatar("octocat");
    for (let i = 0; i < 300; i++) await avatars.avatar(`p${i}`);
    await avatars.avatar("octocat");
    expect(asks.filter((login) => login === "octocat")).toHaveLength(2);
  });

  it("does not remember a failure", async () => {
    const { avatars, github, asks } = wire();
    const real = github.avatar.getMockImplementation()!;
    github.avatar.mockRejectedValueOnce(new GitHubError("busy", 503));
    await expect(avatars.avatar("octocat")).rejects.toThrow("busy");
    github.avatar.mockImplementation(real);
    expect(await avatars.avatar("octocat")).toEqual(photo);
    expect(asks).toEqual(["octocat"]);
  });

  it("fetches a person once for asks at the same time, and four people at most at once", async () => {
    const github = fakeGitHub();
    const opened: string[] = [];
    const gates = new Map<string, () => void>();
    let running = 0;
    let most = 0;
    github.avatar.mockImplementation((login: string) => {
      opened.push(login);
      running++;
      most = Math.max(most, running);
      return new Promise((resolve) => gates.set(login, () => { running--; resolve(login === "a1" ? photo : null); }));
    });
    const avatars = new GitHubAvatars({ github });
    const asks = [avatars.avatar("a1"), avatars.avatar("A1"), ...["p1", "p2", "p3", "p4", "p5"].map((id) => avatars.avatar(id))];
    await vi.waitFor(() => expect(opened).toHaveLength(4));
    expect(opened).toEqual(["a1", "p1", "p2", "p3"]);
    for (const id of ["a1", "p1", "p2", "p3"]) gates.get(id)!();
    await vi.waitFor(() => expect(opened).toHaveLength(6));
    for (const id of ["p4", "p5"]) gates.get(id)!();
    const got = await Promise.all(asks);
    expect(got[0]).toEqual(photo);
    expect(got[1]).toEqual(photo);
    expect(most).toBe(4);
  });
});
