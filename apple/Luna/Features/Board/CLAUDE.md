# Features/Board

The one board (Luna Plan): tasks, the eight stages, Today, rituals, clocks and budgets, filters, plan clock, the board on the Luna machine, and the board's window views and Settings pane.

## Files

### Live/
- `AcceptanceWriter.swift`
- `BoardHotkey.swift` — ⌘⇧B: Luna's window from any app
- `BoardDayReader.swift` — what the machine says of a planner day (`GET /planner/days/{day}`), read while a ritual's step shows it; without the route, the steps work it out on the Mac
- `BoardInsightsReader.swift` — reads `/metrics` and `/metrics/series`, only while Insights shows
- `BoardMachineFacts.swift`
- `BoardNavigator.swift` — + the band: Board · Today; takes Jira, Git, the board, the calendar and PlanSay in init, so a view asks it (`events(on:)`, `say`) and never reaches a `.shared`
- `BoardPlanUndo.swift`
- `BoardStore.swift` — one board in LunaStore, a record per task; the old per-project JSON imported once
- `CreateAndTriage.swift` — New task's Create and triage and Jira's Import and triage: the machine's Start
- `PlanClock.swift` — the one timer; PlanClock and PlanSay take the store, the island, schedules, flags and the engine in init
- `ProjectFolders.swift` — a project's folder, per Mac
- `RepoDiscovery.swift` — the repositories under one root on this Mac, for New project: names, remotes, branches, last change; never watched
- `RunController.swift` — Start, the queue, a run's state and comments, replies, a harness's reports

### Live/Machine/
- `CardThumbs.swift`
- `LegacyBoardExport.swift` — the retired board, written out once
- `MachineBacking.swift` — the mirror, edits and conflicts; keeps the board for the next launch a while after it changes, off the main thread
- `MachineBoard.swift` — wires the store, the reports and the sessions to the machine
- `MachineBoardChanges.swift` — a change as its requests
- `MachineBoardClient.swift`
- `MachineBoardLocal.swift` — this Mac's part: a session's run choices
- `MachineBoardMap.swift` — a ticket as a card; `Made` keeps those whose parts didn't change
- `MachineReports.swift` — a session's, in the outbox
- `MachineTicketsSource.swift` — where it reads
- `TicketArtifacts.swift` — its evidence files, gone as it closes
- `TicketVerbs.swift` — what each verb asks first
- `TicketWorkspace.swift` — a ticket's page at work

### Logic/
- `BoardAttention.swift` — Needs a look: the counts of the shown open tickets, and the chips' look
- `BoardBulk.swift` — the verbs that the machine allows for every selected card
- `BoardCardState.swift` — the card's facts, each said once: what needs you, the state line, the properties
- `BoardClocks.swift`
- `BoardColumns.swift` — a stage's width (176 pt, Compact 168, Detailed 228, up to 360 pt) and its 32 pt rail
- `BoardFilters.swift` — the Filter menu's categories: options, values, live counts
- `BoardInsights.swift` — what Insights shows, pure: the flow from the machine's numbers and the shown tickets
- `BoardLanes.swift` — Rows: the lanes (None, Project, Priority, Engine) under the same eight stages
- `BoardLogic.swift` — the pure decisions: date columns, rollover, recurrence, capacity, run state
- `ReviewWords.swift` — a review gate's words and where a comment sits: the patch hunk round a line, the verdict, counts, the confirm's facts, the gate's own button
- `BoardModels.swift` — Board, BoardTask, BoardProject, BoardRun, BoardComment, recurrences
- `BoardSettingsRules.swift` — what a setting may be: planning before noon, the day's end after its start, the workday's grid
- `BoardStage.swift` — the eight fixed stages: group, purpose, Start prompt; a saved column's stage
- `CaptureParser.swift` — #label @project =45m tomorrow
- `DayPlanner.swift` — Suggest times: the times, the banner's words, one kept or all
- `RitualDays.swift` — what each ritual step shows, pure: Look back, What you did, What's left, Tomorrow, the Move menu's days, from the machine's day summary or the Mac's fallbacks
- `Rituals.swift` — the rituals' decisions, pure: steps (Fit the day skipped when the day fits), the hour's ritual and prompt, Not today apart from done
- `TimeInsights.swift` — Usage's Time card
- `TicketGlance.swift` — the ticket sidebar's words, pure: the one card, the stage strip, the rows that are true, the properties, the activity
- `TicketParts.swift` — a split ticket's parts, pure: in part order, each with its repository, state, PR and the parts it waits for
- `TodayPlan.swift` — Today's decisions, pure: the week and its loads, Not planned by stage, the tray and the timed cards, the day's load with meetings, its gaps, the hours, one clock

### Settings/
- `BoardClocksSection.swift` — its Clocks: the machine's SLA gate and cycle
- `BoardLabelsSection.swift` — colour, rename, delete
- `BoardSettingsPane.swift` — Settings → Harness → Tickets & Planner: the rituals, your day with its time zone, rollover, the timebox, features, bound to the machine

### Window/
- `BoardBulkBar.swift` — the bulk bar: the verbs that the machine allows for every selected card, one question for the batch
- `BoardCardView.swift` — three sizes (Compact, Standard, Detailed); each fact once: the footer band says what needs you (its verb and clock), one state line says what the machine does, and chips are properties only (`BoardCardState`); PriorityGlyph
- `BoardColumnView.swift` — a stage's header (its count, the live count, + and ⋯ on hover, what a drop does), its 32 pt rail, its cell
- `BoardDisplayMenu.swift` — the study's Display: a live preview card, Layout, Rows or Group by, Order, Empty stages, Done, Card size, On cards by group, Activity, Evidence pictures; Reset and Save to view
- `BoardEmptyViews.swift` — the empty board (where new tickets land, New ticket and Import from Jira) and the footer's link style
- `BoardGrid.swift` — the stages, or the lanes of Rows, as one grid of cells
- `BoardFilterMenu.swift` — the study's Filters: the filter bar's tokens, the Filter menu, Save as view
- `BoardKeys.swift` — + the Inbox's chip keys
- `BoardMachineKeys.swift`
- `BoardSidebar.swift`
- `BoardStageMenu.swift` — a stage's ⋯ menu: Fold, Select all, Show only, the stage in Insights
- `BoardStrip.swift` — "Needs a look" and the filter tokens, only when something needs a look or a filter is on
- `BoardInsightsPanel.swift` — Insights: the board's flow, read while it shows
- `BoardTaskInspector.swift` — beside the board
- `BoardTaskPage.swift` — the full page, in place of the board, ⌘↩
- `BoardView.swift` — Board: the eight stages under Plan · Make · Ship; Today: TodayView; the band, the bulk bar, Suggest times on Today's tray
- `ClockViews.swift` — BudgetRow
- `DescriptionEditor.swift`
- `LiveBand.swift`
- `NewProjectSheet.swift` — Sessions' Open project: the repositories found, the machine's projects marked
- `NewTaskSheet.swift` — the study's New task: lands in Intake, Quick Capture's tokens in the title, the task's chips, criteria and subtasks, the agent's row; Create, or Create and triage
- `RitualPlanSteps.swift` — Plan the day's steps: Look back, Choose today, Fit the day (only when over), Timebox with Suggest times
- `RitualRow.swift` — one row, one control: `MoveControl` with each day's free time; no Done
- `RitualShutSteps.swift` — Shut down's steps: What you did, What's left (one Move control a row, All to tomorrow), Tomorrow
- `RitualView.swift` — the rituals' frame: the band's steps, the step, Back and Next, the keys
- `TaskParts.swift` — TaskWords, the chips and pickers, GreenCheckboxStyle, CommentRow
- `TaskSheetParts.swift` — the sheet's pieces, Jira's Import sheet's too
- `TimeboxRail.swift` — the day over the calendars: gaps with their length, blocks that say what needs you, the Now block with Focus, suggestions kept one by one
- `TodayDayBar.swift` — the week and the day's load, said once
- `TodayDisplayMenu.swift` — Today's Display, saved at once
- `TodayNotPlanned.swift` — Not planned by stage, Compact cards; a 32 pt rail when folded or when the inspector opens
- `TodayTray.swift` — No time yet: the prompt, the banner, Standard cards, Suggest times
- `TodayView.swift` — the study's Today: the day bar, Not planned beside the day, the tray over the timeline

### Window/Ticket/
- `TaskBodySections.swift` — description, criteria "3 of 4" with passed-in, subtasks
- `TaskRailViews.swift` — TaskTag, RailValue, the labels editor; the Kind, Type, stage, due and engine words the glance, the workbench and the Inbox share
- `TaskTabViews.swift` — an activity row, the comment box; tests, the live pull request
- `TaskTimelineViews.swift` — TaskTimelineMode, the actor marks and avatars, TaskQuote
- `TicketGlanceView.swift` — the sidebar beside the board: one scroll, the comment box pinned; its words are `TicketGlance`'s, its keys `TicketGlanceKeys` over the page's gate
- `TicketGlanceSections.swift` — the stage strip, a status row, Properties with the Add line, the last of Activity
- `TicketStatusCard.swift` — the sidebar's one card: what happens, who it waits on, the gate's buttons
- `TicketPageParts.swift` — the gate buttons, conflicts, the unmade and offline bodies, the key footer, prompts
- `TicketReviewViews.swift` — the review a gate would post: the verdict chip, the body (three lines, Read all), each line comment as a card under its hunk, the replies; Edit, Remove, Restore
- `TicketSectionViews.swift` — the shared text pieces (block, Markdown, bullets, row, mark) and the gates' own views: Question, Stopped, Result, Design
- `TicketPlanViews.swift` — `TicketPlanWords`, the plan's words; `TicketPlanOutcome`, what a plan that isn't one says (the reply, the archive, the split)
- `TicketStoryPage.swift` — the ticket page: band, the story left and the workbench right (a sheet under 1300 pt), the page's keys and gate rows
- `TicketStoryFeed.swift` — the left pane: title, filter, pinned stage strip (jump and spy), the feed of stages, events, cards and folds
- `TicketWorkbenchView.swift` — the right pane: properties row, the tab bar (a glyph and what each tab holds: "Plan v2", "Tests 9 of 14", "Pull request #1010"), the tab; Changes fills the pane
- `TicketOverview.swift` — Overview: the Time, Spend, Quality and state tiles, and where the time went, stage by stage (`TicketWorkbench.Overview.byStage`: one row a stage on one scale)
- `TicketWorkbenchParts.swift` — the properties row, links and parts; `Bench`, the tabs' shared pieces (section head, chips, meter, stack bar, legend key, small button, box, two columns, ring)
- `TicketPlanTab.swift` — Plan: the version switch (our own, never a segmented Picker), the risk panel, steps one line each, criteria with their scenarios, the code map in a line; brief, approval, triage record and history folded
- `TicketPullRequestTab.swift` — Pull request: head, the five facts, at the ship gate the release question and checklist short, review threads, checks, what the evidence proves
- `TicketRunsTab.swift` — Runs: spend (a bar a run, the running total, the ceiling) and the runs' table, a failed run with its error
- `TicketEvidenceTab.swift` — Evidence: scenarios passed, the media as thumbnails (read through the machine, kept in memory only), what it proves, how to check it
- `TicketEvidencePreview.swift` — an evidence file in a sheet, as a run's log opens: Markdown drawn, a picture whole, a video played (AVKit), other text as it is; "Open in its app" beside Close
- `TicketChangesTab.swift` — Changes: the file list and the picked file's diff with its line numbers
- `TicketTestsTab.swift` — Tests: the ring with coverage and mutation, the cases failing first, coverage by file
- `TicketSuggestionCard.swift` — triage's suggested hours and labels while some wait to be taken: Accept, a check per value, Dismiss; never applied by itself; TicketHints: its words, the card's chip, "N comments since this plan"

## Notes carried from the old map

Each block is the old Map entry that described this area; a name in it may now sit in a neighbouring folder of the same feature.

```
    Views/Board/                the one board (Luna Plan), as the Luna UI Study's Board page draws it: BoardView (Board: the eight stages
                                under Plan · Make · Ship; Today: TodayView; the band, the bulk bar, Suggest times on Today's tray) + BoardFilterMenu (the
                                study's Filters: the filter bar's tokens, the Filter menu, Save as view) + BoardDisplayMenu,
                                BoardColumnView (a stage's header (its count, the live count, + and ⋯ on hover, what a drop does), its 32 pt rail, its cell),
                                BoardCardView (three sizes (Compact, Standard, Detailed); each fact once: the footer band says what needs you (its verb and clock), one state line says what the machine does, and chips are properties only (`BoardCardState`); PriorityGlyph) + LiveBand, TodayView (the study's Today: the day bar, Not planned beside the day, the
                                tray over the timeline) + TimeboxRail (the day over the calendars: gaps with their length, blocks that say what needs you, the Now block with Focus, suggestions kept one by one), the task as the study draws it:
                                BoardTaskInspector (the glance beside the board) and BoardTaskPage (the full page, in place of the board, ⌘↩): both hosts of one
                                TicketHost (Ticket/), over TaskParts (TaskWords, the chips and pickers, GreenCheckboxStyle, CommentRow),
                                + EngineMenus (RunEngineLabel, the composer's engine rows)
                                + DescriptionEditor, ClockViews (BudgetRow), MachineConnectCard (Views/Machine: the one "Connect a Harness" state, for the board, Today, the Inbox, Git, Jira, Harness mode and the Machine group's panes),
                                AppleStartSheet (the gate's question at Start on a big ticket for Apple),
                                NewTaskSheet (the study's New task: lands in Intake, Quick Capture's tokens in the title, the task's chips,
                                criteria and subtasks, the agent's row; Create, or Create and triage) on TaskSheetParts (the sheet's pieces,
                                Jira's Import sheet's too), NewProjectSheet (Sessions' Open project: the repositories found, the machine's projects marked), RitualView (the rituals' frame: the band's steps, the step, Back and Next, the keys),
                                BoardSidebar, BoardKeys (+ the Inbox's chip keys),
                                InboxPane (the Inbox's pane as five layers: the decision with its verbs once, what each verb does, the facts, the evidence of its kind (a plan, what a run said, a pull request's checks, review, merge, threads and files), and a context rail with properties and a quiet Activity; the column is 780 to 880 pt, the rail beside it from 1100 pt; `InboxMachine.layers` words it, derived in the app),
                                InboxMachineView (the Inbox while the machine works it out: the digest's strip, the source chips, the stream's lanes and the picked row's pane, the registry's keys,
                                InboxResultsCard) + InboxDigestView (DigestView's groups),
                                InboxChatParts (ChatPriorityBadge, ChatUndoToast)
```

```
    Services/Board/             BoardModels (Board, BoardTask, BoardProject, BoardRun, BoardComment, recurrences),
                                BoardStage (the eight fixed stages: group, purpose, Start prompt; a saved column's stage),
                                BoardFilters (the Filter menu's categories: options, values, live counts), TodayPlan (Today's
                                decisions, pure: the week and its loads, Not planned by stage, the tray and the timed cards, the day's load with meetings, its gaps, the hours, one clock), Rituals (the
                                rituals' decisions, pure: steps (Fit the day skipped when the day fits), the hour's ritual and prompt, Not today apart from done),
                                BoardClocks + BoardBudget (the study's clocks and budgets, pure: computed when shown, never stored),
                                BoardSettingsRules (what a setting may be: planning before noon, the day's end after its start, the workday's grid),
                                BoardLogic (the pure decisions: date columns, rollover, recurrence, capacity, run state), BoardStore (one board
                                in LunaStore, a record per task; the old per-project JSON imported once), ProjectFolders (a project's folder,
                                per Mac), RunController (Start, the queue, a run's state and comments, replies, a harness's reports),
                                CreateAndTriage (New task's Create and triage and Jira's Import and triage: the machine's Start), RepoDiscovery (the repositories
                                under one root on this Mac, for New project: names, remotes, branches, last change; never watched),
                                CaptureParser (#label @project =45m tomorrow), DayPlanner (Suggest times: the times, the banner's words, one kept or all) + PlanSuggestions, TimeInsights (Usage's Time card),
                                PlanClock (the one timer) + PlanSay (the buddy's nudges, held) + PlanHotkeys (⌃⌥Q), BoardNavigator
                                (+ the band: Board · Today), Inbox (pure: what this Mac holds for you on the machine's board, the counts, the old view; its
                                live facts from RunController and HookServer's queuemachine'spull requests), InboxNeeds (what needs you, cached once per change: the badge's, the header's, Up next's), InboxDeck (the notch's Inbox at work:
                                the queue cached per change of its sources (`entries()`, with the asks only the terminal can answer), the visit,
                                its keys while it shows or a waiting session docks its card (InboxCardKeys), every button's one path, Inbox zero's beat), InboxMachine (what the Luna machine lists, in both builds; who reads what, the splits, where each
                                item opens, the digest's line, marks, approve all) + InboxMachineVerbs (what is asked first) + InboxSay (its notices, the
                                buddy's line, each once),
                                InboxChat (pure: the priority's badge and snooze rows)
```

```
    Services/Board/Machine/     the board on the Luna machine, its only backing: MachineBacking (the mirror, edits and conflicts), MachineBoardMap (a ticket as a card),
                                MachineBoardChanges (a change as its requests), MachineBoardLocal (this Mac's part: a session's run choices), LegacyBoardExport (the retired board, written out once), MachineTicketsSource (where it reads), MachineReports (a session's, in the outbox),
                                MachineBoard (wires the store, the reports and the sessions to the machine), TicketVerbs (what each verb asks first), ReviewEditor (what you changed in the review a gate would post, in memory), TicketWorkspace (a ticket's page at work), TicketArtifacts (its evidence files, gone as it closes)
```

```
    Services/Board/BoardMachineFacts what the machine says of a ticket, on its card
```

```
    Views/Board/Ticket/         a ticket as the Luna UI Study's TaskDetail + TaskTimeline (the page); beside the board the ticket is a glance (TicketGlanceView, TicketStatusCard, TicketGlanceSections):
                                TicketStoryPage (the shell: band, the story left and the workbench right, keys), TicketStoryFeed (title, filter, the pinned stage strip, the feed),
                                TicketWorkbenchView (the properties row and the tabs) with TicketOverview (the tiles and where the time went), a file per tab (TicketPlanTab, TicketPullRequestTab, TicketRunsTab, TicketEvidenceTab, TicketChangesTab, TicketTestsTab) and TicketWorkbenchParts (the properties row, the tabs' shared pieces),
                                TaskRailViews (TaskTag, RailValue and the shared words), TaskBodySections (description,
                                criteria "3 of 4" with passed-in, subtasks), TaskTimelineViews (the actor marks, TaskQuote),
                                TicketSuggestionCard (triage's suggested hours and labels while some wait to be taken: Accept, a check per value, Dismiss; never applied by itself; TicketHints: its words, the card's chip, "N comments since this plan"),
                                TaskTabViews (an activity row, the comment box; tests, the live pull request), TicketPageParts (the gate buttons, conflicts,
                                prompts), TicketPlanViews (Review and Plan), TicketSectionViews (the machine's other sections as tabs: Result, Question, Stopped, Design, Evidence, Runs, Changes)
```

```
    Views/Board/BoardMachineKeys the machine board's keys (BoardKeyed), its questions and refusals (BoardAnswers), the Inbox's own read failing (BoardOfflineCard), a ticket as page or glance (TicketHost)
```

```
    Services/Board/BoardPlanUndo what a kept day plan changed, for its one Undo
```


## Rules that belong here

Moved from the root CLAUDE.md, which keeps a pointer.

### The board and the plan
- The ticket page is the story and the workbench (`docs/design/plan/ticket-page.html`): the stages and events as one feed on the left, the ticket's own tabs on the right (a sheet under 1300 pt); `TicketStoryPage` holds the keys, `TicketGlanceView` stays the sidebar.
- The ticket sidebar is a glance (`docs/design/plan/ticket-sidebar.html`): one scroll, a status card with the gate's own buttons, rows that open the page on a tab; only the comment box is pinned, and its words are `TicketGlance`'s.
- The board follows the board study (`docs/design/plan/board.html`). Open stages share the room from 176 pt (Compact 168, Detailed 228) to 360 pt (`BoardColumns`). An empty stage folds to a 32 pt rail when Display says Fold, the default, and any rail opens with a click. A stage you fold or open yourself stays so (`Board.collapsed`, `Board.opened`, the planner's client). Each fact is said once (`BoardCardState`). Rows (None, Project, Priority, Engine) are lanes under the same eight stages (`BoardLanes`), and a drop in a lane is the same move. Group by is the List's only (Stage, Project, Priority). Needs a look (`BoardAttention`) counts the shown open tickets, and each chip is a token (`Filter.look`), but On you opens the Inbox. The strip shows only when something needs a look or a filter is on (`BoardStrip.shows`). Every hidden card has a reason in the footer (`BoardLogic.hidden`): all the paused projects are one reason (`Hidden.paused`, the names in its help), and the reasons sit on one line. Display's changes are a draft until Save to view: a saved view's options (`view.options`), else the board's (`boardView`). Key hints read the registry (`KeySurface.keycap`). The bulk bar offers only the verbs that the machine allows for every selected card (`BoardBulk`), with one question for the batch. Insights reads `/metrics` and `/metrics/series` only while it shows.
- Priority leads (the study's Priority page): `PriorityGlyph` opens every card, row and the task; each stage orders by priority, then your order inside a level (`BoardViewOptions.Order.priorityFirst`, the default; Manual stays in Display); the bulk bar's Priority sets it on the selection, and the ticket's page on one ticket; on the machine board, 1–8 jump to the stages; Start's queue takes the most pressing ticket first.
- Filters follow the study's Filters page: several values in a category widen, categories narrow (`BoardLogic.Filter`, sets; `BoardFilterCategory`); every active one is a token under the band, its value opening its category; counts are what is left with the rest applied, computed when the menu shows. A sidebar view is a named filter (`Filter.view`): one token; touching a token leaves the view. "Waiting on you" is no sidebar view any more: a filter or saved view naming it opens the Inbox (`Inbox.opensInbox`), and the name stays reserved. Save as view keeps the tokens, never the search, in `Board.savedViews` (state JSON, no CloudKit change). The menus, switches and chips are ours in the accent, never a stock `Picker`, `Menu` or switch.
- Today follows the Today study (`docs/design/plan/today.html`): one day at a time from the week (today by default); Not planned by stage beside it (Plan first; Compact cards; it folds to a 32 pt rail by Display or when the inspector opens); the day is a No time yet tray over the timeline: a timed card is a block, a card with no time is a card in the tray, never both; a done card stays where it was, checked. Rows read now from the clock when something redraws, never a timer of its own. The day's load is said once, in the day bar: meetings (all-day never; overlaps once; inside your day's hours) and tasks against the workday (`TodayPlan.load`). Gaps of 30 min or more from now say their length. Needs a look shows over Today for the day's tickets. Display's Today page is Luna's own (`TodayViewOptions`, the planner's `client`). A drop on a day of the strip plans the card there, on Not planned takes it off its day; neither moves its stage. A card left open on an earlier day is carried onto today with no time (its old time is stale); one block length for the list, the timeline and a drop (`BoardLogic.blockMinutes`). A drag that can reach the timeline says what it carries (`BoardNavigator.dragging`: a card or a template), so its preview has its title and length. The filter bar narrows all three panes and the band's line; the calendar's events are never filtered, and a day outside the calendar's two weeks is read once when shown (`CalendarService.events(on:)`), never watched. Suggest times is the tray's, and plans today; its right-click estimates. Each time shows on its card and block; Keep one (✓) or all (⏎); what doesn't fit is named; Keep writes no label. Every plan change has one Undo (`BoardStore.planChange`). ← → change the day, t goes to today.
- The rituals follow the Today study: Plan the day (Look back, Choose today, Fit the day, Timebox) and Shut down (What you did, What's left, Tomorrow) are a mode of the window (`BoardNavigator.ritual`, `RitualView`), never a sheet: the band becomes the steps, the center the step, Not planned and the timeline stay live beside it; every change is made to your real tasks as you go, and leaving keeps them and the step for that day (⌘⇧P, anywhere in the window, comes back to planning). Fit the day shows only when the day is over; else its pill says "Fits · 45m free" and Timebox comes next. Each row has one control: its default as a button, the rest in its menu with each day's free time (`MoveControl`). Shut down has no Done: only the verbs the machine allows (`BoardBulk`). Look back and What you did read the machine's day summary (`BoardDayReader`): today's focus per ticket, what was closed and why, the day's agent time and cost. Without the route, they read `focusLog[day]`, `completedAt` and /metrics' last 24 h. A ritual's day is stamped as it opens (`BoardNavigator.open`, `ritualDay`): one finished after midnight marks the evening's day, and its steps read that day. Its ⌘↩ and esc are taken by the ritual itself while it has the keys, never as window-wide shortcuts (the inspector's editor keeps its own ⌘↩). Nothing moves a card but your click. The band shows one ritual button, the one the hour asks for (`Rituals.offered`: planning until noon, a `PlanClock` boundary, shutdown from its hour), and a quiet one reaching both when the hour offers none. On Today the prompt carries the hour's ritual once and the band keeps the quiet button. On the Board tab the band offers the hour's ritual. Done puts a ritual away for the day (`BoardSettings.plannedOn` / `shutDownOn`, the machine's `day` entity). Not today puts only its prompt away (`planSkippedOn` / `shutDownSkippedOn`, the planner's `client`), and the day is not planned. Start the day offers the first block's Focus in the notch through `PlanSay`; once shut down, the plan's lines stay quiet until the next day (agents still ask).
- One board (`Board`): the Luna machine's tickets and planner and nothing else. Its columns are the machine's eight stages (`BoardStage`: Intake, Triage, Plan · Build, Verify, Evidence · Ship, Done, under the headers Planning, Make, Ship), never added, renamed, reordered or removed; "Plan" is the third stage everywhere, there is no "Approved". With no machine set up (`Board.hasMachine` false), the machine down, or the board's own read failed (`BoardMachineState.failure`, never while it is reading), the board, Today and the Inbox are one full page (`HarnessGate`, `HarnessUnavailable`, docs/notch/MACHINE.md): "Connect a Harness" with the way to Settings → Integrations → Harness and, once, "Export my old board" (`LegacyBoardExport`: the SwiftData records of the board this Mac kept before, `BoardTaskRecord` and `BoardStateRecord`, are only read, written out as saved, never changed or deleted); focus, the calendar and sessions work without it. Luna keeps no copy of its own rules: rollover, recurrences, numbers, auto-approval, clocks, budgets and GitHub's and Jira's tickets are the machine's; Luna draws them. What is Luna's alone is stored on the machine as data it never reads: a project's run choices, the board's view and its folded and opened stages (the planner's and a project's `client`), Today's Display and the put-off ritual days (the planner's `client`), focus blocks (`focus_block`) and the manual order of each stage's cards (`board_order`, one row per stage for all projects, the same id on every Mac; `BoardLogic.arranged`). A focus entry carries when it began (`startedAt`); an older machine takes it without.
- A project switched off on the Harness (its `active` false, Settings → Harness → Projects) is `BoardProject.paused`: its tickets leave the board and Today until it is picked in the Filter, where it reads "(paused)", and New task, quick add and the sidebar don't offer it; nothing of it is moved or deleted, and the Harness lists nothing of it in the Inbox.
- The board's flow is the machine's, as the TUI draws it: its `moves` and `actions` (read on each ticket) decide everything. A card is dropped only where a move says allowed: today a draft in Intake to Triage (the machine's start) and to Done (cancel, after `y`, shown on the Done card as Cancelled); every other drop is refused with the machine's reason (`BoardLogic.moveRefusal`, `MachineBacking.place`), and a drag inside a stage is only your order (`board_order`). The route takes `{ to, confirm? }` only. `a` and the card's Start do the same as the Triage drop. A gate's decision (Approve, send back with a note the action's `needsReason` asks for, reject), a session's release, hand-off and finish are the ticket's actions and keys, never a drag (`BoardStore.approve` opens the ticket). New cards (capture, quick add, templates, duplicates, repeats, calendar events) are made on the machine and land in Intake.
- Start is only ever the user's click (`RunController.start`) — one exception, and nothing wider: a session started by a schedule the user set (Settings → Sessions → Schedules, Labs `sessionTools`: Agents Luna runs, armed sends and Schedules), an ordinary session, never a ticket's run. Start asks the machine (the ticket's `start` action, as a drop on Triage); "Start on this Mac" (`RunController.startHere`) is a session of this Mac that takes the machine's ticket (`take_session`), in the ticket's project folder on this Mac (`ProjectFolders`, never synced), direct build only. A run is an ordinary session started with `LUNA_TASK`, `LUNA_TASK_TOKEN`, `LUNA_TICKET`, and the first prompt is the recipe's (`HarnessPrompt.start`): there are no per-stage Start prompts.
- A ticket waiting on you tells its agent the job (`BoardLogic.job`: review, failing checks, review comments, conflicts; never merge).
- A harness reports, it never decides: the four ticket tools and `/v1/tasks` routes (`docs/notch/HARNESS.md`) only comment, set a run's state and phase, tick a subtask, read the ticket, and only for the token's own ticket. Nothing there approves, answers, starts, stops or moves a ticket to Done; done moves a ticket only by its recipe (`doneWhen`) and the project's rules. A recipe is data: unknown placeholders are refused, nothing in it runs. The recipe sheet marks an unknown one in place with its nearest fix and Save waits; a plugin's or a built-in recipe is read only (Edit a copy makes a `user.` one beside it); Needs a plugin is picked from Claude Code's installed plugins (Luna's own mod never), one at most, checked at Start only on Claude Code.
- The Inbox from the Luna machine (`InboxMachine`, `MachineInboxDomain`, `InboxSay`): a connected machine serves it, as nothing of Luna's writes here. What the machine reads is listed by the machine alone and only then: tickets, budgets and Jira stops once it keeps the board, pull requests once it reads GitHub (`InboxMachine.Reads`); its drafts, base images and logins always. What this Mac still reads it still derives itself, never both. Held requests of this Mac's sessions stay local, HookServer's first, under Review. Down, what was read stays, said, nothing can be changed and nothing local comes back. The splits are Approve, Review, Failed, Stale, All; the digits follow the screen. A gate is answered in the window's Inbox by the ticket's one path (`TicketVerbs`), from the notch and Home only by opening its ticket. `A` lists every gate one yes answers (`gate.together`), says what a release merges, and takes y alone; each row's answer is shown. An action that is off carries the machine's reason. Snooze and done are `PATCH`es on the item's `rev`; a 409's item is adopted and said. A notice is said once, from its item as it is now, through `ChatSay`'s rules (`ChatSay.saysOwn`: GitHub's own lines rest for what the machine reads, unless the machine says it makes no notices); the first start at a machine is silent, the last heard is kept per Mac and machine (`Preference.machineNotices`, ids only), and a line is dropped once its item is gone. The log has an item's key, never its words; no item is kept on disk. The digest shows in the notch only once it was marked seen before, and goes only when marked seen. Notices are turned on and muted on the machine from Settings → Harness alone.
- The Inbox follows the Inbox study (`InboxMachineView`; `Inbox`, pure, for what this Mac holds; `docs/notch/AGENTS.md` §3b): its own mode of the window (third in the switch, `tray`, its count on the glyph; I and ⌘3), one stream (the Inbox Redesign Study's Option A) with source chips (`InboxMachine.Source`: All, Tickets, PRs, Setup), the groups Needs you and Waiting, late and pressing first, and the picked row's pane; this Mac's held asks are tickets in it (`Inbox.asks`). It decides nothing and has no path of its own: the machine's actions (`InboxMachineVerbs`) and the notch's cards (`HookServer.answerQuestion` / `decide`). What needs you is one rule (`Inbox.needsYouCount`), read from one cache (`InboxNeeds`) by the band's badge, the header and Home's Up next, which opens the oldest item's tab. There is no local Approve/Failed/Stale derivation, Approve all sheet or Inbox clock: those are the machine's.
- The frame ("Waiting on you") is only for you: a held approval or question, or a harness's `waitingOnYou`/`blocked` (`BoardLogic.runState`); a new turn starting clears it. A pull request that needs work (failing checks, ready to merge) is the card's footer band (`BoardCardState.needs`), never the frame.
- GitHub on the board is the machine's: a pull request is a ticket of the machine's board (`MachineBoard`), and Luna syncs and closes none by itself. The board sends nothing to GitHub. Answers from the ticket go through `HookServer.decide` / `answerQuestion`, the notch's calls.
- Git (the window's third mode, `docs/notch/AGENTS.md` §3c) follows the Git study and luna's rules (`GitInbox`, pure; GitHub's merge state is the authority; its blockers are the machine's words). It draws the machine's snapshot (`MachineGitHubDomain` → `GitHubActivity`): no timer of its own, Refresh asks the machine to poll. `GitStore` works the list out once per change of the snapshot, what was merged or closed from here or the filters, never per read. Everything Git sends goes to the machine, each only from the user's click and direct build only: Merge and Close after a confirmation answered by y alone, a clone by the repository's name, an agent's task (Fix CI, Review it, Answer threads: tasks of the machine, in its sandbox, none a session of Luna's), and the review task's gate: Post review on its card (`GitMachineCard`) asks first, naming the verdict GitHub will record, and only then answers the gate, which posts exactly what it shows (body, line comments and thread replies, the resolves named in the confirmation), approve or request changes included, as the repository's account. Luna starts no agent, worktree or `gh` of its own for a pull request. Review requested reaches the notch through Home's Up next under its usual rules; a card's pull request opens in Git and Git's ticket card opens the board.
- Jira on the board is the machine's (docs/notch/MACHINE.md, "Jira"): Luna has no observer of the board and no sync, intake or watch; the machine moves and comments on issues as its tickets go, and imports new ones by each project's intake. Luna draws a ticket's `JiraLink` (key, link, type, status, priority, due) from the machine's card. A linked issue's due day (23:59:59 UTC, `JiraLink.dueEnd`) is the due clock when the ticket has no due date of its own, and its Jira priority sets the waiting gate (Highest and High halve it, Lowest doubles it). The composer's worktree and pull request sheets name a linked ticket's work after its issue (`JiraBranch.name(for:pattern:)`: the project's `jira.branch` from the machine's project settings, Luna's `{type}/{key}` only when the machine has none, `-{id}` when the name is taken; "KEY: title", the body ending "Jira: url").
- Clocks (SLA) only say (`BoardClocks`): a ticket's clocks (waiting on you, the stage running, created → done, the Jira due date) are the machine's (`BoardMachineFacts.clocks`, its SLA settings per project, gate and cycle in Settings → Integrations → Harness), computed when shown from their `since` and target, never stored or ticked: amber from 80 %, red past it. The Inbox's waiting clock is the ticket's gate (`Inbox.gateLimit`). A budget acts on the machine's tickets only through the machine (Settings → Harness → Budgets, the ticket's hold); on this Mac a project's month budget holds a Start of a session here (`BoardBudget.refusal`), costs being what each CLI reports at a turn's end (`BoardRun.spend`).
- The plan's one timer is `PlanClock`'s: one-shot, at the next boundary (a timebox, a due time, a ritual's hour, noon, the next clock to turn today, a schedule's next firing (`ScheduledRuns`, Labs `sessionTools`, the board shown or not); wall-clock times, so a day the clocks change keeps its timeline), set again after each board write; a clock turning bumps `BoardStore.clockTick`, which the views showing clocks read. The day turning is heard (`NSCalendarDayChanged`). The rung and the rail's now line move when something redraws, never on a clock of their own.
- Focus on the day (island-redesign.html#focus): Suggest times also proposes focus blocks (`FocusBlocks.suggest`, on the most pressing approved ticket) in the gaps left between meetings, timed cards and its own blocks, enough to meet the daily goal (`PomodoroConfig.dailyGoalMinutes`, less the focus done and the blocks kept), dashed until Keep, which puts them in `Board.focusBlocks` (the machine's `focus_block`; a kept block is removed from its menu on the timeline). The window's timeline draws focus done, running and kept in focus red, hatched (`FocusHatch`), so it reads as neither a meeting nor a task; the notch's Today strip gets the same items (`FocusBlocks.items` → `strip`, `NotchMiniTimeline`'s `.focus` and `.suggestion`). A kept block beginning is one of `PlanClock`'s boundaries (`.focusStarts`): `PlanSay.offerFocus` opens the Focus tab with its ticket picked, held like a line while focusing, over an approval or a question or with the island busy, and dropped once the block is over; Start focus is still the user's click, and nothing pairs on its own.
- The buddy's lines about the plan go through `PlanSay`: never during focus (a timebox starting excepted), over an approval or a question, or while the island shows another view; held and said later, only if it still matters then (`PlanSay.matters`: its day, its time, planned or shut down since, its card done). One line is held, the one that matters most. Budget lines are said even after Shut down.
- Suggestions (Suggest times, estimates, acceptance criteria) are shown first and kept only on Keep; Settings → Harness → Tickets & Planner → Suggestions from Apple Intelligence off hides every one of them (`BoardSettings.aiSuggestions`). Estimates, labels and criteria use Apple's on-device model only; never in the test host. Writing criteria may ask Claude Code about the project (`AskProjectTool`: `claude -p` in plan mode, in the project's folder) only when the user ticks it for that generation, direct build only. Jira's Import sheet's context from the comments is the one suggestion that may run on Claude or Codex, and only when chosen (Privacy above); it is hidden with the rest when Suggestions are off.
- The board's old records (`BoardTaskRecord`, `BoardStateRecord`) are retired: kept in the store and your iCloud as they were, never read except by "Export my old board", never written, never deleted. Changing an existing `@Model` class breaks every older schema version's hash: add models, never fields.
- The window and the board move on the island's tokens (`Motion`), every site reading Reduce Motion; `AgentsMotionTests` scans both folders for a curve of its own, a site that moves without reading the setting, a SwiftUI loop or a display-rate timeline. Cards keep their geometry across columns (`matchedGeometryEffect`) so a move flies on `Motion.select`; the segment fill and the inspector's underline slide; modes, sessions and tabs cross-fade. Transitions answer the user: nothing on a card moves by itself but the band.
- A buddy drawn outside the island (`BuddyPreviewView`: the session window's header, Settings → Buddy; the board's band has none, as the study draws it) draws on the engine's clock like the island's canvas (`BuddyFrameSchedule` over a `BuddyFrames(following:)`), and glances every few seconds (`ActionGroup.glance`) instead of wandering its gaze per frame. Never a display-rate `TimelineView` on a surface that stays open.
- A streamed reply reaches `AgentSessionStore.sessions` once a beat (`streamBeat`, 30 Hz), never per piece: every change of `sessions` re-reads the whole window, the board and the sidebar. A bubble still streaming is parsed and not cached (`MarkdownView(streaming:)`), so a reply does not push the thread's finished bubbles out of `MarkdownCache`. A board's debounced save diffs and encodes off the main thread (`BoardStore.changes`), then puts only the changed records in the main context; `flush()` is the synchronous path for quitting and tests. A merge from iCloud that arrives while a save is pending runs once it is written.
- A board holds hundreds of tickets, and its updates come in bunches (`BoardPerformanceTests` pins all of this): a card holds no
  `Board`, only what it reads from one (`BoardCardView.Context`); `MachineTicketsDomain` draws a bunch together; a ticket is made
  again only when one of its `MachineBoardMap.Parts` changed, so anything a ticket's task reads goes in `Parts`.

## More from the old map

- `MachineBoardClient` — Luna's own board data on the machine: settings/planner's client and a planner project's client (pure)
