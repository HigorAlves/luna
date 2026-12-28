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

A change set is a list of items: `edit`, `create`, `comment`, `move`, `archive`, `answer`, `send_back`, `approve_plan`, `hand_off`, `pr_open`, `pr_comment` and `pr_reply`. The machine stores it. Apply takes the ticked rows and a hash of what the card showed.

- The machine checks every row before the first write. One row that is out of date stops the set, and nothing is sent.
- Rows run in this order: edits, new tickets, links, comments, moves, archive, and then the gate's answer.
- Each row keeps its result. A failed row can run again. A row with an unknown result is never sent again.
- A set that edits a ticket's text cannot approve its plan, because the plan was made for the old text.

### A session's own ticket

A session can work a ticket. The machine's record says which ticket that is, and the session never says it. On that ticket alone, the session writes without a card: a comment, where the work stands, a tick on a subtask, and the ticket's own text, marked as the session's edit.

- These tools do not approve, move or end a ticket, and they do not start work.
- The hand-off to the machine's stages starts work, so it is a row of a change set. Its card shows the whole text that the stages start on, and what a session changed in it.
- What a session writes on GitHub is also a row. The card names the account that writes.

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

### 2. `feat/change-sets`

- The contract is in `packages/contracts/src/changes/`, the rules in `packages/domain/src/changes/`, and the use cases in `packages/application/src/changes/`. The table is `change_sets`. The machine removes a set 90 days after it was decided.
- `GET /changes`, `GET /changes/{id}`, `POST /changes/{id}/apply` and `POST /changes/{id}/dismiss`. No route proposes a set.
- **A proposal is checked in full.** The machine reads the board and Jira, fills in the text before each change, and holds each new issue to its project's create form. A proposal that cannot stand is refused with every reason at once, by row.
- **A later group of rows starts only when the one before it went through.** So the machine does not archive a ticket when one of its new tickets was not made. The other rows of the same group still run.
- **A row's steps are kept one by one.** A new ticket has three: the issue, its link and its draft. A retry does only the ones that are left, so it does not make a second issue.
- **An unknown result depends on the write.** Jira has no key for a write. A comment or a new issue whose answer never came is not sent again. For an edit or a move, the retry reads Jira first and does nothing when the change is there.
- **An archive by a change set is quiet.** `JiraSync` writes no comment and makes no move for it: the card's own rows say what Jira gets.
- **Criteria are the board's.** In Jira they are part of the description, so an edit of the criteria changes the ticket only. A new issue gets them as a checklist.
- **A part of a PR split** shares its parent's issue. A change of a part is written to the board only.
- **An epic stays open.** A set that breaks an epic down cannot move it to a done status.
- **A stop in the middle** is settled at the next start. A set of which nothing was sent waits again.
- The stream sends `changes.changed`. A terminal's set is an inbox item, and a session's set waits on its own card.

### 3. `feat/machine-mcp`

- The tools are in `packages/application/src/session-tools/`, their words in `packages/domain/src/session-tools/`, and the server in `packages/adapters/src/http/agent-mcp.ts`. The tokens are in the table `agent_tokens`.
- `POST /agent/tokens`, `GET /agent/tokens` and `DELETE /agent/tokens/{id}` need the machine's own token. A revoked token leaves the table, and one that is over leaves it when the next one is made.
- **A limited token limits something only on a machine that has a token of its own.** A machine on loopback may have none, and then its other routes ask for none.
- **A proposal answers on a stream.** An answer in JSON says nothing until it is complete, and Claude Code gives up a silent call after 5 minutes. `changes_propose` waits 4 minutes at most and keeps its stream alive. Every other tool answers in JSON. The card waits after that, and `changes_status` says what became of it.
- **A closed connection ends its call.** The card stays.
- **The same proposal twice is one card.** A client that sends its call again gets the set that waits.
- **A row names its target with one text**, `on`: a board number, a ticket's id or a Jira issue. A name that fits a ticket of the board is that ticket, and Jira is not asked. A name that fits two tickets is refused, with both.
- **Rows are flat** in the tool's schema, because some clients read no choice between objects. The contract of the change set holds each kind to its own fields.
- **Every ticket's text is marked as data**, also the text that the user wrote. The machine cannot tell who pasted what.
- **An agent sees its own proposals only** in `changes_status`.

### 4. `feat/sessions-machine-mcp`

- Luna gives every Claude Code and Codex session that it runs the machine's server, as `luna_harness`, beside its own. The tools that both have leave Luna's list. An older machine changes nothing. The name is Luna's own on purpose: Codex merges two servers of one name, and a server of the user's called `harness` stopped each thread.
- **The card has a desk of its own** (`ChangeDesk`). The machine holds a change set, and `ProposalDesk` holds what Luna itself sends. Each desk has one way out, and each is called by its card's button alone.
- **A session's token lives 72 hours.** Luna makes a new one when less than 24 hours are left, and revokes all of them when the session closes or Session tools go off.
- **A session that closes dismisses its open sets.** One that is being applied stays until it is done, and what came of it is said.
- **Some of the old `ticket_propose` is not in `changes_propose`**: an estimate, a due date, board labels and "start". New tickets are drafts, and you set those on the board.
- **A terminal's set shows in the window's Inbox only while Session tools are on.**
- A side question does not get the server.
- A machine at `localhost` behind a proxy is not covered: Luna's exception for proxies names 127.0.0.1.

### 5. `feat/discuss-ticket`

- **Discuss opens a draft and sends nothing.** An issue that has a ticket on the board opens the ticket, because the ticket holds the record of the work.
- **A Codex discussion starts on Read only.** Codex's Standard mode writes in the project without asking.
- **A mention's record comes from what the board already holds.** It does not read the plan's steps or the runs: `ticket_read` does. So a plan is only said to wait for approval.
- **A terminal's server has a name of its own**, `luna-terminal`, and Luna switches it off in the sessions that it runs. With one name, Codex would send the terminal's token in place of the session's.
- **The token is a variable's value.** Both CLIs read `LUNA_HARNESS_TOKEN` when they run, so no config file holds it (verified on Claude Code 2.1.352 and Codex 0.180.0).
- **Codex needs one more line**, `tool_timeout_sec = 300`: `codex mcp add` has no option for it.
- A terminal's token stays valid when Session tools go off. It ends after 90 days, or with Revoke.

### 6. `feat/mcp-own-ticket`

- `task_read`, `task_comment`, `task_status`, `task_check` and `task_update` are on the machine's server, in `packages/application/src/session-tools/own-ticket.ts`. A terminal's token does not list them, because a terminal holds no ticket.
- `ticket_handoff` and `github_propose` became the rows `hand_off`, `pr_open`, `pr_comment` and `pr_reply`. `GET /capabilities` says `ownTicket: true` for `agentMcp`. Luna drops its own tools only when it reads that.
- **`task_pr` stays in Luna.** It compares the pull request with the folder's branch and commit, and the machine cannot read the folder.
- **The run on the Mac follows the calls.** Luna reads them in the session's own stream. A comment stops Luna's comment at the end of the turn, and a status changes the run. Neither is sent a second time.
- **A status is not kept for later.** Luna's own tool put it in the outbox while the machine was away. The machine's tool fails, and the agent reads why.
- **The text before a session's edit** is kept with the ticket's session record. No client gets it but the hand-off's card. A person's edit of the same field removes it. When an earlier session wrote the field, the text before is not known, and the card says only that a session changed it.
- **A hand-off cannot be in one set with an edit of the same ticket's text.** The card would show a text that the stages do not start on.
- **A hand-off fits one text and one holder.** The machine sends nothing when the text moved after the card was shown, or when another session holds the ticket.
- **A GitHub row is held to the account that the card named.** A comment or a reply that may have gone is not sent again. A branch that has an open pull request gets no second one: the row gives the one that is there.
- **The machine pushes nothing.** `pr_open` needs a branch that is on GitHub, and the new pull request is not a draft.
- **A comment that is only `/ship` is refused**, because it is a command to the machine.
- **A text that reads as a secret is refused** by the tools that write on the ticket.
- `ticket_read` shows the subtasks with the ticket's text, because `task_check` names one by its number.
