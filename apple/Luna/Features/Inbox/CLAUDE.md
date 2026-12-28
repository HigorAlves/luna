# Features/Inbox

The Inbox: the queue, NeedsYou, the visit, the deck, the notch's Inbox views, and the window's Inbox.

## Files

### Island/
- `InboxDigestStrip.swift` — the machine's digest over the card and Home's Up next: Open ↗, ✕ marks it seen
- `InboxIslandView.swift` — .inbox: the stories bar and one card at a time
- `NotchInboxCard.swift` — the card any kind is drawn as, queued or docked in a session; ApprovalCommand, NotchInboxLink
- `NotchInboxRow.swift` — one line, one action: the Chat's rows

### Live/
- `InboxFacts.swift` — Inbox's facts and Up next read from what Luna knows now (runs, held requests, the queue, the pulls)
- `InboxMachineOpening.swift` — InboxMachine's live reads and Open: an item where it is acted on
- `InboxDeck.swift` — the notch's Inbox at work, and the window's answers: snooze, wake, deny with a note
- `InboxNeeds.swift` — what needs you, cached once per change: the badge's, the header's, Up next's
- `InboxSay.swift` — its notices, the buddy's line, each once
- `InboxStore.swift` — the window's Inbox: the view, the search, the Filter, the pick, the folds, the tab, the marks and their Undo, the feed, and one count with the notch
- `InboxActs.swift` — what each verb does, through the path Luna already has

### Logic/
- `Inbox.swift` — pure: what this Mac holds for you on the machine's board, the counts, the old view; its live facts from RunController and HookServer's queuemachine'spull requests
- `InboxBadge.swift` — pure: the priority's badge
- `InboxItems.swift` — the window's items, pure: the kinds, the groups, the views and digits, the Filter, the sections, the order, the counts
- `InboxStory.swift` — what a row and the decision box say, pure: the line, the timer, the button's style, the box, the tabs, the band's line
- `InboxVerbs.swift` — each kind's verbs, pure: the first verb, what each does, why one is off, the foot, Snooze's times, Approve together's list
- `InboxFeed.swift` — What changed, pure: the machine's notices in words by day, the seen line, the filters
- `InboxMachine.swift` — what the Luna machine lists, in both builds: who reads what, the marked lists, the feed, where each item opens, the digest's line, marks, approve all
- `InboxQueue.swift` — the notch's Inbox, pure: every source's entries in one queue, their words, buttons and keys
- `InboxQueueMachine.swift`
- `InboxVisit.swift` — one visit: the stories bar, the card up, what you did, Inbox zero's words
- `NeedsYou.swift` — what needs you, summed: the Inbox's queue counted, for the rung, the header, the Inbox dot

### Window/
- `InboxMode.swift` — the mode's frame: band, sidebar, list and side panel
- `InboxSidebar.swift` — the views, each with its count and digit
- `InboxListView.swift` — the groups, folded as Git's
- `InboxRow.swift` — one two-line row
- `InboxFeedView.swift` — What changed
- `InboxInspector.swift` — the side panel, in the board's `InspectorColumn`
- `InboxDecisionBox.swift` — the decision on top of the panel, with its verbs
- `InboxTabViews.swift` — the panel's tabs
- `InboxPriorityBadge.swift` — the priority's badge, drawn

## Rules

- The window's Inbox follows `docs/design/plan/inbox.html`.
- It lists the notch's queue (`InboxDeck.entries`) and the machine's marked lists.
- The badge counts the queue (`NeedsYou(entries:)`). The window, the badge and the notch agree.
- While the Harness is down, only this Mac's requests show and count, in the window and in the notch.
- The machine words its notices (`noticeWords`) and names its items (`ref`). The app words its rows and boxes from the facts it holds.
- Every verb goes through a path Luna already has (`InboxActs`). A ticket's asks go first through `TicketVerbs`.
- A command's second answer is "Always allow" (`HookServer`'s `.always`). It applies the agent's own permission suggestions, which can outlast the session. For Codex it allows once.
- A proposal is Read or Ignored here. Its tickets are made only on its own card.
- A terminal's change set (`InboxDeck.proposal`) shows its own `ChangeCard` in the side panel, in place of the decision box. Apply is that card's button. Ignore asks first, by y alone, then dismisses the set. With Session tools off, it is not listed.
- An MCP login from the Inbox is off (`hint_off`), because the MCP callback accepts only logins its own routes started. The verb opens Harness mode.
- Filter is F. f opens the session. Wake now is `x n`. The Done view lists every item still marked done.
- The side panel is `InspectorColumn` with no `.id`. It takes each pick in place, keeps its tab, and resets one pick's state in `.task(id:)`.
- Times count up in a 30 s periodic `TimelineView`.
- `BoardNavigator.showInbox(view:)` opens the Inbox. `showDigest()` opens What changed.
- The keys are `InboxListKeys` (`Features/Keys/Logic`), with `InboxTarget` at its end.
- No `Type.shared` here.

## Notes carried from the old map

Each block is the old Map entry that described this area; a name in it may now sit in a neighbouring folder of the same feature.

```
    Models/InboxQueueMachine    the machine's items as the notch's queue takes them, pure: their kind, label, meta, buttons, the machine's reason
```

```
    Views/Island/Inbox/         the Inbox tab: InboxIslandView (.inbox: the stories bar and one card at a time) + InboxZeroView (.inboxZero),
                                NotchInboxCard (the card any kind is drawn as, queued or docked in a session; ApprovalCommand,
                                NotchInboxLink), NotchInboxRow (one line, one action: the Chat's rows)
                                InboxDigestStrip (the machine's digest over the card and Home's Up next: Open ↗, ✕ marks it seen)
```
