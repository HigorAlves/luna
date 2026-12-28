import Testing
import Foundation
@testable import Luna
import LunaCore
import LunaDesign
import LunaMachine
import LunaRuntime
@testable import BuddyEngine

/// Settings installs the luna mod by driving the `claude` CLI. What it runs
/// and how it reads the answers are pinned here; running them is not.
struct ClaudePluginInstallerTests {

    // MARK: - Version

    @Test func theVersionIsReadFromClaudeVersion() {
        #expect(ClaudePluginInstaller.parseVersion("2.1.285 (Claude Code)\n") == "2.1.285")
        #expect(ClaudePluginInstaller.parseVersion("2.1.290-dev (Claude Code)") == "2.1.290")
        #expect(ClaudePluginInstaller.parseVersion("command not found") == nil)
    }

    /// The plugin's manifest says the same floor in `engines` (RFC 0019).
    @Test func theFloorIsThePluginsOwn() {
        #expect(ClaudePluginInstaller.minimumVersion == "2.1.352")
        #expect(ClaudePluginInstaller.version("2.1.352", isAtLeast: ClaudePluginInstaller.minimumVersion))
        #expect(!ClaudePluginInstaller.version("2.1.351", isAtLeast: ClaudePluginInstaller.minimumVersion))
    }

    @Test func versionsCompareNumerically() {
        #expect(ClaudePluginInstaller.version("2.1.287", isAtLeast: "2.1.287"))
        #expect(ClaudePluginInstaller.version("2.1.300", isAtLeast: "2.1.287"))
        #expect(ClaudePluginInstaller.version("2.2.0", isAtLeast: "2.1.287"))
        #expect(!ClaudePluginInstaller.version("2.1.285", isAtLeast: "2.1.287"))
        #expect(!ClaudePluginInstaller.version("2.1.29", isAtLeast: "2.1.287"), "287 is not 2.87")
    }

    // MARK: - What is installed

    private let pluginList = Data("""
    [
      {"id": "orc@orc", "version": "0.22.0", "enabled": true},
      {"id": "luna@luna", "version": "0.2.0", "enabled": false}
    ]
    """.utf8)

    @Test func theInstalledModIsFoundInThePluginList() {
        let found = ClaudePluginInstaller.installedLuna(fromPluginList: pluginList)
        #expect(found == .init(version: "0.2.0", isEnabled: false))
    }

    @Test func noModMeansNil() {
        #expect(ClaudePluginInstaller.installedLuna(fromPluginList: Data("[]".utf8)) == nil)
        #expect(ClaudePluginInstaller.installedLuna(fromPluginList: Data("not json".utf8)) == nil)
    }

    private let ours = "/Users/a/Library/Application Support/Luna/ClaudePlugin"

    @Test func theMarketplaceIsOursOnlyWhenItPointsAtOurCopy() {
        let local = Data("""
        [{"name": "luna", "source": "directory", "path": "\(ours)"}]
        """.utf8)
        let github = Data("""
        [{"name": "luna", "source": "github", "repo": "HigorAlves/luna"}]
        """.utf8)
        #expect(ClaudePluginInstaller.marketplace(fromList: local, ourDirectory: ours) == .ours)
        #expect(ClaudePluginInstaller.marketplace(fromList: github, ourDirectory: ours) == .elsewhere)
        #expect(ClaudePluginInstaller.marketplace(fromList: Data("[]".utf8), ourDirectory: ours) == .absent)
    }

    // MARK: - The commands

    @Test func aFirstInstallAddsTheMarketplaceThenThePlugin() {
        #expect(ClaudePluginInstaller.installCommands(marketplace: .absent, installed: nil, ourDirectory: ours) == [
            ["plugin", "marketplace", "add", ours],
            ["plugin", "install", "luna@luna"],
        ])
    }

    /// Our copy was refreshed from the app; Claude Code re-reads it, then
    /// updates the plugin it cached.
    @Test func reinstallingOverAnOlderCopyUpdates() {
        #expect(ClaudePluginInstaller.installCommands(marketplace: .ours,
                                                      installed: .init(version: "0.1.0", isEnabled: true),
                                                      ourDirectory: ours) == [
            ["plugin", "marketplace", "update", "luna"],
            ["plugin", "update", "luna@luna"],
        ])
    }

    /// Someone who added the GitHub marketplace by hand keeps it.
    @Test func aMarketplaceAddedElsewhereIsLeftAlone() {
        #expect(ClaudePluginInstaller.installCommands(marketplace: .elsewhere, installed: nil, ourDirectory: ours) == [
            ["plugin", "install", "luna@luna"],
        ])
    }

    @Test func aDisabledModIsEnabledRatherThanReinstalled() {
        let commands = ClaudePluginInstaller.installCommands(marketplace: .ours,
                                                             installed: .init(version: "0.2.0", isEnabled: false),
                                                             ourDirectory: ours)
        #expect(commands.last == ["plugin", "enable", "luna@luna"])
    }

    @Test func uninstallingRemovesOnlyWhatLunaAdded() {
        #expect(ClaudePluginInstaller.uninstallCommands(marketplace: .ours) == [
            ["plugin", "uninstall", "luna@luna"],
            ["plugin", "marketplace", "remove", "luna"],
        ])
        #expect(ClaudePluginInstaller.uninstallCommands(marketplace: .elsewhere) == [
            ["plugin", "uninstall", "luna@luna"],
        ])
    }

    // MARK: - The bundled copy

    @Test func theBundledVersionIsReadFromItsManifest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manifest = dir.appendingPathComponent("plugin/luna/.claude-plugin")
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: true)
        try Data(#"{"name":"luna","version":"0.3.1"}"#.utf8)
            .write(to: manifest.appendingPathComponent("plugin.json"))
        #expect(ClaudePluginInstaller.pluginVersion(inMarketplace: dir) == "0.3.1")
        try? FileManager.default.removeItem(at: dir)
    }
}

/// The plugin's two options (RFC 0019): the Harness's address and a token that opens its setup tools alone, saved
/// through the CLI's own command with the values on stdin.
struct ClaudePluginOptionsTests {
    private let day: TimeInterval = 24 * 3600
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func theValuesGoOnStdinAsOneObjectOfStrings() throws {
        #expect(ClaudePluginInstaller.configureCommand == ["plugin", "configure", "luna@luna", "--values-stdin"])
        #expect(!ClaudePluginInstaller.configureCommand.joined().contains("token"), "no value is an argument")
        let data = ClaudePluginInstaller.optionValues(url: "http://127.0.0.1:4318", token: "luna_agent_secret")
        #expect(String(decoding: data, as: UTF8.self) == #"{"machine_token":"luna_agent_secret","machine_url":"http://127.0.0.1:4318"}"#)
        #expect(try JSONDecoder().decode([String: String].self, from: data) == ["machine_url": "http://127.0.0.1:4318", "machine_token": "luna_agent_secret"])
    }

    /// The plugin's server is `<machine_url>/agent/mcp`: the address has no slash at its end.
    @Test func theAddressIsTheHarnesssOwnWithNoSlashAtItsEnd() throws {
        #expect(ClaudePluginInstaller.optionURL(.default) == "http://127.0.0.1:4318")
        #expect(ClaudePluginInstaller.optionURL(try MachineEndpoint("https://Machine.example.com/luna/")) == "https://machine.example.com/luna")
    }

    @Test func aTokenIsReplacedInItsLastFourteenDays() {
        func saved(_ left: TimeInterval, url: String = "http://127.0.0.1:4318") -> ClaudePluginInstaller.SavedToken { .init(id: "k1", expiresAt: now + left, url: url) }
        let here = "http://127.0.0.1:4318"
        #expect(!ClaudePluginInstaller.renews(saved(90 * day), url: here, now: now) && !ClaudePluginInstaller.renews(saved(14 * day), url: here, now: now))
        #expect(ClaudePluginInstaller.renews(saved(14 * day - 1), url: here, now: now) && ClaudePluginInstaller.renews(saved(-day), url: here, now: now))
        #expect(!ClaudePluginInstaller.renews(nil, url: here, now: now), "a first token is saved from a click, never by itself")
        #expect(!ClaudePluginInstaller.renews(saved(day, url: "https://other.example.com"), url: here, now: now), "another Harness's is not this one's to renew")
        #expect(ClaudePluginInstaller.isSaved(saved(day), url: here, now: now) && !ClaudePluginInstaller.isSaved(saved(-1), url: here, now: now))
        #expect(!ClaudePluginInstaller.isSaved(saved(day, url: "https://other.example.com"), url: here, now: now) && !ClaudePluginInstaller.isSaved(nil, url: here, now: now))
    }

    /// What is kept says which token and until when. The token is not a field of it.
    @Test func whatIsKeptHoldsNoToken() throws {
        let defaults = try #require(UserDefaults(suiteName: "luna-plugin-options-\(UUID().uuidString)"))
        #expect(ClaudePluginInstaller.savedToken(in: defaults) == nil && ClaudePluginInstaller.savedToken(in: nil) == nil)
        let kept = ClaudePluginInstaller.SavedToken(id: "k1", expiresAt: now, url: "http://127.0.0.1:4318")
        ClaudePluginInstaller.keep(kept, in: defaults)
        #expect(ClaudePluginInstaller.savedToken(in: defaults) == kept)
        let written = String(decoding: defaults.data(forKey: Preference.pluginSetupToken.rawValue) ?? Data(), as: UTF8.self)
        #expect(Set(try JSONDecoder().decode([String: WireValue].self, from: Data(written.utf8)).keys) == ["id", "expiresAt", "url"])
        ClaudePluginInstaller.keep(nil, in: defaults)
        #expect(ClaudePluginInstaller.savedToken(in: defaults) == nil)
    }

    @Test func theCLIsListSaysWhetherTheOptionsAreSet() {
        func set(_ unset: String) -> Bool? { ClaudePluginInstaller.optionsAreSet(fromConfigure: Data(#"{"pluginId":"luna@luna","configured":[],"unconfigured":[\#(unset)]}"#.utf8)) }
        #expect(set("") == true && set(#""machine_token""#) == false && set(#""machine_url","machine_token""#) == false && set(#""other""#) == true)
        #expect(ClaudePluginInstaller.optionsAreSet(fromConfigure: Data("luna has no options to set.".utf8)) == nil)
    }

    @Test func whateverTheCLIPrintsTheTokenIsTakenOut() {
        #expect(ClaudePluginInstaller.scrubbed("saved machine_token=luna_agent_secret.\nluna_agent_secret", of: "luna_agent_secret") == "saved machine_token=••••.\n••••")
        #expect(ClaudePluginInstaller.scrubbed("Configuration saved.", of: "") == "Configuration saved.")
    }

    /// The App Store build cannot run a program: the lines to paste hold no token, and the note says where one comes from.
    @Test func theLinesToPasteHoldNoToken() {
        let lines = ModSettingsPane.appStoreCommands(marketplace: "/Applications/Luna.app/Contents/Resources/ClaudePlugin").split(separator: "\n").map(String.init)
        #expect(lines == [#"claude plugin marketplace add "/Applications/Luna.app/Contents/Resources/ClaudePlugin""#, "claude plugin install luna@luna", "claude plugin configure luna@luna"])
        #expect(!lines.joined().contains("--values-stdin") && !lines.joined().contains("machine_token"))
        #expect(ModSettingsPane.appStoreHarnessNote.contains("/plugin configure luna@luna") && ModSettingsPane.appStoreHarnessNote.contains("POST /agent/tokens"))
    }

    @Test func theRowSaysWhatTheTokenOpensAndWhenItEnds() {
        #expect(ModSettingsPane.setupSubtitle(.noHarness) == nil)
        #expect(ModSettingsPane.setupSubtitle(.notSaved)?.contains("setup tools only") == true)
        let until = ISO8601DateFormatter().date(from: "2027-03-28T10:00:00Z")!
        #expect(ClaudePluginInstaller.day(until, timeZone: .gmt) == "28 Mar 2027")
        #expect(ModSettingsPane.setupSubtitle(.saved(until: until))?.contains("opens the setup tools only") == true)
    }
}

#if !APPSTORE
/// The manager at work on a scripted Harness and a scripted `claude`: what it asks for, what it runs, what it keeps.
@MainActor
struct ClaudePluginHarnessTests {
    /// A `claude` that answers by its arguments and keeps each run with what came on stdin.
    private final class CLI: @unchecked Sendable {
        var runs: [(arguments: [String], input: Data?)] = []
        var version = "2.1.352 (Claude Code)"
        var installed = true
        var configure: Int32 = 0
        var unconfigured = "[]"
        func run(_ arguments: [String], _ input: Data?) -> LoginShell.Output? {
            runs.append((arguments, input))
            switch arguments {
            case ["--version"]: return .init(exitCode: 0, stdout: version, stderr: "")
            case ["plugin", "list", "--json"]: return .init(exitCode: 0, stdout: installed ? #"[{"id":"luna@luna","version":"1.0.0","enabled":true}]"# : "[]", stderr: "")
            case ClaudePluginInstaller.configureCommand:
                // A CLI that echoed what it read: the log must still hold no token.
                return .init(exitCode: configure, stdout: configure == 0 ? "Configuration saved. \(String(decoding: input ?? Data(), as: UTF8.self))\n" : "", stderr: configure == 0 ? "" : "Failed to save configuration.\n")
            case ClaudePluginInstaller.readOptionsCommand: return .init(exitCode: 0, stdout: #"{"configured":[],"unconfigured":\#(unconfigured)}"#, stderr: "")
            case ["plugin", "uninstall", "luna@luna"]:
                installed = false
                return .init(exitCode: 0, stdout: "", stderr: "")
            default: return .init(exitCode: 0, stdout: "[]", stderr: "")
            }
        }
        var configured: [Data] { runs.filter { $0.arguments == ClaudePluginInstaller.configureCommand }.compactMap(\.input) }
    }

    private final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_798_452_000) }

    private let machine = FakeMachine()
    private let cli = CLI()
    private let clock = Clock()
    private let url = "http://127.0.0.1:4318"
    private let defaults = UserDefaults(suiteName: "luna-plugin-harness-\(UUID().uuidString)")!

    private func manager(harness: Bool = true) -> ClaudePluginManager {
        let client = MachineClient(transport: machine, tokens: { _ in "machine-token" })
        return ClaudePluginManager(harness: { [url] in harness ? PluginHarness(url: url, client: client) : nil }, defaults: defaults,
                                   now: { [clock] in clock.now }, runner: { [cli] in cli.run($0, $1) })
    }

    private func token(_ id: String, scope: String? = "setup", days: Double = 90, secret: String = "luna_agent_secret") -> String {
        let ends = MachineDate.text(clock.now + days * 24 * 3600)
        return #"{"id":"\#(id)","label":"Claude Code plugin","session":null\#(scope.map { #","scope":"\#($0)""# } ?? ""),"createdAt":"2026-12-28T10:00:00.000Z","expiresAt":"\#(ends)","lastUsedAt":null,"token":"\#(secret)"}"#
    }

    private var kept: ClaudePluginInstaller.SavedToken? { ClaudePluginInstaller.savedToken(in: defaults) }

    /// The click: a token of scope `setup`, the two options on stdin, and only when it ends kept.
    @Test func aClickSavesTheTwoOptionsWithASetupToken() async throws {
        let m = manager()
        await m.refresh()
        #expect(m.setupTools == .notSaved && machine.requests.isEmpty, "the first one is never saved by itself")
        machine.answer("POST /agent/tokens", 201, token("k1"))
        await m.setUpTools()
        #expect(machine.last("POST /agent/tokens")?.json == .object(["label": "Luna mod for Claude Code", "scope": "setup"]))
        let values = try JSONDecoder().decode([String: String].self, from: try #require(cli.configured.first))
        #expect(values == ["machine_url": url, "machine_token": "luna_agent_secret"] && cli.configured.count == 1)
        #expect(!cli.runs.contains { $0.arguments.joined().contains("luna_agent_secret") }, "the token is on no command line")
        #expect(!m.log.contains("luna_agent_secret") && m.log.contains("$ claude plugin configure luna@luna --values-stdin") && m.log.contains("••••"))
        #expect(kept?.id == "k1" && kept?.url == url && kept.map { abs($0.expiresAt.timeIntervalSince(clock.now + 90 * 24 * 3600)) < 1 } == true)
        #expect(!String(decoding: defaults.data(forKey: Preference.pluginSetupToken.rawValue) ?? Data(), as: UTF8.self).contains("luna_agent_secret"))
        if case .saved = m.setupTools {} else { Issue.record("the row says it is set up: \(m.setupTools)") }
        // A second click over a token that works asks the CLI, and keeps it.
        await m.setUpTools()
        #expect(machine.count("POST /agent/tokens") == 1 && cli.configured.count == 1)
    }

    /// An older Harness refuses the unknown key. The mod stays installed, and nothing is saved.
    @Test func aHarnessThatRefusesTheScopeBreaksNothing() async {
        let m = manager()
        await m.refresh()
        machine.answer("POST /agent/tokens", 400, #"{"error":"bad_request","message":"Unrecognized key: scope"}"#)
        await m.setUpTools()
        #expect(cli.configured.isEmpty && kept == nil && m.setupTools == .notSaved && m.installed?.isEnabled == true)
        #expect(m.log.contains("gave no token for its setup tools") && m.log.contains("Unrecognized key"))
    }

    /// One that ignores the scope made a token that opens every tool: it is revoked, never saved.
    @Test func aTokenThatIsNotASetupTokenIsRevokedAndNotSaved() async {
        for (id, scope) in [("k1", nil), ("k2", "full")] as [(String, String?)] {
            let m = manager()
            await m.refresh()
            machine.answer("POST /agent/tokens", 201, token(id, scope: scope))
            machine.answer("DELETE /agent/tokens/\(id)", 204, "")
            await m.setUpTools()
            #expect(machine.count("DELETE /agent/tokens/\(id)") == 1 && cli.configured.isEmpty && kept == nil && !m.log.contains("luna_agent_secret"), "\(scope ?? "none")")
        }
    }

    /// A token that nobody holds must not stay good for 90 days.
    @Test func aConfigureThatFailsRevokesWhatWasMade() async {
        let m = manager()
        await m.refresh()
        cli.configure = 1
        machine.answer("POST /agent/tokens", 201, token("k1"))
        machine.answer("DELETE /agent/tokens/k1", 204, "")
        await m.setUpTools()
        #expect(machine.count("DELETE /agent/tokens/k1") == 1 && kept == nil && m.setupTools == .notSaved)
        #expect(m.log.contains("The mod's options were not saved.") && !m.log.contains("luna_agent_secret"))
    }

    /// Where the mod's state is read, a token with less than 14 days left is replaced, and the old one ends.
    @Test func aTokenNearItsEndIsReplacedWhenTheStateIsRead() async throws {
        ClaudePluginInstaller.keep(.init(id: "k1", expiresAt: clock.now + 30 * 24 * 3600, url: url), in: defaults)
        let m = manager()
        await m.refresh()
        #expect(machine.count("POST /agent/tokens") == 0, "thirty days are enough")
        clock.now += 17 * 24 * 3600
        machine.answer("POST /agent/tokens", 201, token("k2", secret: "luna_agent_next"))
        machine.answer("DELETE /agent/tokens/k1", 204, "")
        await m.refresh()
        #expect(machine.count("POST /agent/tokens") == 1 && machine.count("DELETE /agent/tokens/k1") == 1 && kept?.id == "k2")
        #expect(try JSONDecoder().decode([String: String].self, from: try #require(cli.configured.last))["machine_token"] == "luna_agent_next")
        await m.refresh()
        #expect(machine.count("POST /agent/tokens") == 1, "the new one has its 90 days")
    }

    /// At launch and once a day, with the pane never opened. `claude` runs only when there is a token to replace.
    @Test func aTokenNearItsEndIsReplacedWithThePaneNeverOpened() async {
        let m = manager()
        await m.renewToken()
        ClaudePluginInstaller.keep(.init(id: "k1", expiresAt: clock.now + 30 * 24 * 3600, url: url), in: defaults)
        await m.renewToken()
        #expect(cli.runs.isEmpty && machine.requests.isEmpty, "nothing saved, or nothing due")
        clock.now += 17 * 24 * 3600
        // The Harness is away at launch: the next day asks it again.
        machine.fail("POST /agent/tokens", .cannotConnectToHost)
        await m.renewToken()
        #expect(kept?.id == "k1")
        machine.fail("POST /agent/tokens", nil)
        machine.answer("POST /agent/tokens", 201, token("k2"))
        machine.answer("DELETE /agent/tokens/k1", 204, "")
        await m.renewToken()
        #expect(kept?.id == "k2" && machine.count("DELETE /agent/tokens/k1") == 1 && cli.configured.count == 1)
    }

    /// The app moved to another Harness: the old one can't be asked from here, so the log says where a token still works.
    @Test func aTokenOfAnotherHarnessIsSaidToStillWork() async {
        ClaudePluginInstaller.keep(.init(id: "k1", expiresAt: clock.now + 60 * 24 * 3600, url: "http://10.0.0.7:4318"), in: defaults)
        let m = manager()
        await m.refresh()
        machine.answer("POST /agent/tokens", 201, token("k2"))
        await m.setUpTools()
        #expect(kept?.id == "k2" && machine.count("DELETE /agent/tokens/k1") == 0)
        #expect(m.log.contains("http://10.0.0.7:4318") && m.log.contains("revoke “Luna mod for Claude Code” there"))
        // One that has ended opens nothing: nothing to say.
        ClaudePluginInstaller.keep(.init(id: "k0", expiresAt: clock.now - 60, url: "http://10.0.0.7:4318"), in: defaults)
        let later = manager()
        await later.refresh()
        machine.answer("POST /agent/tokens", 201, token("k3"))
        await later.setUpTools()
        #expect(kept?.id == "k3" && !later.log.contains("10.0.0.7"))
    }

    /// A Harness that gave none is not asked again at each read: only a click asks again.
    @Test func aHarnessThatGaveNoneIsAskedAgainOnlyFromAClick() async {
        ClaudePluginInstaller.keep(.init(id: "k1", expiresAt: clock.now + 24 * 3600, url: url), in: defaults)
        let m = manager()
        machine.answer("POST /agent/tokens", 400, #"{"error":"bad_request","message":"no"}"#)
        await m.refresh()
        await m.refresh()
        #expect(machine.count("POST /agent/tokens") == 1 && kept?.id == "k1", "what was kept stays until one replaces it")
        await m.setUpTools()
        #expect(machine.count("POST /agent/tokens") == 2)
    }

    @Test func noHarnessAnOlderClaudeAndNoModAskForNothing() async {
        let none = manager(harness: false)
        await none.refresh()
        await none.setUpTools()
        #expect(none.setupTools == .noHarness && machine.requests.isEmpty)
        cli.version = "2.1.351 (Claude Code)"
        let old = manager()
        await old.refresh()
        await old.setUpTools()
        #expect(!old.cliIsRecentEnough && machine.requests.isEmpty)
        cli.version = "2.1.352 (Claude Code)"
        cli.installed = false
        let bare = manager()
        await bare.refresh()
        await bare.setUpTools()
        #expect(bare.installed == nil && machine.requests.isEmpty && cli.configured.isEmpty)
    }

    /// The options were lost (the plugin was put back by hand): the CLI says so, and a click saves them again.
    @Test func optionsThatAreGoneAreSavedAgain() async {
        ClaudePluginInstaller.keep(.init(id: "k1", expiresAt: clock.now + 60 * 24 * 3600, url: url), in: defaults)
        cli.unconfigured = #"["machine_url","machine_token"]"#
        let m = manager()
        await m.refresh()
        machine.answer("POST /agent/tokens", 201, token("k2"))
        machine.answer("DELETE /agent/tokens/k1", 204, "")
        await m.setUpTools()
        #expect(cli.configured.count == 1 && kept?.id == "k2" && machine.count("DELETE /agent/tokens/k1") == 1)
    }

    @Test func uninstallRevokesTheToken() async {
        ClaudePluginInstaller.keep(.init(id: "k1", expiresAt: clock.now + 60 * 24 * 3600, url: url), in: defaults)
        let m = manager()
        await m.refresh()
        machine.answer("DELETE /agent/tokens/k1", 204, "")
        await m.uninstall()
        #expect(m.installed == nil && machine.count("DELETE /agent/tokens/k1") == 1 && kept == nil && m.log.contains("revoked on the Harness"))
    }

    /// The Harness is down: what Luna keeps goes, and the log says where to revoke it by hand.
    @Test func anUninstallWithTheHarnessAwaySaysWhereToRevoke() async {
        ClaudePluginInstaller.keep(.init(id: "k1", expiresAt: clock.now + 60 * 24 * 3600, url: url), in: defaults)
        let m = manager()
        await m.refresh()
        machine.fail("DELETE /agent/tokens/k1", .cannotConnectToHost)
        await m.uninstall()
        #expect(kept == nil && m.log.contains("Settings → Harness → Terminals"))
    }
}
#endif

/// Runs the real `claude` CLI. Opt-in, and only against a throwaway
/// configuration: `TEST_RUNNER_LUNA_CLI_INTEGRATION=1
/// TEST_RUNNER_CLAUDE_CONFIG_DIR=/tmp/somewhere xcodebuild test …`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LUNA_CLI_INTEGRATION"] != nil
                              && ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] != nil), .tags(.process))
struct ClaudePluginManagerIntegrationTests {
    @Test func installsAndUninstallsTheBundledMod() async {
        let manager = ClaudePluginManager.shared
        await manager.refresh()
        #expect(manager.bundledVersion != nil, "the app bundle carries the plugin")
        guard case .ready = manager.status else {
            Issue.record("claude not found: \(manager.status)")
            return
        }

        await manager.install()
        #expect(manager.installed?.version == manager.bundledVersion, "\(manager.log)")

        await manager.uninstall()
        #expect(manager.installed == nil, "\(manager.log)")
    }
}
