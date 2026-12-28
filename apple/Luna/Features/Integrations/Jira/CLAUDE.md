# Features/Integrations/Jira

Jira as the Luna machine has it: issue types, links, sync, inbox rules and window views.

## Files

### Live/
- `JiraAvatars.swift` — people's Jira photos, asked of the machine once each and kept in memory only (the newest 200); a failure waits 10 min
- `JiraCommentDigest.swift` — context from the comments on the Import sheet's click: the prompt, the engine, the sheet's state
- `JiraMachine.swift`
- `JiraStore.swift`
- `JiraWindow.swift` — the view, the pick, the search and Filter, a key looked up, held while shown; each view's grouping, the feed's filter, the seen mark, Import's read

### Logic/
- `JiraFeed.swift` — What changed, pure: the machine's activity and the rows' comments by day, the seen line, the filters; an issue's Activity tab
- `JiraGroups.swift` — the groups of each view, pure: Luna's work or Jira status, Needs you, From intake, Due this week; the sidebar's counts
- `JiraHealth.swift` — the sync in words, pure: the pill, the sites, the notices, the popover, the band's line
- `JiraInbox.swift` — the rules, pure: the six views, the rows of each, sections by status category, counts, due at 23:59 in the account's zone, the criteria
- `JiraIssue.swift` — an issue as the machine read it, never stored; JiraKey; the machine's activity, a row's ticket, last event and comments, an issue's history
- `JiraLink.swift` — a ticket's one issue, in the ticket's JSON; its site and what Jira refused
- `JiraMachineStage.swift` — the machine's task states
- `JiraSettings.swift` — a project's Jira as the machine has it in force: site, project, intake, branch, Import carries
- `JiraStory.swift` — a row's story, pure: the ticket's run and why it needs you, the second line, its button, the dot, the next move, the comments and branch lines
- `JiraSurface.swift` — the window's keys on the registry
- `JiraTicketDraft.swift`

### Window/
- `JiraImportSheet.swift` — Import, as New task draws it from TaskSheetParts: the ticket before it is made, context from the comments, Import or Import and triage
- `JiraFeedView.swift` — What changed: the filters, days, the seen line, Mark all seen
- `JiraInspector.swift` — 400 pt: the header, the sync card, Activity · Comments · Description, the foot
- `JiraInspectorParts.swift` — the inspector's sync card, Activity, Comments, Description
- `JiraIssueRow.swift` — + JiraInk, JiraTypeTile, JiraLozengeView, JiraTicketChip: two lines, the second says what is happening; its menu has Discuss while a session can take the issue
- `JiraListView.swift` — the band (its line, Luna's work · Jira status, the pill, Filter, New issue), the notices, the groups or the feed, the keys; JiraNotSetUpCard; "Connect a Harness" with none
- `JiraMachineViews.swift` — the site's tag, what can't be read, Move, a send's facts and failure
- `JiraSheets.swift` — New issue, Comment in Jira
- `JiraSidebar.swift` — the search, the six views with their counts, the sites with their health and their projects
- `JiraSyncViews.swift` — the band's sync pill, its 392 pt popover, a site's dot, the notices

## Rules

- Jira mode follows `docs/design/plan/jira.html`.
- The machine words what happened (`jiraActivityOf`). The app words only its own facts: a comment, Jira's `updated`, the ticket's wait, the next move.
- The seen mark is the machine's (`POST /jira/seen`). The app holds it in memory.
- Nothing of an issue is stored.
- Times count up in a 30 s periodic `TimelineView` around the small view that shows them.
- The sync pill says "Reading Jira…" only on the first read and on a read the person started (R, Read again).
- No `Type.shared` here.

## Notes carried from the old map

Each block is the old Map entry that described this area; a name in it may now sit in a neighbouring folder of the same feature.

```
    Models/Jira/                JiraIssue (an issue as the machine read it, never stored; JiraKey), JiraLink (a ticket's one issue, in the
                                ticket's JSON), JiraSettings (a project's Jira as the machine has it in force: site, project, intake, branch,
                                Import carries), JiraMachineStage (the machine's task states), JiraSurface (the window's keys on the registry)
```

```
    Services/Integrations/Jira/ Jira as the Luna machine has it, nothing of Luna's own: JiraStore (what the machine last said: your issues, each
                                JiraWindow (the view, the pick, the search and Filter, a key looked up, held while shown)
```

```
    Views/Jira/                 JiraMachineViews (the site's tag, what can't be read, Move, a send's facts and failure); Jira as the Jira study draws it: JiraSidebar, JiraListView (the band, sections, keys; JiraNotSetUpCard; "Connect a Harness" with none),
                                JiraIssueRow (+ JiraInk, JiraTypeTile, JiraLozengeView, JiraTicketChip), JiraInspector (400 pt), JiraSheets (New issue, Comment in Jira), JiraImportSheet
                                (Import, as New task draws it from TaskSheetParts: the ticket before it is made, context from the comments,
                                Import or Import and triage)
```
