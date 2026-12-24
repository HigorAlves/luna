# Features/Git

Git, the window's third mode: GitInbox rules, checkouts, store, actions and the views.

## Files

### Live/
- `GitActions.swift` — merge, close, clone, an agent's task: each on the machine; GitMergePolicy, GitAgentJob.header
- `GitAvatars.swift` — GitHub people's photos, asked of the machine once each and kept in memory only (the newest 200); a failure waits 30 s, 3 tries, then 10 min
- `GitDesk.swift` — the keys, questions and writes, by PR
- `GitPullDetails.swift` — a pull request's detail, story and checks; a comment, a reply, a line comment, a resolve and its undo, a re-run
- `GitStore.swift` — the groups, the stories, the feed, the review page, the viewed marks, the seen mark, gated
- `MachinePulls.swift` — a session's PR tab, composer, @ and a ticket's branch

### Logic/
- `GitBox.swift` — the box that says what stands in the way, the Merge button's words, the Harness's chips and what More says
- `GitFacts.swift` — what the Harness says happened, a comment, a check with its run, the failing lines, a line of a diff
- `GitFeed.swift` — What changed, pure: the machine's events and the Harness's work by day, the seen line, the filters; a pull request's Activity tab
- `GitGroups.swift` — the groups in the study's order, the Harness's first; the sort; the digits and h/l
- `GitHealth.swift` — the sync in words, pure: the pill, the accounts, the notices, the popover, the band's line (Jira's models)
- `GitInbox.swift` — the rules, pure: checks, GitHub's merge state, the groups and views, oldest first, counts, the actions with their keys, the machine's blockers, the Inbox's words
- `GitPrompts.swift` — what each asks
- `GitReview.swift` — the review page, pure: the file tree, viewed, next file, the diff's rows with threads in place, the line cursor
- `GitStory.swift` — a row's story, pure: the Harness's note, the second line, what changed since you looked, the tag, the button

### Window/
- `GitAccountViews.swift` — whose a PR is, where the machine's accounts mix
- `GitActionMenu.swift` — + GitActionRow
- `GitFeedView.swift` — What changed, drawn
- `GitInspector.swift` — the side panel in `InspectorColumn`: the header with More, the box, the Harness, Activity · Threads · Files · Checks, the foot
- `GitInspectorParts.swift` — the parts of the side panel
- `GitListView.swift` — the band (the line, the sort, the pill, Filter, the toggle), the notices, the groups or the feed, the keys; GitNothingCard, GitOfflineCard
- `GitMachineCard.swift`
- `GitMode.swift`
- `GitPullDetailViews.swift` — threads, files, the comment box
- `GitPullRow.swift` — two lines, the second says why it waits; + GitCheckGlyph, GitAvatar, GitTag, RightClickCatcher
- `GitReviewDiff.swift` — the review page's diff
- `GitReviewPage.swift` — the review page in the window
- `GitSheets.swift` — No checkout on the Harness
- `GitSidebar.swift` — the search, Needs you and What changed, the groups in one order, the repositories, the accounts

## Rules

- Git mode follows `docs/design/plan/git.html`.
- The machine words what happened (`githubActivityOf`, `prEventOf`) and why a pull request waits (`whyBlocked`).
- The app words only its own facts: the Harness's task, the times, the box's lines.
- Only the Harness's gate posts a verdict. Your own Approve or Request changes opens GitHub.
- The seen mark is the machine's (`POST /github/seen`). The app holds it, the feed, the timeline, the checks and the viewed marks in memory.
- The side panel is `InspectorColumn` with no `.id`. It takes each pick in place and keeps its tab. It resets one pick's state in `.task(id:)`.
- Times count up in a 30 s periodic `TimelineView`.
- No `Type.shared` here beyond `GitStore`'s one.

## Notes carried from the old map

Each block is the old Map entry that described this area; a name in it may now sit in a neighbouring folder of the same feature.

```
    Services/Git/               Git, the window's third mode, luna's Pulls, all the Luna machine's: GitInbox (the rules, pure: checks, GitHub's merge state, the six
                                groups and labels, oldest first, counts, the actions with their keys, the machine's blockers, the rows' and cards' words),
                                GitStore (the view, the pick, the search and Filter, the list cached per change, what was merged or closed from here;
                                GitDesk (the keys, questions and writes, by PR) + GitPrompts (what each asks), GitPullDetails (the
                                the pull requests are the machine's snapshot; `hasMachine`: with none, Git asks for one), GitActions (merge, close, clone, an
                                agent's task: each on the machine; GitMergePolicy, GitAgentJob.header),
                                picked PR's threads, files and patches; a comment, reply, resolve, re-run), MachinePulls (a session's PR tab, composer, @ and a ticket's branch)
```

```
    Views/Git/                  Git as the Git study draws it: GitSidebar, GitListView (the band, sections, keys; GitNothingCard,
                                GitOfflineCard), GitPullRow (+ GitCheckGlyph, GitAvatar, GitTag, RightClickCatcher), GitActionMenu (+ GitActionRow),
                                GitInspector (400 pt), GitSheets (Merge, Close, No checkout on the machine),
                                GitAccountViews (whose a PR is, where the machine's accounts mix), GitPullDetailViews (threads, files, patch, the comment box)
```
