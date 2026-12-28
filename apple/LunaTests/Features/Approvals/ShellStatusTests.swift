import Testing
import Foundation
@testable import Luna
import LunaCore
import LunaDesign
import LunaRuntime
@testable import BuddyEngine

/// The two read-only routes a `luna` shell command reads (MODS.md §5.5): JSON by default, lines with `?format=text`.
struct ShellStatusTests {
    private let status = ShellStatus.Status(app: "0.9.0", bundledMod: "1.0.0", sessions: 3, waiting: 1, focus: true)

    private func row(_ id: String = "ea3a-b289", cost: Double? = 1.42) -> ShellStatus.Row {
        ShellStatus.Row(id: id, name: "Fix the hook", state: "working", folder: "/Users/a/dev/app", model: "Opus 4.5", contextPercent: 42, costUSD: cost)
    }

    @Test func theStatusIsOneObjectWithItsKeysInOrder() {
        #expect(ShellStatus.json(status) == #"{"app":"0.9.0","bundledMod":"1.0.0","focus":true,"sessions":3,"waiting":1}"#)
        #expect(ShellStatus.json(.init(app: "0.9.0", bundledMod: nil, sessions: 0, waiting: 0, focus: false))
                == #"{"app":"0.9.0","bundledMod":null,"focus":false,"sessions":0,"waiting":0}"#)
    }

    @Test func theStatusAsLinesIsOneFactALine() {
        #expect(ShellStatus.text(status) == "Luna: 0.9.0\nBundled mod: 1.0.0\nSessions: 3\nWaiting for you: 1\nFocus: on\n")
        #expect(ShellStatus.text(.init(app: "0.9.0", bundledMod: nil, sessions: 0, waiting: 0, focus: false))
                == "Luna: 0.9.0\nBundled mod: -\nSessions: 0\nWaiting for you: 0\nFocus: off\n")
    }

    @Test func theSessionsAreOneRowEach() {
        #expect(ShellStatus.json([row()])
                == #"{"sessions":[{"contextPercent":42,"costUsd":1.42,"folder":"/Users/a/dev/app","id":"ea3a-b289","model":"Opus 4.5","name":"Fix the hook","state":"working"}]}"#)
        #expect(ShellStatus.json([ShellStatus.Row(id: "s2", name: "app", state: "idle")])
                == #"{"sessions":[{"contextPercent":null,"costUsd":null,"folder":null,"id":"s2","model":null,"name":"app","state":"idle"}]}"#)
        #expect(ShellStatus.json([]) == #"{"sessions":[]}"#)
    }

    /// A cost is to the cent, written as it is read.
    @Test func aCostIsWrittenToTheCent() {
        #expect(ShellStatus.json([row(cost: 0.1 + 0.2)]).contains(#""costUsd":0.3,"#))
        #expect(ShellStatus.json([row(cost: 12)]).contains(#""costUsd":12,"#))
    }

    @Test func theSessionsAsLinesAreTabbedAndWhole() {
        #expect(ShellStatus.text([row(), ShellStatus.Row(id: "s2", name: "app", state: "idle")])
                == "ea3a-b289\tFix the hook\tworking\t/Users/a/dev/app\tOpus 4.5\t42%\t$1.42\ns2\tapp\tidle\t-\t-\t-\t-\n")
        #expect(ShellStatus.text([]) == "", "no session, no line")
        // A name with a tab or a line break would break the line's shape.
        #expect(ShellStatus.text([ShellStatus.Row(id: "s3", name: "two\tparts\nhere", state: "idle")]).hasPrefix("s3\ttwo parts here\tidle\t"))
    }

    /// The row is the Sessions tab's: the agent's own id where it has one, the state in `BotState`'s word.
    @Test func aRowIsReadFromTheNotchsSession() {
        var s = NotchSession(id: "claude_ea3a", origin: .terminal, kind: .claudeCode, title: "Fix the hook", project: "app", state: .approval, step: "")
        s.agentSessionId = "ea3a"
        s.cwd = "/w/app"
        s.model = "Opus 4.5"
        s.context = ContextUsage(tokens: 84_000, window: 200_000, percent: 42)
        s.costUSD = 1.416
        #expect(ShellStatus.Row(s) == ShellStatus.Row(id: "ea3a", name: "Fix the hook", state: "approval", folder: "/w/app", model: "Opus 4.5", contextPercent: 42, costUSD: 1.416))
        let own = NotchSession(id: "luna_1", origin: .luna(UUID()), kind: .codex, title: "New", project: "app", state: .idle, step: "")
        #expect(ShellStatus.Row(own).id == "luna_1", "one with no agent's id yet keeps Luna's")
    }
}

struct ShellRouteTests {
    @Test func theTwoReadOnlyRoutesTakeTheirFormat() {
        #expect(ModBridge.route(method: "GET", path: "/v1/status") == .status(text: false))
        #expect(ModBridge.route(method: "GET", path: "/v1/status?format=text") == .status(text: true))
        #expect(ModBridge.route(method: "GET", path: "/v1/status?format=json") == .status(text: false))
        #expect(ModBridge.route(method: "GET", path: "/v1/sessions") == .sessions(text: false))
        #expect(ModBridge.route(method: "GET", path: "/v1/sessions?pretty=1&format=text") == .sessions(text: true))
    }

    /// They read. Nothing can be posted to them, and the poll's own path is not theirs.
    @Test func theyAreReadOnlyAndBesideThePoll() {
        #expect(ModBridge.route(method: "POST", path: "/v1/status") == .notFound)
        #expect(ModBridge.route(method: "POST", path: "/v1/sessions") == .notFound)
        #expect(ModBridge.route(method: "DELETE", path: "/v1/sessions") == .notFound)
        #expect(ModBridge.route(method: "GET", path: "/v1/sessions/ea3a/commands") == .commands(sessionId: "ea3a"))
        #expect(ModBridge.route(method: "GET", path: "/v1/sessions/ea3a") == .notFound)
        #expect(ModBridge.route(method: "GET", path: "/v1/statuses") == .notFound)
        #expect(ModBridge.route(method: "GET", path: "/v1/sessions/ea3a/commands?format=text") == .notFound, "no other route takes a query")
    }

    @Test func aTextAnswerSaysItIsText() {
        let json = String(decoding: HTTPRequest.response(status: 200, body: "{}"), as: UTF8.self)
        let text = String(decoding: HTTPRequest.response(status: 200, body: "Luna: 1\n", contentType: "text/plain; charset=utf-8"), as: UTF8.self)
        #expect(json.contains("Content-Type: application/json\r\n"))
        #expect(text.contains("Content-Type: text/plain; charset=utf-8\r\n") && text.contains("Content-Length: 8\r\n") && text.hasSuffix("\r\n\r\nLuna: 1\n"))
    }
}

/// What a session's start and its mod's hello are answered with (MODS.md §5.7).
struct ModHelloTests {
    private func json(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
    }

    @Test func theAnswerNamesTheBuddyAndTheBundledMod() {
        #expect(json(ModBridge.hello(buddy: "Luna", bundledMod: "1.0.0")) == #"{"luna":{"buddy":"Luna","bundledMod":"1.0.0"}}"#)
        #expect(json(ModBridge.hello(buddy: "Ember", bundledMod: nil)) == #"{"luna":{"buddy":"Ember"}}"#, "a build with no mod in it says none")
    }

    @Test func theToolsStayBesideIt() {
        let answer = ModBridge.hello(buddy: "Luna", bundledMod: "1.0.0", tools: ["tools": ["capability": "c0ffee", "list": [["name": "luna_search"]]]])
        #expect(json(answer) == #"{"luna":{"buddy":"Luna","bundledMod":"1.0.0"},"tools":{"capability":"c0ffee","list":[{"name":"luna_search"}]}}"#)
    }

    @Test func anEventWithNoSessionIsTheShells() {
        #expect(ModBridge.namesNoSession(["hook_event_name": "LunaNotify", "message": "hi"]))
        #expect(ModBridge.namesNoSession(["session_id": ""]))
        #expect(!ModBridge.namesNoSession(["session_id": "ea3a"]))
    }
}

/// The socket's router, on events a `luna` shell command sends and on a mod's hello. It reads the island's own state:
/// one suite at a time.
@MainActor
@Suite(.serialized, .tags(.serial))
struct ShellEventsTests {
    private final class Said: @unchecked Sendable { var lines: [String] = [] }

    private let said = Said()
    private let commands = ModCommandQueue()
    private let engine = PomodoroEngine(history: nil)

    private func router() -> EventRouter {
        var c = HookServer.Collaborators()
        c.say = { [said] in said.lines.append($0) }
        c.pomodoro = { [engine] in engine }
        let sessions = SessionTasks(commands: commands)
        let queue = ApprovalQueue(sessions: sessions, respond: { _, _, _ in }, log: { _ in }, collaborators: c)
        let facts = ModFactsFeed(commands: commands, tasks: { IslandState.shared.tasks }, sessions: { [] }, git: { SessionGitContext.shared }, focusing: { false })
        return EventRouter(queue: queue, sessions: sessions, commands: commands, facts: facts, log: { _ in }, collaborators: c)
    }

    private var phantom: AgentTask? { IslandState.shared.tasks.first { $0.id == HookServer.taskId(forSession: "unknown") } }

    /// It used to make a session named "Session" that nobody ran, and show the message only on that row.
    @Test func aNotifyWithNoSessionIsSaidAndMakesNoRow() {
        let before = IslandState.shared.tasks.map(\.id)
        router().processEvent(name: "LunaNotify", payload: ["hook_event_name": "LunaNotify", "message": "  The deploy is done.\nAll green.  ", "cwd": "/w/app"])
        #expect(said.lines == ["The deploy is done. All green."])
        #expect(phantom == nil && IslandState.shared.tasks.map(\.id) == before)
        router().processEvent(name: "LunaNotify", payload: ["message": "   "])
        #expect(said.lines.count == 1, "nothing to say, nothing said")
    }

    @Test func focusAndStopWithNoSessionStillReachTheTimer() {
        let before = IslandState.shared.tasks.map(\.id)
        let r = router()
        r.processEvent(name: "LunaAction", payload: ["action": "focus"])
        #expect(engine.isRunning && engine.phase == .focus)
        r.processEvent(name: "LunaAction", payload: ["action": "stop"])
        #expect(!engine.isRunning)
        r.processEvent(name: "LunaAction", payload: ["action": "dance"])
        #expect(phantom == nil && IslandState.shared.tasks.map(\.id) == before && said.lines.isEmpty)
    }

    /// With a session it is as it always was: the session's own row carries the notice.
    @Test func aNotifyFromASessionStaysOnItsRow() {
        let id = "shell-events-\(UUID().uuidString)"
        let r = router()
        r.processEvent(name: "LunaNotify", payload: ["session_id": id, "cwd": "/w/app", "message": "Done."])
        let task = IslandState.shared.tasks.first { $0.id == HookServer.taskId(forSession: id) }
        #expect(task?.notice == "Done." && said.lines.isEmpty)
        r.processEvent(name: "SessionEnd", payload: ["session_id": id])
    }

    /// The hello's answer, and the facts that follow it on the poll.
    @Test func aHelloIsAnsweredWithTheBuddyAndFollowedByTheFacts() {
        let id = "shell-hello-\(UUID().uuidString)"
        let r = router()
        r.processEvent(name: "LunaHello", payload: ["session_id": id, "cwd": "/w/app", "mod_version": "1.0.0"])
        let answer = r.greeting(["session_id": id, "hook_event_name": "LunaHello"], tools: ["tools": ["capability": "c"]])
        let luna = answer["luna"] as? [String: Any]
        #expect(luna?["buddy"] as? String == IslandState.shared.buddySettings.buddy.displayName && answer["tools"] != nil)
        #expect(luna?["bundledMod"] as? String == ClaudePluginManager.shared.bundledVersion)
        let taken = commands.take(for: id, timeout: 0)
        #expect(taken.map(\.kind) == [.facts] && taken.first?.facts == [])
        // Codex's bridge reads no answer and polls nothing.
        let codex = r.greeting(["session_id": id, "agent": CodexHooks.agent], tools: [:])
        #expect(codex.isEmpty && commands.take(for: id, timeout: 0).isEmpty)
        r.processEvent(name: "SessionEnd", payload: ["session_id": id])
    }

    @Test func theStatusCountsWhatTheNotchShows() {
        let status = router().shellStatus()
        #expect(status.app == AppVersion.current.version && status.bundledMod == ClaudePluginManager.shared.bundledVersion)
        #expect(status.waiting == 0 && !status.focus, "this router holds no request, and its timer rests")
    }
}
