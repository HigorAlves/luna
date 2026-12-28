# RFC 0018 — discuss tickets in a session, on the machine's own MCP server

- **Author:** Higor Alves
- **Status:** Proposed (2026-12-27); set to Accepted when the last PR of the stack is merged
- **Created:** 2026-12-27
- **Discussion:** the PR that adds this file, and the PRs that carry the change
- **Related:** [RFC 0012](./0012-ticket-safety-and-stage-guard.md) (text of other people), [RFC 0013](./0013-designer-agents.md) (the bridge to other MCP servers), [RFC 0015](./0015-headless-backend-for-luna-notch.md) (a session proposes, a person accepts). RFC 0017 stays free for the packs' layout ([#270](https://github.com/HigorAlves/luna-tui/issues/270)).

## Summary

A person talks about a ticket in a session. The ticket is on the board or in Jira. When they agree on a decision, the session proposes one **change set**. The person sees it as one card, unticks what they do not want, and clicks Apply once. The machine then writes to Jira and to the board.

The machine owns the MCP server, the tools, the stored change sets and the apply step. Luna, the macOS app, connects its sessions to that server, shows the card and sends the click. A session in a terminal can connect to the same server.

## Context

- The tools that a session has today are in the app (`LunaMCPHost`). They comment on a Jira issue or create one. They do not edit, break down, move or archive.
- They do not show triage's record, the plan or the timeline, so a session cannot say why the machine did something.
- The machine has the use cases already: `Pipeline.update`, `answer`, `decide` and `archive`, and `JiraIssues.comment`, `transition`, `create` and `import`.
- The Jira port could set fields on an issue, but no use case called it. A new issue had no parent, no labels and no links.

## Goals

- One feature for three moments: before a decision, after triage, and while work is in progress.
- One card and one click for each decision.
- Edits go to Jira and to the board.
- Every client of the machine gets the same tools.

## Non-goals

- A session that applies its own proposal.
- Merge, close, delete, abort and review from a session. They stay forbidden.
- The split of one ticket into PR parts. Its parts keep the parent's Jira issue. A breakdown here is a planning split: each new ticket has its own issue.

## Decisions

### The machine serves MCP

`POST /agent/mcp` is a stateless Streamable HTTP endpoint with JSON answers. `/mcp` is already the status of the bridged servers.

A session gets a limited token. The machine keeps only its hash. The token opens `/agent/mcp` and nothing else, and no tool there applies a change set.

### Change sets

A change set is a list of items: `edit`, `create`, `comment`, `move`, `archive`, `answer`, `send_back` and `approve_plan`. The machine stores it. Apply takes the ticked rows and a hash of what the card showed.

- The machine checks every row before the first write. One row that is out of date stops the set, and nothing is sent.
- Rows run in this order: edits, new tickets, links, comments, moves, archive, and then the gate's answer.
- Each row keeps its result. A failed row can run again. A row with an unknown result is never sent again.
- A set that edits a ticket's text cannot approve its plan, because the plan was made for the old text.

### What a decision does

| Decision | Jira | Board |
|---|---|---|
| Better text | The issue is edited. | The ticket is edited. |
| Break it down | New issues under the same epic, linked to the original. An epic gets them as children. | New drafts, each with its issue. No work starts. |
| The original of a breakdown | A comment lists the new issues, and the issue moves to a closed status. An epic stays open. | Archived as split. |
| Not necessary | A comment gives the reason, and the issue moves. | Archived. |

### An edit of a Jira issue

- **The version is of the text.** An edit names the version of the text that it was written against: title, description, labels, priority and pictures. Jira's own `updated` also moves with each comment, so it would refuse edits that conflict with nothing.
- **The description field alone.** A read of an issue joins the project's rich-text fields to the description. An edit reads and writes the description field only, so those sections are not written twice.
- **Pictures stay.** Markdown cannot hold Jira's pictures. The machine puts each one back where the text says `(attachment)`, and any other at the end. The answer names the kinds of block that become plain words, such as a panel.
- **The machine's own edit is not news.** The ticket watch takes the edited fields as read. What another person changed in the same moment is still news.

### Links

The machine uses the site's link type for a split. A site without one gets "Relates". A site with neither gets no link, and the answer says so.

## Rollout

| # | Branch | Contents |
|---|---|---|
| 1 | `feat/jira-edit` | This RFC. An issue's text and its edit, a new issue's parent, labels, priority and fields, links |
| 2 | `feat/change-sets` | The change sets: store, propose, apply, dismiss |
| 3 | `feat/machine-mcp` | The limited tokens, `/agent/mcp` and its tools |
| 4 | `feat/sessions-machine-mcp` | Luna's sessions connect, the card, the Inbox |
| 5 | `feat/discuss-ticket` | Discuss buttons, fuller mentions, "Connect a terminal" |
| 6 | `feat/mcp-own-ticket` | The tools of a session's own ticket move to the machine |

The first three change only the machine.

## Risks

- **An agent with a shell** on the Mac can read the machine's full token file. The limited token does not remove that risk.
- **Jira projects differ** in their required fields, link types and closed statuses. The machine reads what the site offers and does not guess.
- **The direction of a link** and the pictures of an edited description are tested against recorded shapes, not against a real site.

## Notes on what was built

### 1. `feat/jira-edit`

- `GET /jira/issues/{site}/{key}/text` and `PATCH /jira/issues/{site}/{key}`. A stale version is 409 `jira_changed`.
- `POST /jira/issues` takes `parent`, `labels`, `priority` and `fields`. The machine holds `fields` to the project's create form before it sends anything.
- `JiraIssues.linkSplit` has no route. The change sets are its only caller.
- A ticket's record gets `jira.edited`, and the activity feed says which fields changed.
