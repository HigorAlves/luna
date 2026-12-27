import { describe, expect, it } from "vitest";

import { JiraAuthError, JiraError, JiraFieldsError, JiraForbiddenError, JiraNotFoundError, JiraRateLimitError, jiraWhy } from "@hardness/application/jira";
import { createJira, photoHostAllowed } from "../rest.ts";

interface Call {
  url: string;
  method: string;
  headers: Record<string, string>;
  body: unknown;
  redirect?: string;
}

type Answer = { status?: number; headers?: Record<string, string>; json?: unknown; text?: string; throws?: Error };

/** A fetch that answers from a queue (or a function of the call) and records every call. */
function wire(answer: Answer | Answer[] | ((call: Call) => Answer), over: { cloudId?: string } = {}) {
  const calls: Call[] = [];
  const queue = Array.isArray(answer) ? [...answer] : null;
  const fetchFake = (async (url: string, init: { method: string; headers: Record<string, string>; body?: string | FormData; redirect?: string }) => {
    const call: Call = { url, method: init.method, headers: init.headers, body: typeof init.body === "string" ? JSON.parse(init.body) : init.body, ...(init.redirect ? { redirect: init.redirect } : {}) };
    calls.push(call);
    const a: Answer = queue ? (queue.shift() ?? { status: 500, text: "queue empty" }) : typeof answer === "function" ? answer(call) : (answer as Answer);
    if (a.throws) throw a.throws;
    const status = a.status ?? 200;
    const text = a.text ?? (a.json === undefined ? "" : JSON.stringify(a.json));
    return { status, ok: status >= 200 && status < 300, headers: new Headers(a.headers ?? {}), text: async () => text };
  }) as unknown as typeof fetch;
  const slept: number[] = [];
  const jira = createJira({ site: "https://acme.atlassian.net/", email: "me@acme.com", token: "tok", fetch: fetchFake, sleep: async (ms) => void slept.push(ms), ...over });
  return { jira, calls, slept };
}

const text = (value: string) => ({ type: "text", text: value });
const issueJson = {
  key: "PLAT-123",
  fields: {
    summary: "Login page",
    description: { type: "doc", version: 1, content: [{ type: "paragraph", content: [text("Users sign in.")] }, { type: "bulletList", content: [{ type: "listItem", content: [{ type: "paragraph", content: [text("bad password errors")] }] }] }] },
    status: { name: "In Progress", statusCategory: { key: "indeterminate" } },
    issuetype: { name: "Story" },
    priority: { name: "High" },
    duedate: "2026-10-31",
    labels: ["luna"],
    reporter: { accountId: "R1", displayName: "Rita" },
    assignee: { accountId: "A1", displayName: "Ana" },
    components: [{ name: "payments" }],
    updated: "2026-10-28T10:00:00.000+0000",
    comment: { comments: [{ author: { accountId: "A1", displayName: "Marta" }, body: { type: "doc", version: 1, content: [{ type: "paragraph", content: [text("please")] }] }, created: "2026-10-27T09:00:00.000+0000" }] },
  },
};

describe("createJira", () => {
  it("reads an issue with basic auth and the fields the machine needs, description and comments as markdown", async () => {
    const { jira, calls } = wire({ json: issueJson });
    const issue = await jira.issue("PLAT-123");
    expect(calls[0]!.url).toBe("https://acme.atlassian.net/rest/api/3/issue/PLAT-123?fields=*all&expand=names%2Cchangelog");
    expect(calls[0]!.headers.Authorization).toBe(`Basic ${Buffer.from("me@acme.com:tok").toString("base64")}`);
    expect(issue).toEqual({
      key: "PLAT-123",
      url: "https://acme.atlassian.net/browse/PLAT-123",
      summary: "Login page",
      description: "Users sign in.\n\n- bad password errors",
      status: "In Progress",
      statusCategory: "indeterminate",
      issueType: "Story",
      priority: "High",
      dueAt: "2026-10-31",
      labels: ["luna"],
      updated: "2026-10-28T10:00:00.000+0000",
      reporter: { id: "R1", name: "Rita" },
      assignee: { id: "A1", name: "Ana" },
      components: ["payments"],
      comments: [{ author: "Marta", authorId: "A1", text: "please", created: "2026-10-27T09:00:00.000+0000" }],
    });
  });

  it("reads an issue whole: every field, with the names a site gives its custom fields", async () => {
    const { jira, calls } = wire({ json: issueJson });
    await jira.issue("PLAT-123");
    const query = new URL(calls[0]!.url).searchParams;
    expect([query.get("fields"), query.get("expand")]).toEqual(["*all", "names,changelog"]);
  });

  it("reads an issue's history oldest first, one change per history with all its items", async () => {
    const histories = [
      { created: "2026-10-29T10:00:00.000+0000", author: { accountId: "A1", displayName: "Ana" }, items: [{ field: "status", fromString: "To Do", toString: "In Progress" }, { field: "assignee", fromString: null, toString: "Ana" }] },
      { created: "2026-10-28T09:00:00.000+0000", items: [{ field: "priority", fromString: "Low", toString: "High" }] },
    ];
    const { jira } = wire({ json: { ...issueJson, changelog: { histories } } });
    const issue = await jira.issue("PLAT-123");
    expect(issue.changes).toEqual([
      { at: "2026-10-28T09:00:00.000+0000", author: "someone", authorId: null, items: [{ field: "priority", from: "Low", to: "High" }] },
      {
        at: "2026-10-29T10:00:00.000+0000",
        author: "Ana",
        authorId: "A1",
        items: [
          { field: "status", from: "To Do", to: "In Progress" },
          { field: "assignee", from: null, to: "Ana" },
        ],
      },
    ]);
  });

  it("gives no changes when the answer has no changelog, and for a search's rows", async () => {
    const one = wire({ json: issueJson });
    expect("changes" in (await one.jira.issue("PLAT-123"))).toBe(false);
    const many = wire({ json: { issues: [issueJson] } });
    const page = await many.jira.search("project = PLAT");
    expect("changes" in page.issues[0]!).toBe(false);
  });

  it("counts the comments from comment.total, not from the comments it holds", async () => {
    const { jira } = wire({ json: { ...issueJson, fields: { ...issueJson.fields, comment: { ...issueJson.fields.comment, total: 12 } } } });
    const issue = await jira.issue("PLAT-123");
    expect(issue.commentCount).toBe(12);
    expect(issue.comments).toHaveLength(1);
  });

  it("adds each rich-text custom field that holds text to the description, under its name", async () => {
    const doc = (...words: string[]) => ({ type: "doc", version: 1, content: words.map((w) => ({ type: "paragraph", content: [text(w)] })) });
    const custom = {
      customfield_10500: doc("Expected: the balance is zero."),
      customfield_10501: { type: "doc", version: 1, content: [] },
      customfield_10502: "a plain string field",
      customfield_10503: null,
      customfield_10504: doc("Steps: pay the invoice."),
    };
    const names = { customfield_10500: "Bug details", customfield_10501: "Empty notes", customfield_10502: "Preview URL" };
    const withText = wire({ json: { ...issueJson, names, fields: { ...issueJson.fields, ...custom } } });
    expect((await withText.jira.issue("PLAT-123")).description).toBe(
      "Users sign in.\n\n- bad password errors\n\n## Bug details\n\nExpected: the balance is zero.\n\n## customfield_10504\n\nSteps: pay the invoice.",
    );
    const onlyCustom = wire({ json: { ...issueJson, names, fields: { ...issueJson.fields, description: null, ...custom } } });
    expect((await onlyCustom.jira.issue("PLAT-123")).description).toBe("## Bug details\n\nExpected: the balance is zero.\n\n## customfield_10504\n\nSteps: pay the invoice.");
  });

  it("lists transitions with their target status and performs one with the transition body Jira expects", async () => {
    const { jira, calls } = wire([
      { json: { transitions: [{ id: "31", name: "Start", to: { name: "In Progress", statusCategory: { key: "indeterminate" } } }, { id: "41", name: "Finish", to: { name: "Done", statusCategory: { key: "done" } } }] } },
      { status: 204 },
    ]);
    expect(await jira.transitions("PLAT-123")).toEqual([
      { id: "31", name: "Start", to: { name: "In Progress", categoryKey: "indeterminate" } },
      { id: "41", name: "Finish", to: { name: "Done", categoryKey: "done" } },
    ]);
    await jira.transition("PLAT-123", "41", { customfield_10045: "https://github.com/o/a/pull/7" });
    expect(calls[1]).toMatchObject({ method: "POST", url: "https://acme.atlassian.net/rest/api/3/issue/PLAT-123/transitions", body: { transition: { id: "41" }, fields: { customfield_10045: "https://github.com/o/a/pull/7" } } });
    expect(calls[1]!.headers["Content-Type"]).toBe("application/json");
  });

  it("posts a comment as an ADF document built from the text, and edits fields with PUT", async () => {
    const { jira, calls } = wire([{ status: 201, json: { id: "1" } }, { status: 204 }]);
    await jira.comment("PLAT-123", "PR opened: https://github.com/o/a/pull/7\n\n- one\n- two");
    expect(calls[0]).toMatchObject({ method: "POST", url: "https://acme.atlassian.net/rest/api/3/issue/PLAT-123/comment" });
    expect(calls[0]!.body).toEqual({
      body: {
        type: "doc",
        version: 1,
        content: [
          { type: "paragraph", content: [text("PR opened: "), { type: "text", text: "https://github.com/o/a/pull/7", marks: [{ type: "link", attrs: { href: "https://github.com/o/a/pull/7" } }] }] },
          { type: "bulletList", content: [{ type: "listItem", content: [{ type: "paragraph", content: [text("one")] }] }, { type: "listItem", content: [{ type: "paragraph", content: [text("two")] }] }] },
        ],
      },
    });
    await jira.editFields("PLAT-123", { customfield_1: "x" });
    expect(calls[1]).toMatchObject({ method: "PUT", url: "https://acme.atlassian.net/rest/api/3/issue/PLAT-123", body: { fields: { customfield_1: "x" } } });
  });

  it("reads an issue's own text: the description alone, with what an edit keeps and what it loses", async () => {
    const picture = { type: "mediaSingle", attrs: { layout: "center" }, content: [{ type: "media", attrs: { type: "file", id: "m1", collection: "" } }] };
    const description = {
      type: "doc",
      version: 1,
      content: [
        { type: "paragraph", content: [text("Ask "), { type: "mention", attrs: { id: "A1", text: "@Ana" } }] },
        picture,
        { type: "panel", attrs: { panelType: "info" }, content: [{ type: "paragraph", content: [text("Note.")] }] },
        { type: "panel", attrs: { panelType: "info" }, content: [{ type: "paragraph", content: [text("Again.")] }] },
      ],
    };
    const report = { type: "doc", version: 1, content: [{ type: "paragraph", content: [text("Expected: zero.")] }] };
    const { jira, calls } = wire({ json: { ...issueJson, fields: { ...issueJson.fields, description, customfield_10500: report } } });
    expect(await jira.text("PLAT-123")).toEqual({
      summary: "Login page",
      description: "Ask @Ana\n\n(attachment)\n\nNote.\n\nAgain.",
      labels: ["luna"],
      priority: "High",
      media: [picture],
      loses: ["mention", "panel"],
    });
    expect(calls[0]!.url).toBe("https://acme.atlassian.net/rest/api/3/issue/PLAT-123?fields=summary%2Cdescription%2Clabels%2Cpriority");
  });

  it("writes a description from markdown with its pictures: each in its place, and any left out at the end", async () => {
    const picture = (id: string) => ({ type: "mediaSingle", attrs: { layout: "center" }, content: [{ type: "media", attrs: { type: "file", id, collection: "" } }] });
    const { jira, calls } = wire([{ status: 204 }, { status: 204 }]);
    await jira.editFields("PLAT-123", { summary: "Sign in", description: { markdown: "Before.\n\n(attachment)\n\nAfter.", media: [picture("m1"), picture("m2")] } });
    const said = (value: string) => ({ type: "paragraph", content: [text(value)] });
    expect(calls[0]).toMatchObject({ method: "PUT", body: { fields: { summary: "Sign in", description: { type: "doc", version: 1, content: [said("Before."), picture("m1"), said("After."), picture("m2")] } } } });
    await jira.editFields("PLAT-123", { description: { markdown: "", media: [picture("m1")] } });
    expect((calls[1]!.body as { fields: { description: { content: unknown[] } } }).fields.description.content.at(-1)).toEqual(picture("m1"));
  });

  it("creates an issue under a parent, with labels, a priority and the fields its project asks for", async () => {
    const { jira, calls } = wire({ status: 201, json: { key: "PLAT-201" } });
    await jira.createIssue("PLAT", "Story", "Login page", "Why.", { parent: "PLAT-9", labels: ["web"], priority: "High", fields: { customfield_1: { id: "7" }, customfield_2: { markdown: "Steps." } } });
    expect(calls[0]!.body).toMatchObject({
      fields: { project: { key: "PLAT" }, summary: "Login page", parent: { key: "PLAT-9" }, labels: ["web"], priority: { name: "High" }, customfield_1: { id: "7" }, customfield_2: { type: "doc", version: 1 } },
    });
  });

  it("lists the site's link types and links one issue to another", async () => {
    const { jira, calls } = wire([{ json: { issueLinkTypes: [{ id: "1", name: "Issue split", inward: "split from", outward: "split to", self: "x" }] } }, { status: 201 }]);
    expect(await jira.linkTypes()).toEqual([{ id: "1", name: "Issue split", inward: "split from", outward: "split to" }]);
    await jira.linkIssues("Issue split", "PLAT-1", "PLAT-2");
    expect(calls[1]).toMatchObject({ method: "POST", url: "https://acme.atlassian.net/rest/api/3/issueLink", body: { type: { name: "Issue split" }, inwardIssue: { key: "PLAT-1" }, outwardIssue: { key: "PLAT-2" } } });
  });

  it("searches with POST /search/jql, paging by nextPageToken, and creates an issue from markdown", async () => {
    const { jira, calls } = wire([{ json: { issues: [issueJson], nextPageToken: "abc", isLast: false } }, { json: { issues: [], isLast: true } }, { status: 201, json: { id: "9", key: "PLAT-200", self: "x" } }]);
    const first = await jira.search('project = PLAT AND labels = luna ORDER BY updated DESC', { maxResults: 15 });
    expect(calls[0]).toMatchObject({ method: "POST", url: "https://acme.atlassian.net/rest/api/3/search/jql", body: { jql: 'project = PLAT AND labels = luna ORDER BY updated DESC', maxResults: 15 } });
    expect((calls[0]!.body as { fields: string[] }).fields).toContain("summary");
    expect(first.issues.map((i) => i.key)).toEqual(["PLAT-123"]);
    expect(first.nextPageToken).toBe("abc");
    const second = await jira.search("project = PLAT", { nextPageToken: "abc" });
    expect(calls[1]!.body).toMatchObject({ nextPageToken: "abc", maxResults: 50 });
    expect(second).toEqual({ issues: [], nextPageToken: null });
    expect(await jira.createIssue("PLAT", "Story", "Login page", "Why.\n\n- [ ] errors show")).toEqual({ key: "PLAT-200", url: "https://acme.atlassian.net/browse/PLAT-200" });
    expect(calls[2]!.body).toMatchObject({ fields: { project: { key: "PLAT" }, issuetype: { name: "Story" }, summary: "Login page", description: { type: "doc", version: 1 } } });
  });

  it("answers who the token is and the project's status names, each once", async () => {
    const { jira } = wire([
      { json: { accountId: "A1", displayName: "Higor", emailAddress: "me@acme.com" } },
      { json: [{ name: "Story", statuses: [{ name: "To Do", statusCategory: { key: "new" } }, { name: "Done", statusCategory: { key: "done" } }] }, { name: "Bug", statuses: [{ name: "To Do", statusCategory: { key: "new" } }, { name: "Blocked", statusCategory: { key: "indeterminate" } }] }] },
    ]);
    expect(await jira.me()).toEqual({ accountId: "A1", displayName: "Higor", email: "me@acme.com", timeZone: null });
    expect(await jira.statuses("PLAT")).toEqual([{ name: "To Do", categoryKey: "new" }, { name: "Done", categoryKey: "done" }, { name: "Blocked", categoryKey: "indeterminate" }]);
  });

  it("honours Retry-After once on a 429, then gives up with a rate-limit message", async () => {
    const ok = { json: { accountId: "A1", displayName: "H" } };
    const limited = { status: 429, headers: { "Retry-After": "3" }, text: "slow down" };
    const once = wire([limited, ok]);
    await once.jira.me();
    expect(once.slept).toEqual([3000]);
    expect(once.calls).toHaveLength(2);
    const twice = wire([limited, limited]);
    await expect(twice.jira.me()).rejects.toThrow(/rate limit on GET myself: retry after 3s/);
  });

  it("retries a 5xx or a dropped connection twice with a growing pause, then reports the last failure", async () => {
    const ok = { json: { accountId: "A1", displayName: "H" } };
    const recovered = wire([{ status: 502, text: "bad gateway" }, { throws: new Error("fetch failed: ECONNRESET") }, ok]);
    await recovered.jira.me();
    expect(recovered.calls).toHaveLength(3);
    expect(recovered.slept).toEqual([1000, 3000]);
    const down = wire([{ status: 503, text: "down" }, { status: 503, text: "down" }, { status: 503, json: { errorMessages: ["still down"] } }]);
    const error = (await down.jira.me().catch((e: unknown) => e)) as JiraError;
    expect(error).toBeInstanceOf(JiraError);
    expect(error.message).toBe("GET myself: still down");
    expect(error.status).toBe(503);
    expect(down.calls).toHaveLength(3);
    const dropped = wire([{ throws: new Error("fetch failed") }, { throws: new Error("fetch failed") }, { throws: new Error("fetch failed") }]);
    await expect(dropped.jira.me()).rejects.toThrow("GET myself: fetch failed");
    expect(dropped.calls).toHaveLength(3);
    // A 4xx is Jira's answer, not a hiccup: no retry.
    const refused = wire([{ status: 400, text: "no" }, ok]);
    await expect(refused.jira.me()).rejects.toBeInstanceOf(JiraError);
    expect(refused.calls).toHaveLength(1);
  });

  it("turns a 401 into a clear token error (with the expiry when the answer names one), a 404 issue into JiraNotFoundError, and other failures into Jira's words", async () => {
    const expired = wire({ status: 401, json: { errorMessages: ["Token expired at 2026-11-01T00:00:00Z"] } });
    const error = await expired.jira.me().catch((e: unknown) => e);
    expect(error).toBeInstanceOf(JiraAuthError);
    expect((error as JiraAuthError).message).toMatch(/rejected the token.*expired or revoked.*Token expired/);
    expect((error as JiraAuthError).expiresAt).toBe("2026-11-01T00:00:00Z");
    const plain = wire({ status: 401, text: "Unauthorized" });
    expect(((await plain.jira.me().catch((e: unknown) => e)) as JiraAuthError).expiresAt).toBeNull();
    const missing = wire({ status: 404, json: { errorMessages: ["Issue does not exist or you do not have permission to see it."] } });
    await expect(missing.jira.issue("PLAT-9")).rejects.toBeInstanceOf(JiraNotFoundError);
    const refused = wire({ status: 400, json: { errorMessages: [], errors: { resolution: "Field 'resolution' is required" } } });
    const e = await refused.jira.transition("PLAT-1", "41").catch((x: unknown) => x);
    expect(e).toBeInstanceOf(JiraError);
    expect((e as JiraError).message).toBe("POST issue/PLAT-1/transitions: resolution: Field 'resolution' is required");
    expect((e as JiraError).status).toBe(400);
  });

  it("goes through api.atlassian.com for a scoped token while issue urls still point at the site", async () => {
    const { jira, calls } = wire({ json: issueJson }, { cloudId: "11111111-2222" });
    const issue = await jira.issue("PLAT-123");
    expect(calls[0]!.url).toMatch(/^https:\/\/api\.atlassian\.com\/ex\/jira\/11111111-2222\/rest\/api\/3\/issue\/PLAT-123\?/);
    expect(issue.url).toBe("https://acme.atlassian.net/browse/PLAT-123");
  });

  describe("attachments", () => {
    const meta = { id: "9001", filename: "q.csv", mimeType: "text/csv", size: 30, content: "https://acme.atlassian.net/rest/api/3/attachment/content/9001" };

    it("lists an issue's attachments", async () => {
      const { jira, calls } = wire({ json: { key: "PLAT-1", fields: { attachment: [meta, { id: "9002", filename: "x.png", mimeType: "image/png", size: 5 }] } } });
      expect(await jira.attachments("PLAT-1")).toEqual([
        { id: "9001", name: "q.csv", mimetype: "text/csv", size: 30 },
        { id: "9002", name: "x.png", mimetype: "image/png", size: 5 },
      ]);
      expect(calls[0]!.url).toBe("https://acme.atlassian.net/rest/api/3/issue/PLAT-1?fields=attachment");
    });

    it("attaches a file to an issue as a form, and answers the address a person opens it at", async () => {
      const { jira, calls } = wire({ json: [{ ...meta, id: "9003", filename: "evidence-1.png" }] }, { cloudId: "11111111-2222" });
      expect(await jira.attach("PLAT-1", { name: "evidence-1.png", contentType: "image/png", data: Buffer.from("png") })).toEqual({ id: "9003", url: "https://acme.atlassian.net/rest/api/3/attachment/content/9003" });
      const [call] = calls;
      expect([call!.method, call!.url]).toEqual(["POST", "https://api.atlassian.com/ex/jira/11111111-2222/rest/api/3/issue/PLAT-1/attachments"]);
      expect(call!.headers).toMatchObject({ "X-Atlassian-Token": "no-check" });
      // The boundary of the form is fetch's to name.
      expect(call!.headers["Content-Type"]).toBeUndefined();
      const sent = (call!.body as FormData).get("file") as File;
      expect([sent.name, sent.type, await sent.text()]).toEqual(["evidence-1.png", "image/png", "png"]);
    });

    it("says Jira's reason when it takes no file, and sends the file once", async () => {
      const { jira, calls } = wire({ status: 413, json: { errorMessages: ["The file is too large"] } });
      await expect(jira.attach("PLAT-1", { name: "a.mp4", contentType: "video/mp4", data: Buffer.from("x") })).rejects.toThrow("The file is too large");
      expect(calls).toHaveLength(1);
    });

    it("downloads a text attachment's content", async () => {
      const { jira, calls } = wire([{ json: meta }, { text: "1,Do you encrypt?" }]);
      expect(await jira.downloadAttachment("9001")).toEqual({ name: "q.csv", mimetype: "text/csv", text: "1,Do you encrypt?" });
      expect(calls.map((c) => c.url)).toEqual(["https://acme.atlassian.net/rest/api/3/attachment/9001", "https://acme.atlassian.net/rest/api/3/attachment/content/9001?redirect=false"]);
    });

    it("follows the redirect of an attachment's content to the media host, without the token, and no redirect that is not https", async () => {
      const media = "https://api.media.atlassian.com/file/9001/binary?token=m3dia";
      const { jira, calls } = wire([{ json: meta }, { status: 303, headers: { location: media } }, { text: "1,Do you encrypt?" }]);
      expect((await jira.downloadAttachment("9001")).text).toBe("1,Do you encrypt?");
      expect(calls[2]!.url).toBe(media);
      const header = (call: Call) => Object.entries(call.headers).find(([name]) => name.toLowerCase() === "authorization")?.[1];
      expect([header(calls[1]!) !== undefined, header(calls[2]!)]).toEqual([true, undefined]);
      const plain = wire([{ json: meta }, { status: 303, headers: { location: "http://api.media.atlassian.com/x" } }, { text: "x" }]);
      await expect(plain.jira.downloadAttachment("9001")).rejects.toBeInstanceOf(JiraError);
      expect(plain.calls).toHaveLength(2);
    });

    it("sends the token to its own host alone", async () => {
      const { jira, calls } = wire({ json: issueJson }, { cloudId: "11111111-2222" });
      await jira.issue("PLAT-123");
      expect(calls.map((c) => new URL(c.url).host)).toEqual(["api.atlassian.com"]);
    });

    it("refuses a binary attachment and one over 1 MB before reading its content", async () => {
      const png = wire({ json: { ...meta, filename: "x.png", mimeType: "image/png" } });
      await expect(png.jira.downloadAttachment("9001")).rejects.toThrow("not a text file");
      const big = wire({ json: { ...meta, size: 2_000_000 } });
      await expect(big.jira.downloadAttachment("9001")).rejects.toThrow("over 1 MB");
      expect(png.calls.length + big.calls.length).toBe(2);
    });
  });

  it("never follows a redirect with the token, and says so instead", async () => {
    const { jira, calls } = wire({ status: 302, headers: { Location: "https://evil.example/" } });
    const error = (await jira.me().catch((e: unknown) => e)) as JiraError;
    expect(calls[0]!.redirect).toBe("manual");
    expect(calls).toHaveLength(1);
    expect(error).toBeInstanceOf(JiraError);
    expect(error.message).toContain("redirect");
    expect(error.message).not.toContain("evil");
  });

  it("gives a 403 its own error, and a refused write the words of each field", async () => {
    const forbidden = wire({ status: 403, json: { errorMessages: ["You do not have permission"] } });
    await expect(forbidden.jira.comment("PLAT-1", "x")).rejects.toBeInstanceOf(JiraForbiddenError);
    const refused = wire({ status: 400, json: { errors: { resolution: "Field 'resolution' is required" } } });
    const error = (await refused.jira.transition("PLAT-1", "41").catch((e: unknown) => e)) as JiraFieldsError;
    expect(error).toBeInstanceOf(JiraFieldsError);
    expect(error.fields).toEqual({ resolution: "Field 'resolution' is required" });
    expect(error.status).toBe(400);
  });

  it("does not sleep through a long Retry-After: it gives up with the time Jira asked for", async () => {
    const long = wire({ status: 429, headers: { "Retry-After": "120" } });
    const error = (await long.jira.me().catch((e: unknown) => e)) as JiraRateLimitError;
    expect(error).toBeInstanceOf(JiraRateLimitError);
    expect(error.retryAfterMs).toBe(120_000);
    expect(long.slept).toEqual([]);
    expect(long.calls).toHaveLength(1);
  });

  it("does not send a write again after a failure that may have reached Jira", async () => {
    const failed = wire([{ status: 503, text: "down" }, { status: 201, json: { id: "7" } }]);
    await expect(failed.jira.comment("PLAT-1", "hello")).rejects.toBeInstanceOf(JiraError);
    expect(failed.calls).toHaveLength(1);
    const dropped = wire([{ throws: new Error("ECONNRESET") }, { status: 201, json: { key: "PLAT-9" } }]);
    await expect(dropped.jira.createIssue("PLAT", "Task", "x", "")).rejects.toBeInstanceOf(JiraError);
    expect(dropped.calls).toHaveLength(1);
  });

  it("answers the id of the comment it posted, and reads the ids of an issue's comments", async () => {
    const { jira } = wire([{ status: 201, json: { id: "10042" } }, { json: { ...issueJson, fields: { ...issueJson.fields, comment: { comments: [{ id: "77", ...issueJson.fields.comment.comments[0] }] } } } }]);
    expect(await jira.comment("PLAT-123", "hi")).toEqual({ id: "10042" });
    expect((await jira.issue("PLAT-123")).comments[0]).toMatchObject({ id: "77", author: "Marta" });
  });

  it("reads a transition's screen: its fields, what is required and what each may take", async () => {
    const { jira, calls } = wire({
      json: {
        transitions: [
          {
            id: "41",
            name: "Finish",
            to: { name: "Done", statusCategory: { key: "done" } },
            hasScreen: true,
            fields: {
              resolution: { required: true, name: "Resolution", schema: { type: "resolution", system: "resolution" }, allowedValues: [{ id: "1", name: "Fixed" }] },
              customfield_1: { required: false, name: "Root cause", hasDefaultValue: true, schema: { type: "option", custom: "com.atlassian.jira.plugin.system.customfieldtypes:select" }, allowedValues: [{ id: "9", value: "Code" }] },
              labels: { required: false, name: "Labels", schema: { type: "array", items: "string", system: "labels" } },
            },
          },
        ],
      },
    });
    const [t] = await jira.transitions("PLAT-123", { fields: true });
    expect(calls[0]!.url).toBe("https://acme.atlassian.net/rest/api/3/issue/PLAT-123/transitions?expand=transitions.fields");
    expect(t).toEqual({
      id: "41",
      name: "Finish",
      to: { name: "Done", categoryKey: "done" },
      hasScreen: true,
      fields: [
        { id: "resolution", name: "Resolution", required: true, hasDefault: false, type: "resolution", items: null, custom: null, allowed: [{ id: "1", name: "Fixed" }] },
        { id: "customfield_1", name: "Root cause", required: false, hasDefault: true, type: "option", items: null, custom: "com.atlassian.jira.plugin.system.customfieldtypes:select", allowed: [{ id: "9", name: "Code" }] },
        { id: "labels", name: "Labels", required: false, hasDefault: false, type: "array", items: "string", custom: null, allowed: null },
      ],
    });
  });

  it("reads what an issue goes under and its level, and the level of each issue type", async () => {
    const { jira } = wire([
      { json: { ...issueJson, fields: { ...issueJson.fields, issuetype: { name: "Story", hierarchyLevel: 0 }, parent: { key: "PLAT-9", fields: { summary: "The epic" } } } } },
      { json: { issueTypes: [{ id: "1", name: "Epic", subtask: false, hierarchyLevel: 1 }, { id: "2", name: "Sub-task", subtask: true, hierarchyLevel: -1 }] } },
    ]);
    expect(await jira.issue("PLAT-123")).toMatchObject({ parent: "PLAT-9", level: 0 });
    expect(await jira.issueTypes("PLAT")).toEqual([{ id: "1", name: "Epic", subtask: false, level: 1 }, { id: "2", name: "Sub-task", subtask: true, level: -1 }]);
  });

  it("writes a rich field as a document", async () => {
    const { jira, calls } = wire({ status: 204 });
    await jira.transition("PLAT-1", "41", { customfield_3: { markdown: "hi" }, resolution: { id: "1" } });
    expect(calls[0]!.body).toEqual({ transition: { id: "41" }, fields: { customfield_3: { type: "doc", version: 1, content: [{ type: "paragraph", content: [{ type: "text", text: "hi" }] }] }, resolution: { id: "1" } } });
  });

  it("lists every page of the projects, a project's issue types, the fields of a create form and the site's fields", async () => {
    const { jira, calls } = wire([
      { json: { values: [{ id: "1", key: "PLAT", name: "Platform" }], isLast: false } },
      { json: { values: [{ id: "2", key: "OPS", name: "Ops" }], isLast: true } },
      { json: { issueTypes: [{ id: "10", name: "Task", subtask: false }], total: 1 } },
      { json: { fields: [{ fieldId: "summary", name: "Summary", required: true, schema: { type: "string", system: "summary" } }], total: 1 } },
      { json: [{ id: "customfield_2", name: "PR", schema: { type: "string", custom: "x:url" } }, { id: "issuekey", name: "Key" }] },
    ]);
    expect((await jira.projects()).map((p) => p.key)).toEqual(["PLAT", "OPS"]);
    expect(calls[1]!.url).toContain("startAt=1");
    expect(await jira.issueTypes("PLAT")).toEqual([{ id: "10", name: "Task", subtask: false }]);
    expect((await jira.createFields("PLAT", "10"))[0]).toMatchObject({ id: "summary", required: true, type: "string" });
    expect((await jira.fields()).map((f) => [f.id, f.custom])).toEqual([["customfield_2", "x:url"], ["issuekey", null]]);
  });

  it("says nothing of Jira's words in a log line", async () => {
    const refused = wire({ status: 400, json: { errorMessages: ["summary: secret plan"] } });
    const error = await refused.jira.me().catch((e: unknown) => e);
    expect((error as Error).message).toContain("secret plan");
    expect(jiraWhy(error)).toBe("Jira answered 400");
    expect(jiraWhy(new Error("secret plan"))).toBe("Error");
  });
});

describe("avatar", () => {
  const SITE_HOST = "acme.atlassian.net";
  const user = (url: string | null) => ({ accountId: "A1", avatarUrls: url === null ? {} : { "48x48": url, "24x24": "https://other.example/small.png" } });
  type Reply = { status?: number; headers?: Record<string, string>; json?: unknown; body?: Uint8Array };
  /** The first answer is Jira's user lookup; every later one is a photo fetch, recorded with its Authorization header. */
  function photos(lookup: Reply, ...fetched: Reply[]) {
    const calls: Array<{ url: string; auth: string | undefined; redirect: string | undefined }> = [];
    const queue = [lookup, ...fetched];
    const fetchFake = (async (url: string, init: { headers?: Record<string, string>; redirect?: string }) => {
      calls.push({ url, auth: init.headers?.Authorization, redirect: init.redirect });
      const r = queue.shift() ?? { status: 500 };
      const body = r.json === undefined ? (r.body ?? new Uint8Array()) : JSON.stringify(r.json);
      return new Response(body as BodyInit, { status: r.status ?? 200, headers: r.headers ?? {} });
    }) as unknown as typeof fetch;
    return { jira: createJira({ site: `https://${SITE_HOST}`, email: "me@acme.com", token: "tok", fetch: fetchFake, sleep: async () => {} }), calls };
  }
  const png = new Uint8Array([137, 80, 78, 71]);
  const image = (type = "image/png", body = png): Reply => ({ headers: { "content-type": type }, body });
  const AUTH = `Basic ${Buffer.from("me@acme.com:tok").toString("base64")}`;

  it("asks for the person and reads the 48 px photo, with the site's auth on the site's own host", async () => {
    const { jira, calls } = photos({ json: user(`https://${SITE_HOST}/photo/A1`) }, image());
    expect(await jira.avatar("A1")).toEqual({ bytes: png, contentType: "image/png" });
    expect(calls[0]!.url).toBe(`https://${SITE_HOST}/rest/api/3/user?accountId=A1`);
    expect(calls[1]).toMatchObject({ url: `https://${SITE_HOST}/photo/A1`, auth: AUTH });
  });

  it("sends no auth to another host, and none after a redirect", async () => {
    const { jira, calls } = photos({ json: user("https://secure.gravatar.com/a.png") }, image("image/jpeg; charset=x"));
    expect((await jira.avatar("A1"))?.contentType).toBe("image/jpeg");
    expect(calls[1]!.auth).toBeUndefined();
    const hop = photos({ json: user(`https://${SITE_HOST}/photo/A1`) }, { status: 302, headers: { location: "https://cdn.example/a.webp" } }, image("image/webp"));
    expect((await hop.jira.avatar("A1"))?.contentType).toBe("image/webp");
    expect(hop.calls[2]).toMatchObject({ url: "https://cdn.example/a.webp", auth: undefined });
    const down = photos({ json: user(`https://${SITE_HOST}/p`) }, { status: 302, headers: { location: "http://cdn.example/a.png" } });
    expect(await down.jira.avatar("A1")).toBeNull();
  });

  it("tells a photo it could not read from a person with none, so the first is asked again", async () => {
    const down = photos({ json: user("https://cdn.example.com/a.png") }, { status: 503 });
    await expect(down.jira.avatar("A1")).rejects.toBeInstanceOf(JiraError);
    const busy = photos({ json: user("https://cdn.example.com/a.png") }, { status: 429 });
    await expect(busy.jira.avatar("A1")).rejects.toBeInstanceOf(JiraError);
    const gone = photos({ json: user("https://cdn.example.com/a.png") }, { status: 404 });
    expect(await gone.jira.avatar("A1")).toBeNull();
  });

  it("never fetches a photo, or follows its redirect, to an address or a name inside the network", async () => {
    for (const host of ["localhost", "127.0.0.1", "10.0.0.5", "[::1]", "printer.local", "db.internal", "intranet"]) expect(photoHostAllowed(host)).toBe(false);
    for (const host of ["avatar-management--avatars.us-west-2.prod.public.atl-paas.net", "secure.gravatar.com"]) expect(photoHostAllowed(host)).toBe(true);
    const { jira, calls } = photos({ json: user("https://cdn.example.com/a.png") }, { status: 302, headers: { location: "https://169.254.169.254/latest" } });
    expect(await jira.avatar("A1")).toBeNull();
    expect(calls.map((c) => c.url)).toEqual([expect.stringContaining("/user?accountId=A1"), "https://cdn.example.com/a.png"]);
  });

  it("refuses http, SVG, other types, a body over 256 KB and a photo that is not there", async () => {
    const http = photos({ json: user("http://secure.gravatar.com/a.png") });
    expect(await http.jira.avatar("A1")).toBeNull();
    expect(http.calls).toHaveLength(1);
    for (const type of ["image/svg+xml", "text/html", "application/octet-stream"]) expect(await photos({ json: user("https://c.example/a") }, image(type)).jira.avatar("A1"), type).toBeNull();
    expect(await photos({ json: user("https://c.example/a") }, image("image/png", new Uint8Array(256 * 1024 + 1))).jira.avatar("A1")).toBeNull();
    expect((await photos({ json: user("https://c.example/a") }, image("image/png", new Uint8Array(256 * 1024))).jira.avatar("A1"))?.bytes).toHaveLength(256 * 1024);
    expect(await photos({ json: user("https://c.example/a") }, { status: 404 }).jira.avatar("A1")).toBeNull();
    expect(await photos({ json: user(null) }).jira.avatar("A1")).toBeNull();
  });

  it("answers null for a person Jira does not know, and maps the site's errors as every call does", async () => {
    expect(await photos({ status: 404, json: { errorMessages: ["no user"] } }).jira.avatar("A1")).toBeNull();
    await expect(photos({ status: 401, json: {} }).jira.avatar("A1")).rejects.toBeInstanceOf(JiraAuthError);
    await expect(photos({ json: user(`https://${SITE_HOST}/p`) }, { status: 401 }).jira.avatar("A1")).rejects.toBeInstanceOf(JiraAuthError);
  });
});
