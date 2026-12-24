import { describe, expect, it, vi } from "vitest";

import { GitHubError } from "@hardness/application/shared";
import { OctokitGitHub, type OctokitLike } from "../octokit.ts";

const HOST = "https://avatars.githubusercontent.com";
const png = new Uint8Array([137, 80, 78, 71]);
const image = (body: Uint8Array | string = png, type = "image/png") => new Response(body as BodyInit, { status: 200, headers: { "content-type": type } });
const redirect = (to: string) => new Response(null, { status: 302, headers: { location: to } });

/** `user` is what GET /users/{username} answers; `answers` are what the photo host answers, in order. */
function wire(user: unknown, answers: Array<Response | Error> = []) {
  const request = vi.fn(async () => {
    if (user instanceof Error) throw user;
    return { data: user };
  });
  const seen: Array<{ url: string; init: RequestInit }> = [];
  const plain = vi.fn(async (url: unknown, init?: RequestInit) => {
    seen.push({ url: String(url), init: init ?? {} });
    const next = answers.shift() ?? new Response("no more answers", { status: 500 });
    if (next instanceof Error) throw next;
    return next;
  }) as unknown as typeof fetch;
  const github = new OctokitGitHub({ request } as unknown as OctokitLike, undefined, plain);
  return { github, request, seen };
}
const withPhoto = (url = `${HOST}/u/1?v=4`) => ({ avatar_url: url });

describe("OctokitGitHub.avatar", () => {
  it("reads the user, asks for 64 px, and sends no token", async () => {
    const { github, request, seen } = wire(withPhoto(), [image()]);
    expect(await github.avatar("octocat")).toEqual({ bytes: png, contentType: "image/png" });
    expect(request).toHaveBeenCalledWith("GET /users/{username}", { username: "octocat" });
    const url = new URL(seen[0]!.url);
    expect(url.searchParams.get("s")).toBe("64");
    expect(url.searchParams.get("v")).toBe("4");
    expect(JSON.stringify(seen[0]!.init.headers)).not.toMatch(/authorization/i);
  });

  it("answers null for a user that GitHub does not know, and for a user with no link", async () => {
    expect(await wire(Object.assign(new Error("Not Found"), { status: 404 })).github.avatar("ghost")).toBeNull();
    expect(await wire({}).github.avatar("x")).toBeNull();
  });

  it("throws when the user call fails for another reason", async () => {
    await expect(wire(Object.assign(new Error("boom"), { status: 500 })).github.avatar("x")).rejects.toBeInstanceOf(GitHubError);
  });

  it("answers null for a type that is not a photo, and never serves SVG", async () => {
    expect(await wire(withPhoto(), [image("<html>", "text/html")]).github.avatar("x")).toBeNull();
    expect(await wire(withPhoto(), [image("<svg/>", "image/svg+xml")]).github.avatar("x")).toBeNull();
  });

  it("takes the type without its parameters", async () => {
    expect(await wire(withPhoto(), [image(png, "image/jpeg; charset=binary")]).github.avatar("x")).toEqual({ bytes: png, contentType: "image/jpeg" });
  });

  it.each([
    ["a host that is not allowed", "https://evil.example.com/u/1"],
    ["http", "http://avatars.githubusercontent.com/u/1"],
    ["a user and password", "https://a:b@avatars.githubusercontent.com/u/1"],
  ])("fetches nothing for %s", async (_name, link) => {
    const { github, seen } = wire(withPhoto(link), [image()]);
    expect(await github.avatar("x")).toBeNull();
    expect(seen).toEqual([]);
  });

  it("follows a redirect that is allowed, and refuses one to a bad host", async () => {
    expect(await wire(withPhoto(), [redirect(`${HOST}/u/2`), image()]).github.avatar("x")).toEqual({ bytes: png, contentType: "image/png" });
    const bad = wire(withPhoto(), [redirect("https://169.254.169.254/latest"), image()]);
    expect(await bad.github.avatar("x")).toBeNull();
    expect(bad.seen).toHaveLength(1);
  });

  it("follows three redirects at most", async () => {
    const hops = () => [1, 2, 3, 4].map((n) => redirect(`${HOST}/u/${n}`));
    expect(await wire(withPhoto(), [...hops(), image()]).github.avatar("x")).toBeNull();
    expect(await wire(withPhoto(), [...hops().slice(0, 3), image()]).github.avatar("x")).not.toBeNull();
  });

  it("answers null for a body over 256 KB, by its length or by what is read", async () => {
    const big = new Uint8Array(256 * 1024 + 1);
    expect(await wire(withPhoto(), [image(big)]).github.avatar("x")).toBeNull();
    const stream = new ReadableStream<Uint8Array>({ pull: (c) => c.enqueue(new Uint8Array(100 * 1024)) });
    expect(await wire(withPhoto(), [new Response(stream, { status: 200, headers: { "content-type": "image/png" } })]).github.avatar("x")).toBeNull();
  });

  it("answers null for a 404 of the photo host", async () => {
    expect(await wire(withPhoto(), [new Response("", { status: 404 })]).github.avatar("x")).toBeNull();
  });

  it.each([500, 503, 429])("throws for a %s of the photo host, so it is not kept as no photo", async (status) => {
    await expect(wire(withPhoto(), [new Response("", { status })]).github.avatar("x")).rejects.toMatchObject({ status });
  });

  it("throws when the photo host cannot be reached", async () => {
    await expect(wire(withPhoto(), [new TypeError("fetch failed")]).github.avatar("x")).rejects.toBeInstanceOf(GitHubError);
  });
});
