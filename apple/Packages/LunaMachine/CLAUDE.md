# Package LunaMachine

Local package. Luna's client for the Luna machine (luna's HTTP API): wire types, MachineClient and its per-domain extensions, the /events reader, its address, Mirror, TicketPatch and Outbox. No dependencies, direct build only; `swift test` in its folder. docs/notch/MACHINE.md.

## Files

### LunaMachine/
- `ChangeSet.swift` — a set of changes that a session proposes for tickets: its rows, their states, and a limited token
- `ClientData.swift`
- `CredentialDesk.swift` — the rules
- `DockerCleanup.swift` — `/docker/usage`, `/docker/cleanup` and `settings/docker`'s values: the wire types, `DockerValues`, and `DockerDesk` (the usage, a cleanup that is a dry run first, its job read until it ends)
- `GitHubSettingsValues.swift` — `settings/github`'s values, typed: the review bots (`trustedBots`)
- `GitHubWire.swift` — the PR wire types, with `MyReview`, `updatedSinceMyReview`, the cheap facts and the blocker
- `InboxBook.swift` — the machine's list with a person's marks on top, the snoozed and done lists, which notices were heard
- `JiraMapping.swift`
- `JiraMappingDesk.swift`
- `Lenient.swift`
- `MachineChange.swift`
- `MachineGitHubActivity.swift` — GitHub's feed, a PR's story and checks, a line comment: the wire types
- `MachineDate.swift` — the backend's times, with or without a fraction
- `MachineDate.swift` — the backend's times, with or without a fraction
- `MachineClient+Changes.swift` — `/changes` (read, apply, dismiss) and `/agent/tokens` (a session's, and a terminal's with no session)
- `MachineClient+GitHub.swift`
- `MachineClient+Inbox.swift` — the inbox (`?state=`), its item's facts, the hints (`act`), the digest, the notices with their words
- `MachineClient+Jira.swift`
- `MachineClient+Ops.swift`
- `MachineClient+Planner.swift`
- `MachineClient+Projects.swift`
- `MachineClient+Settings.swift`
- `MachineClient+Tickets.swift`
- `MachineClient.swift`
- `MachineEndpoint.swift`
- `MachineJiraActivity.swift` — Jira's activity, a row's facts, an issue's history: the wire types
- `MachineError.swift`
- `MachinePath.swift`
- `MachineRefusal.swift`
- `MachineToken.swift`
- `MachineTransport.swift`
- `MachineWideSettings.swift`
- `MergePatch.swift`
- `Mirror.swift`
- `MirrorBook.swift`
- `OpsBacklog.swift`
- `OpsCompliance.swift`
- `OpsDesign.swift`
- `OpsEconomy.swift`
- `OpsFloor.swift`
- `OpsJobs.swift`
- `OpsLog.swift`
- `OpsNumbers.swift`
- `OpsRepos.swift`
- `OpsSeries.swift` — the Floor's numbers a day at a time (`/metrics/series`), the last runs (`/runs/recent`), a repository's activity and the economy's series; `compare` gives a tile its change
- `OpsText.swift`
- `OpsTickets.swift`
- `Outbox.swift`
- `OutgoingText.swift`
- `PlannerFields.swift`
- `ProjectDesk.swift`
- `ProjectSettings.swift`
- `ProposalBook.swift`
- `ReviewEdit.swift` — a review a person edits before the gate posts it: `ReviewEdit` (verdict, body, comment text, remove, restore; `edits` is only what changed), `ReviewEdits` (the decision's `edits`), `ReviewSeverity` (reads a leading `[Nit]` tag, never changes the text)
- `ServerSentEvents.swift`
- `SessionProposal.swift`
- `SettingsAreaDesk.swift`
- `StreamMessage.swift`
- `TaskBook.swift`
- `TaskFacts.swift`
- `TaskTimeline.swift` — the page
- `TaskTimes.swift`
- `TaskWire.swift`
- `TestsPage.swift` — the Tests tab: scenarios by criterion with verifying's verdicts
- `TicketCalls.swift`
- `TicketCard.swift`
- `TicketDetail.swift`
- `TicketDrop.swift`
- `TicketEdit.swift`
- `TicketOutgoing.swift`
- `TicketPages.swift`
- `TicketPatch.swift`
- `TicketSection.swift`
- `TicketStack.swift` — a ticket's stack: its parent, its children, the chain and its place in it
- `TicketStory.swift` — the ticket page's feed: groups by stage, cards, folds, passes rows, filters, tabs
- `TicketWorkbench.swift` — the ticket page's workbench: tabs with counts, the opening tab, the Overview tiles and gantt
- `TicketsBook.swift`
- `WireValue.swift`

## More from the old map

- `MergePatch` — RFC 7396 diff, a depth for areas merged at their top level
- `MachineClient+Projects` — /projects, their settings, check, import, reset and write-only secrets
- `ProjectSettings` — a project's settings by luna.yaml's keys: paths, the records the tabs edit, the Advanced part
- `MachineWideSettings` — settings/machine's and settings/planner's values, typed
- `SettingsAreaDesk` — an area as a form saved from Save; stale_rev adopts the machine's and says so
- `ProjectDesk` — the projects list and Add; one project's settings desk; budgets
