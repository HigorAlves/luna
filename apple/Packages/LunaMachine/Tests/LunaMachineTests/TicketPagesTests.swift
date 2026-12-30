import Foundation
import Testing
@testable import LunaMachine

/// The detail a page test builds on.
enum TicketSectionTests {
    static func detail(_ ticket: [String: WireValue] = [:], _ parts: [String: WireValue] = [:]) -> TicketDetail {
        try! WireValue.object(["task": TicketFixture.wire(ticket), "stageRuns": [], "approvals": [], "events": [], "artifacts": []].merging(parts) { $1 }).decoded()
    }
}

struct TicketWordsTests {
    private func question(_ state: String, _ requested: WireValue = [:], _ more: [String: WireValue] = [:]) -> String? {
        TicketWords.question(TicketFixture.ticket(["state": .string(state), "waitingOnYou": true, "gate": ["id": "g", "state": .string(state), "requested": requested]].merging(more) { $1 }))
    }

    @Test func aGateSaysWhatItAsks() {
        #expect(question("awaiting_approval") == "Approve the plan?")
        #expect(question("awaiting_approval", ["risk": ["level": "high"]]) == "Approve the plan? · 1 of 2 approvers")
        #expect(question("awaiting_approval", ["approvalRule": ["needed": 2], "approvers": ["ana"]]) == "Approve the plan? · 2 of 2 approvers")
        #expect(question("awaiting_approval", ["outcome": "split", "split": ["children": [[:], [:]], "via": "tickets"]]) == "Approve the split (2 tickets)?")
        #expect(question("awaiting_approval", ["outcome": "archive"]) == "Archive this ticket?")
        #expect(question("awaiting_answers", ["questions": [["question": "Which?"]]]) == "Answer 1 question")
        #expect(question("awaiting_setup", ["kind": "dedup"]) == "Is this a duplicate?")
        #expect(question("awaiting_design", ["design": ["parity": ["counts": ["blocker": 1, "nit": 2]]]]) == "Sign off the design? · 3 open")
        #expect(question("awaiting_ship", [:], ["route": "review"]) == "Post the verdict?")
        #expect(question("awaiting_ship", ["gate": "ship_approval", "risk": "high"]) == "Approve the release? · high risk")
        #expect(question("implementing") == nil)
        #expect(question("awaiting_ship", [:], ["waitingOnYou": false]) == nil, "it doesn't wait on you")
    }

    @Test func anUnknownReasonIsStillWords() {
        #expect(TicketWords.escalation("plan_wrong") == "the plan is wrong")
        #expect(TicketWords.escalation("new_reason_here") == "new reason here" && TicketWords.state("new_state") == "new state")
    }
}

struct TicketPagesTests {
    private func gate(_ kind: String, _ requested: WireValue, decision: WireValue = nil, more: [String: WireValue] = [:]) -> WireValue {
        .object(["id": "g", "kind": .string(kind), "requested": requested, "decision": decision].merging(more) { $1 })
    }
    private func detail(_ ticket: [String: WireValue], _ parts: [String: WireValue]) -> TicketDetail { TicketSectionTests.detail(ticket, parts) }

    private let plan: WireValue = [
        "brief": "Keep the row.", "criteria": ["The row comes back", "It is quick"],
        "plan": ["acceptance_criteria": [["id": "C1", "text": "The row comes back"], ["id": "C2", "text": "It is quick"]],
                 "steps": [["description": "Store the id", "est_loc": 40, "files": ["a.swift", "b.swift"]]], "out_of_scope": ["iOS"], "rollback": "Revert"],
        "coverageReport": ["gaps": ["C2"], "untestable": []], "risk": ["level": "medium", "scores": ["blast_radius": 2, "reversibility": 1.5]],
        "verdicts": ["coverage": "flag", "plan": "proceed", "risk": "skipped"], "flagged": ["coverage", "triage.size", "over the size limit"], "planIssues": ["step 1 names no test"],
        "assumptions": ["One window"], "map": ["files": ["a.swift", ["path": "t.swift", "role": "test"]], "stale": true, "behind": 12],
        "cases": [["id": "S1", "title": "Row is there", "criterion_ref": "C1", "type": "happy", "layer": "unit", "approach": "run it"]],
    ]

    /// Each plan gate is a version, oldest first; a version that isn't there reads as the newest.
    @Test func anEarlierPlanIsItsOwnVersion() throws {
        let first: WireValue = ["brief": "First plan."], second: WireValue = ["brief": "Second plan."]
        let t: [String: WireValue] = ["state": "awaiting_approval", "gate": ["id": "g2", "state": "awaiting_approval", "requested": second]]
        let d = detail(t, ["approvals": [gate("awaiting_approval", first, decision: "approved", more: ["id": "g1"]), gate("awaiting_approval", second, more: ["id": "g2"])]])
        #expect(PlanPage.versions(d).count == 2 && PlanPage.versions(nil).isEmpty)
        #expect(try #require(PlanPage(TicketFixture.ticket(t), d, version: 1)).brief == "First plan.")
        #expect(try #require(PlanPage(TicketFixture.ticket(t), d, version: 1)).isOpen == false, "the first was decided")
        #expect(try #require(PlanPage(TicketFixture.ticket(t), d, version: 2)).brief == "Second plan.")
        #expect(try #require(PlanPage(TicketFixture.ticket(t), d)).brief == "Second plan.")
        #expect(try #require(PlanPage(TicketFixture.ticket(t), d, version: 9)).brief == "Second plan.")
    }

    @Test func thePlansPageTiesCriteriaToScenariosAndNamesTheGaps() throws {
        let t: [String: WireValue] = ["state": "awaiting_approval", "gate": ["id": "g", "state": "awaiting_approval", "requested": plan]]
        let page = try #require(PlanPage(TicketFixture.ticket(t), detail(t, ["approvals": [gate("awaiting_approval", plan)]])))
        #expect(page.brief == "Keep the row." && page.criteria.map(\.id) == ["C1", "C2"] && page.criteria[0].scenarios.map(\.title) == ["Row is there"])
        #expect(page.gaps.map(\.text) == ["It is quick"] && page.isOpen)
        #expect(page.steps.first?.lines == 40 && page.steps.first?.files == ["a.swift", "b.swift"] && page.outOfScope == ["iOS"] && page.rollback == "Revert")
        #expect(page.risk == "medium · blast 2 · reversibility 1.5" && page.riskLevel == "medium" && page.files.map(\.role) == ["change", "test"])
        #expect(page.flags == ["Plan: step 1 names no test", "No scenario for C2: It is quick", "The code map is 12 commits behind", "Triage wasn't sure of the size", "over the size limit"])
    }

    @Test func aGapExcusedOrAPlanAnsweredIsNoGap() throws {
        var excused = plan
        if case .object(var o) = excused { o["coverageReport"] = ["gaps": ["C2"], "untestable": ["C2"]]; excused = .object(o) }
        let t: [String: WireValue] = ["state": "awaiting_approval"]
        #expect(try #require(PlanPage(TicketFixture.ticket(t), detail(t, ["approvals": [gate("awaiting_approval", excused)]]))).gaps.isEmpty)
        let done = try #require(PlanPage(TicketFixture.ticket(["state": "implementing"]), detail(["state": "implementing"], ["approvals": [gate("awaiting_approval", plan, decision: "approved")]])))
        #expect(done.gaps.isEmpty && !done.isOpen && done.history == ["approved"])
    }

    @Test func aTicketWithNoPlanHasNoPage() {
        #expect(PlanPage(TicketFixture.ticket(), detail([:], [:])) == nil)
    }

    @Test func aQuestionSaysWhatCanBePicked() {
        let page = QuestionPage(TicketFixture.ticket(["state": "awaiting_setup", "gate": ["id": "g", "state": "awaiting_setup", "requested": [
            "kind": "dedup", "candidates": [["id": "0f8c1d1e-1", "slot": 1, "title": "Same bug", "score": 0.82]], "missing": ["repository", "x"], "notes": ["n"],
            "changes": [["pack": "triage", "engine": ["from": "a", "to": "b"], "why": "cheaper"]], "rules": ["Never do it"], "sandboxBase": "node:24"]]]))
        #expect(page.title == "Is this a duplicate?" && page.candidates.first?.why == "82 % alike" && page.missing == ["which repository it is for", "more context"])
        #expect(page.changes.first?.what == "engine a → b" && page.rules == ["Never do it"] && page.baseImage == "node:24")
    }

    /// RFC 0019: nothing builds before a person approves a Dockerfile. So a proposal with a new one reaches the gate with no
    /// proof: the yes there is to that file alone, and the ticket comes back to the gate with the proof.
    @Test func aBlockedSetupGateAsksForItsDockerfileAlone() {
        let gate: [String: WireValue] = ["id": "g", "state": "awaiting_setup", "requested": [
            "summary": "s", "config": "version: 1\n", "notes": [],
            "devcontainer": ["dir": ".devcontainer/luna", "json": "{\n  \"build\": { \"dockerfile\": \"Dockerfile\" }\n}", "dockerfile": "FROM node:24\nRUN corepack enable\n",
                             "dockerignore": "node_modules\n", "key": "dockerfile=sha256:0123456789abcdef0123"],
            "branch": "luna/setup-0f8c1d1e", "commit": "1a2b3c4d5e6f7a8b", "blocked": ["path": ".devcontainer/luna/Dockerfile", "key": "dockerfile=sha256:0123456789abcdef0123"], "proof": [],
            "note": "the Dockerfile .devcontainer/luna/Dockerfile has no approval yet, so nothing was built and no check ran."]]
        let ticket = TicketFixture.ticket(["state": "awaiting_setup", "gate": .object(gate)])
        let page = QuestionPage(ticket)
        #expect(page.title == "Approve the Dockerfile and prove the setup?" && TicketWords.question(ticket) == page.title)
        #expect(page.blocked?.path == ".devcontainer/luna/Dockerfile" && page.blocked?.key == "dockerfile=sha256:0123456789abcdef0123")
        #expect(page.blocked?.label == ".devcontainer/luna/Dockerfile sha256:0123456789ab")
        #expect(page.branch == "luna/setup-0f8c1d1e" && page.commit == "1a2b3c4d5e6f7a8b" && page.commitLine == "the branch luna/setup-0f8c1d1e at 1a2b3c4")
        #expect(page.proofLine == "No check ran yet. The proof runs after you approve this Dockerfile.", "an empty proof here is no proof yet")
        #expect(page.approval == "Approval of this gate approves the Dockerfile .devcontainer/luna/Dockerfile sha256:0123456789ab and proves the setup. "
                + "It saves no settings and opens no pull request yet: the ticket comes back to this gate with the proof.")
        #expect(page.note?.hasPrefix("the Dockerfile .devcontainer/luna/Dockerfile has no approval yet") == true && page.pullRequest == nil)
        let proposed = page.devcontainer
        #expect(proposed?.dir == ".devcontainer/luna" && proposed?.files.map(\.name) == ["devcontainer.json", "Dockerfile", "Ignore file"])
        #expect(proposed?.files[1].text == "FROM node:24\nRUN corepack enable\n" && proposed?.hash == "sha256:0123456789ab")
    }

    /// The same gate, proven: its yes saves the settings and opens the pull request, and approves no image.
    @Test func aProvenSetupGateSavesAndOpensAndApprovesNoImage() {
        func page(_ extra: [String: WireValue]) -> QuestionPage {
            var requested: [String: WireValue] = ["summary": "s", "config": "version: 1\n", "notes": ["n"], "branch": "luna/setup-0f8c1d1e", "commit": "1a2b3c4d5e6f7a8b",
                                                  "note": "The proposal is on the branch luna/setup-0f8c1d1e of your repository (commit 1a2b3c4). Nothing is pushed before you approve"]
            for (k, v) in extra { requested[k] = v }
            return QuestionPage(TicketFixture.ticket(["state": "awaiting_setup", "gate": ["id": "g", "state": "awaiting_setup", "requested": .object(requested)]]))
        }
        let built: WireValue = ["dir": ".devcontainer", "json": "{}", "dockerfile": "FROM node:24\n", "key": "dockerfile=sha256:0123456789abcdef0123"]
        let proven = page(["devcontainer": built, "proof": [["name": "unit", "cmd": "pnpm test", "ok": true, "tail": ""], ["name": "lint", "cmd": "pnpm lint", "ok": false, "tail": "boom"]]])
        #expect(proven.title == "Approve the setup?" && proven.blocked == nil && proven.proofLine == "1 of 2 checks passed. Failed: lint")
        #expect(proven.approval == "Approval of this setup saves the settings and opens a pull request with these files. It approves no image.")
        #expect(proven.devcontainer?.hash == "sha256:0123456789ab", "the file that the Harness built for the proof")
        let green = page(["devcontainer": built, "proof": [["name": "unit", "cmd": "pnpm test", "ok": true, "tail": ""]]])
        #expect(green.proofLine == "1 of 1 check passed" && green != proven)
        // The Harness built no Dockerfile (its policy keeps it out): no key, and the same yes.
        let unbuilt = page(["devcontainer": ["dir": ".devcontainer", "json": "{}", "dockerfile": "FROM node:24\n"], "proof": []])
        #expect(unbuilt.devcontainer?.key == nil && unbuilt.proofLine == nil && unbuilt.approval == proven.approval)
        // After the final approval the gate keeps the link.
        let opened = page(["devcontainer": built, "proof": [], "pr": ["url": "https://github.com/acme/app/pull/12", "number": 12]])
        #expect(opened.pullRequest?.url.absoluteString == "https://github.com/acme/app/pull/12" && opened.pullRequest?.label == "Pull request #12")
    }

    @Test func aSetupGateWithoutADevcontainerOrALinkShowsNeither() {
        let plain = QuestionPage(TicketFixture.ticket(["state": "awaiting_setup", "gate": ["id": "g", "state": "awaiting_setup", "requested": ["config": "version: 1\n"]]]))
        #expect(plain.devcontainer == nil && plain.pullRequest == nil && plain.blocked == nil && plain.approval == nil && plain.proofLine == nil && plain.commitLine == nil)
        // An image by name builds no Dockerfile: whatever key came names no text that a person read.
        let image = QuestionPage(TicketFixture.ticket(["state": "awaiting_setup", "gate": ["id": "g", "state": "awaiting_setup", "requested": [
            "devcontainer": ["dir": ".devcontainer", "json": "{ \"image\": \"node:24\" }", "key": "dockerfile=sha256:ff"], "pr": ["url": "javascript:alert(1)"], "blocked": ["path": "x"]]]]))
        #expect(image.devcontainer?.files.map(\.name) == ["devcontainer.json"] && image.devcontainer?.key == nil && image.devcontainer?.hash == nil)
        #expect(image.blocked == nil && image.title == "Approve the setup?", "a blocked with no key names nothing to approve")
        #expect(image.approval == "Approval of this setup saves the settings and opens a pull request with these files. It approves no image." && image.pullRequest == nil, "only a web link is a link")
        #expect(image != plain)
    }

    @Test func aStoppedTicketSaysWhyAndTheLastOfItsOutput() {
        let tail = (1...25).map { "line \($0)" }.joined(separator: "\n")
        let page = StoppedPage(TicketFixture.ticket(["state": "escalated", "reason": "Two tests fail.", "resumeTo": "verifying", "gate": ["id": "g", "state": "escalated", "requested": [
            "escalationDecision": ["reason": "flaky_tests", "confidence": 0.816, "source": "decision"], "outputTail": .string(tail), "summary": "It failed.", "auto": ["held": true]]]]))
        #expect(page.head == "Stopped · the tests are flaky" && page.sentence == "Two tests fail." && page.how == "82 % sure · judged by the escalation check")
        #expect(page.output.count == 20 && page.earlier == 5 && page.output.last == "line 25" && page.reason == "flaky_tests")
        #expect(page.resumesAt == "verifying" && page.auto && page.held)
        #expect(StoppedPage(TicketFixture.ticket(["state": "paused_rate_limit", "reason": "Until 14:00"])).head == "Paused for the usage window · Until 14:00")
    }

    @Test func nowSaysTheStageItsBudgetAndWhoHoldsIt() {
        let d = detail(["state": "implementing", "running": true], ["stageRuns": [["id": "r", "stage": "implementing", "status": "running", "engine": "claude:opus", "costUsd": 1.25, "startedAt": "s"]],
                       "buildProgress": ["scenarios": [["id": "S1", "state": "green"]], "budget": ["iterations": 3, "tokens": 1_500_000, "minutes": 12, "limits": ["max_iterations": 9, "max_tokens": 4_000_000, "max_minutes": 60]]]])
        let page = NowPage(d.task, d)
        #expect(page.title == "building" && page.engine == "claude:opus" && page.spentUsd == 1.25 && page.meters.map(\.text) == ["3 of 9", "1.5M of 4M", "12 of 60 min"])
        let held = NowPage(TicketFixture.ticket(["state": "in_session", "execution": "session", "session": ["sessionId": "s", "agent": "codex", "status": "waiting", "costUsd": 0.4]]))
        #expect(held.session?.status == .waiting && held.spentUsd == 0.4)
    }

    @Test func theResultPutsBlockersFirstAndLeavesOutWhatEnded() {
        let findings: WireValue = [["id": "f1", "title": "Nit", "severity": "nit", "path": "", "line": 0], ["id": "f2", "title": "Leak", "severity": "blocker", "path": "a.swift", "line": 3],
                                   ["id": "f3", "title": "Old", "severity": "should_fix", "path": "b", "line": 1, "resolution": ["status": "dismissed", "by": "ana"]]]
        let t: [String: WireValue] = ["state": "awaiting_ship", "waitingOnYou": true, "gate": ["id": "g", "state": "awaiting_ship", "requested": [
            "gate": "ship_approval", "question": "Safe now?", "risk": "high", "checklist": [["id": "ci", "ok": false, "detail": "red"]]]]]
        let page = ResultPage(TicketFixture.ticket(t), detail(t, ["reports": ["build": nil, "verify": ["findings": findings]], "ship": ["pr": ["number": 4, "url": "u"], "ready": true, "checklist": []],
                              "approvals": [gate("awaiting_ship", ["pack": ["diffSummary": ["what": "Keeps it", "why": "Asked"]]])]]))
        #expect(page.releaseQuestion == "Safe now?" && page.isHighRisk && page.checklist.first?.ok == false && page.what == "Keeps it" && page.why == "Asked")
        #expect(page.findings.map(\.title) == ["Leak", "Nit"] && page.findings[0].place == "a.swift:3" && page.findings[1].place == nil)
        #expect(page.settled.first?.how == "dismissed by ana" && page.pr?.number == 4 && page.isReady)
    }

    @Test func theScansFindingsAreTheOpenGatesElseTheReports() throws {
        let scan: WireValue = ["tool": "gitleaks", "rule": "github-pat", "severity": "critical", "keys": ["k"]]
        let onGate: WireValue = [["id": "s1", "title": "a secret", "severity": "security", "path": "a.js", "line": 3, "body": "b", "scan": scan],
                                 ["id": "s2", "title": "old", "severity": "security", "path": "b.js", "line": 1, "scan": scan, "resolution": ["status": "waived", "by": "person"]],
                                 ["id": "r1", "title": "a review's", "severity": "bug", "path": "c.js", "line": 1]]
        let stopped = try #require(ScanPage(TicketFixture.ticket(["state": "escalated", "gate": ["id": "g", "state": "escalated", "requested": ["findings": onGate]]])))
        #expect(stopped.open.map(\.id) == ["s1"] && stopped.open[0].place == "a.js:3" && stopped.open[0].tool == "gitleaks" && stopped.open[0].level == "critical")
        #expect(stopped.accepted.map(\.id) == ["s2"])
        let d = detail(["state": "awaiting_ship"], ["reports": ["build": nil, "verify": ["findings": onGate]]])
        #expect(ScanPage(d.task, d)?.open.map(\.id) == ["s1"])
        let result = ResultPage(d.task, d)
        #expect(result.findings.map(\.id) == ["r1"] && result.settled.isEmpty, "the scan's have a list of their own")
        #expect(ScanPage(TicketFixture.ticket([:])) == nil)
    }

    @Test func theDesignPagePutsEachFindingOnItsFrame() throws {
        let design: WireValue = ["parity": ["frames": [["frame": "F", "node": "1:2", "viewport": "desktop", "name": "Home", "status": "compared", "diffRatio": 0.031],
                                                       ["frame": "G", "node": "3:4", "name": "Empty", "status": "skipped", "reason": "no capture"]]],
                                 "findings": [["id": "d1", "title": "Wrong gap", "severity": "nit", "design": ["frame": "F", "node": "1:2", "expected": "8", "actual": "12"]],
                                              ["id": "d2", "title": "Contrast", "severity": "blocker", "design": ["element": "a"], "resolution": ["status": "waived", "by": "ana"]]]]
        let page = try #require(DesignPage(detail(["state": "awaiting_design"], ["approvals": [gate("awaiting_design", ["design": design])]])))
        #expect(page.frames.map(\.verdict) == ["compared · 3.1 % differs", "not compared: no capture"] && page.frames[0].findings.map(\.id) == ["d1"])
        #expect(page.other.map(\.settled) == ["waived by ana"] && page.isOpen)
        #expect(DesignPage(detail([:], [:])) == nil)
    }

    @Test func theEnginesAreTheTicketsStagesOnly() throws {
        let packs: [TicketPack] = try ([["id": "triage", "kind": "agent", "engines": ["default": "claude:haiku", "allowed": ["claude:haiku", "codex:sol"]], "states": ["triage"]],
                                       ["id": "foreman", "engines": ["default": "x", "allowed": ["x"]], "states": []],
                                       ["id": "implement", "engines": ["default": "claude:opus", "allowed": ["claude:opus"]], "states": ["implementing"]]] as WireValue).decoded()
        let engines: [TicketEngine] = try ([["id": "claude:haiku", "auth": "subscription", "available": true], ["id": "codex:sol", "available": false, "reason": "no login"]] as WireValue).decoded()
        let d = detail(["stages": ["triage": "codex:sol"]], ["stageRuns": [["id": "r", "stage": "triage"]]])
        let page = EnginesPage(d.task, d, packs: packs, engines: engines)
        #expect(page.rows.map(\.pack) == ["triage", "implement"])
        #expect(page.rows[0].engine == "codex:sol" && page.rows[0].isPicked && page.rows[0].isFixed && page.rows[0].choices.map(\.off) == [nil, "no login"])
        #expect(!page.rows[1].isPicked && !page.rows[1].isFixed && page.rows[1].choices.first?.off == "not on this Harness")
    }

    /// What a ticket points to, each once, the machine's tickets by their name here and nothing that isn't a web page.
    @Test func theReferencesAreItsLinksAndTheTicketsItIsTiedTo() {
        let t = TicketFixture.ticket(["jira": ["key": "PLAT-12", "site": "acme.atlassian.net"], "source": ["kind": "github", "url": "https://github.com/acme/app/issues/9"],
                                      "links": ["Design": "https://figma.com/f/1", "Local": "file:///etc/passwd", "Run": "javascript:alert(1)", "Issue again": "https://github.com/acme/app/issues/9"],
                                      "related": ["a1", "gone-0000-1"], "mergedInto": "b2", "merged": [["id": "c3"]], "splitFrom": "d4", "splitInto": ["e5"], "dependsOn": ["a1"]])
        let d = detail([:], ["ship": ["pr": ["number": 7, "url": "https://github.com/acme/app/pull/7"], "ready": false, "checklist": []]])
        let refs = TicketReference.all(t, d) { $0 == "gone-0000-1" ? nil : "LUNA-\($0)" }
        #expect(refs.map(\.label) == ["Issue", "Jira", "Pull request", "Design", "Merged into", "Split from", "Waits for", "Related", "Related", "Merged here", "Split into"])
        #expect(refs.map(\.title) == ["github.com/acme/app/issues/9", "PLAT-12", "#7", "figma.com/f/1", "LUNA-b2", "LUNA-d4", "LUNA-a1", "LUNA-a1", "gone-000", "LUNA-c3", "LUNA-e5"])
        #expect(refs[1].url?.absoluteString == "https://acme.atlassian.net/browse/PLAT-12" && refs[4].ticket == "b2" && refs[8].ticket == nil, "one this Mac doesn't hold isn't opened")
        #expect(TicketReference.all(TicketFixture.ticket(), nil) { $0 }.isEmpty)
    }
}
