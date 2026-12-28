import Foundation
import Observation
import LunaMachine
import LunaRuntime

// MARK: - ClaudePluginInstaller
// Installs the luna Claude Code mod from the copy bundled in Luna.app (see
// scripts/notch/bundle-claude-plugin.sh), by driving the `claude` CLI exactly as a
// person would. The decisions are pure and tested; `ClaudePluginManager` runs them.
//
// The app copies the bundle to Application Support first: Claude Code keeps a
// directory marketplace by path, and an app bundle moves on every update.

enum ClaudePluginInstaller {

    /// The plugin's floor, as its manifest's `engines` says it (RFC 0019): its options and its server need this release.
    static let minimumVersion = "2.1.352"
    static let pluginId = "luna@luna"
    static let marketplaceName = "luna"

    /// Where the marketplace lives once copied out of the app.
    static var marketplaceDirectory: URL {
        HookServer.supportDir.appendingPathComponent("ClaudePlugin")
    }

    /// The copy built into the app.
    static var bundledMarketplace: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("ClaudePlugin")
    }

    struct Installed: Equatable, Sendable {
        var version: String
        var isEnabled: Bool
    }

    enum Marketplace: Equatable, Sendable {
        case absent
        /// Points at Luna's own copy: Luna may update and remove it.
        case ours
        /// Added by hand, for instance from GitHub: left alone.
        case elsewhere
    }

    /// Best effort, for a status dot: Claude Code's own record of installed
    /// plugins. Not readable from the sandbox; Settings asks the CLI properly.
    static var isInstalled: Bool {
        let file = HookServer.claudeDirectory.appendingPathComponent("plugins/installed_plugins.json")
        return (try? Data(contentsOf: file)).map(isInstalled(inRecord:)) ?? false
    }

    static func isInstalled(inRecord data: Data) -> Bool {
        let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (record?["plugins"] as? [String: Any])?[pluginId] != nil
    }

    // MARK: Reading answers

    /// `2.1.285 (Claude Code)` → `2.1.285`.
    static func parseVersion(_ output: String) -> String? {
        guard let match = output.firstMatch(of: /(\d+)\.(\d+)\.(\d+)/) else { return nil }
        return "\(match.1).\(match.2).\(match.3)"
    }

    static func version(_ version: String, isAtLeast minimum: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = minimum.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }

    /// The mod's entry in `claude plugin list --json`.
    static func installedLuna(fromPluginList data: Data) -> Installed? {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
              let entry = list.first(where: { $0["id"] as? String == pluginId })
        else { return nil }
        return Installed(version: entry["version"] as? String ?? "?",
                         isEnabled: entry["enabled"] as? Bool ?? true)
    }

    /// Whose `luna` marketplace, from `claude plugin marketplace list --json`.
    static func marketplace(fromList data: Data, ourDirectory: String) -> Marketplace {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
              let entry = list.first(where: { $0["name"] as? String == marketplaceName })
        else { return .absent }
        let path = entry["path"] as? String
        return entry["source"] as? String == "directory" && path.map(standardized) == standardized(ourDirectory)
            ? .ours : .elsewhere
    }

    private static func standardized(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    static func pluginVersion(inMarketplace directory: URL) -> String? {
        let manifest = directory.appendingPathComponent("plugin/luna/.claude-plugin/plugin.json")
        guard let data = try? Data(contentsOf: manifest),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return json["version"] as? String
    }

    // MARK: Deciding what to run

    static func installCommands(marketplace: Marketplace, installed: Installed?, ourDirectory: String) -> [[String]] {
        var commands: [[String]] = []
        switch marketplace {
        case .absent:    commands.append(["plugin", "marketplace", "add", ourDirectory])
        case .ours:      commands.append(["plugin", "marketplace", "update", marketplaceName])
        case .elsewhere: break
        }
        if let installed {
            commands.append(["plugin", "update", pluginId])
            if !installed.isEnabled { commands.append(["plugin", "enable", pluginId]) }
        } else {
            commands.append(["plugin", "install", pluginId])
        }
        return commands
    }

    static func uninstallCommands(marketplace: Marketplace) -> [[String]] {
        var commands = [["plugin", "uninstall", pluginId]]
        if marketplace == .ours { commands.append(["plugin", "marketplace", "remove", marketplaceName]) }
        return commands
    }

    // MARK: The plugin's options
    // The plugin declares the Harness's MCP server with two options: `machine_url`, and `machine_token`, which
    // Claude Code keeps in its credential store. Luna saves both through the CLI's own command, the values on stdin.

    /// The values are read from stdin: a token is on no command line.
    static let configureCommand = ["plugin", "configure", pluginId, "--values-stdin"]
    /// Which options hold a value, and never the values.
    static let readOptionsCommand = ["plugin", "configure", pluginId, "--json"]
    /// What a person runs by hand: it lists the two options and says how to set them (verified on 2.1.352).
    static let configureByHand = "claude plugin configure \(pluginId)"
    /// Inside Claude Code, the same options are asked for one by one: no token is in a pasted line.
    static let configureInClaude = "/plugin configure \(pluginId)"
    /// How the token is named on the Harness, where Settings → Harness → Terminals lists it.
    static let tokenLabel = "Luna mod for Claude Code"
    /// A token with no session lives 90 days. One with less than this left is replaced.
    static let renewWithin: TimeInterval = 14 * 24 * 3600

    /// What Luna keeps of the token that it saved for the plugin: which one, until when, for which Harness. Never the token.
    struct SavedToken: Codable, Equatable, Sendable {
        var id: String
        var expiresAt: Date
        var url: String
    }

    /// The two options as `--values-stdin` reads them: one JSON object of single-line strings.
    static func optionValues(url: String, token: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["machine_url": url, "machine_token": token], options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// The Harness's address as the plugin's server takes it: `<machine_url>/agent/mcp`, so no slash at its end.
    static func optionURL(_ endpoint: MachineEndpoint) -> String {
        var text = endpoint.url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// Whether the token Luna saved for this Harness ends soon enough to replace it. With none saved for it, there
    /// is nothing to renew: the first one is saved from a click.
    static func renews(_ saved: SavedToken?, url: String, now: Date) -> Bool {
        guard let saved, saved.url == url else { return false }
        return saved.expiresAt.timeIntervalSince(now) < renewWithin
    }

    /// Whether the plugin has a token of Luna's for this Harness that still works.
    static func isSaved(_ saved: SavedToken?, url: String, now: Date) -> Bool {
        guard let saved else { return false }
        return saved.url == url && saved.expiresAt > now
    }

    /// Whether both options hold a value, as `claude plugin configure luna@luna --json` lists them; nil when it can't be read.
    static func optionsAreSet(fromConfigure data: Data) -> Bool? {
        guard let listed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let unset = listed["unconfigured"] as? [String] else { return nil }
        return !unset.contains("machine_url") && !unset.contains("machine_token")
    }

    /// `text` without the token: whatever the CLI prints, Luna's log and its errors never hold it.
    static func scrubbed(_ text: String, of token: String) -> String {
        token.isEmpty ? text : text.replacingOccurrences(of: token, with: "••••")
    }

    static func savedToken(in defaults: UserDefaults?) -> SavedToken? {
        defaults?.data(forKey: Preference.pluginSetupToken.rawValue).flatMap { try? JSONDecoder().decode(SavedToken.self, from: $0) }
    }

    static func keep(_ token: SavedToken?, in defaults: UserDefaults?) {
        guard let token, let data = try? JSONEncoder().encode(token) else {
            defaults?.removeObject(forKey: Preference.pluginSetupToken.rawValue)
            return
        }
        defaults?.set(data, forKey: Preference.pluginSetupToken.rawValue)
    }

    /// "28 Mar 2027", as the Terminals rows say a token's end.
    static func day(_ date: Date, timeZone: TimeZone = .current) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = timeZone
        day.dateFormat = "d MMM yyyy"
        return day.string(from: date)
    }
}

/// The Harness as the plugin's options need it: its address as the plugin's server takes it, and the client that
/// asks it for a token. Nil where no Harness is set up.
struct PluginHarness {
    let url: String
    let client: MachineClient

    /// The Harness set up in this app: an address that can be used, and a token for it (as `MachineConnection` says
    /// "set up"). The test host has none.
    @MainActor static func live() -> PluginHarness? {
        let client = MachinePanes.client()
        guard case .success(let endpoint) = client.endpoint, client.tokenFingerprint != nil else { return nil }
        return PluginHarness(url: ClaudePluginInstaller.optionURL(endpoint), client: client)
    }
}

// MARK: - ClaudePluginManager

/// The state behind Settings' Mod pane: is `claude` here, is it new enough,
/// is the mod installed and current — and the install, update and uninstall
/// buttons. Direct build only: a sandboxed app cannot start another program.
@MainActor
@Observable
final class ClaudePluginManager {
    static let shared = ClaudePluginManager()

    enum Status: Equatable {
        case unknown
        /// No `claude` on the login shell's PATH or in the usual places.
        case noCLI
        case ready(cliVersion: String, installed: ClaudePluginInstaller.Installed?)
    }

    private(set) var status: Status = .unknown
    private(set) var isWorking = false
    /// What the last action printed, for the pane's disclosure.
    private(set) var log = ""
    /// The version inside this build of Luna.
    let bundledVersion = ClaudePluginInstaller.bundledMarketplace.flatMap(ClaudePluginInstaller.pluginVersion)

    private var cli: URL?
    private var shellPath: String?

    /// What the plugin's Harness tools stand at, for the pane's row.
    enum SetupTools: Equatable {
        /// No Harness is set up in this app: the row is not shown.
        case noHarness
        /// The plugin has no token of Luna's for this Harness.
        case notSaved
        /// Saved; the token ends then.
        case saved(until: Date)
    }
    /// Read again at each `refresh` and after each save.
    private(set) var setupTools: SetupTools = .noHarness

    @ObservationIgnored private let harness: @MainActor () -> PluginHarness?
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let now: () -> Date
    /// A test's `claude`: the arguments and what goes on stdin.
    @ObservationIgnored private let runner: (@MainActor ([String], Data?) async -> LoginShell.Output?)?
    /// A Harness that gave no setup token since launch, by its address: a read does not ask it again. A click and the day's renewal do.
    @ObservationIgnored private var gaveNone: Set<String> = []
    @ObservationIgnored private var isSavingOptions = false

    /// `defaults` keeps when the plugin's token ends; the test host has none.
    init(harness: @escaping @MainActor () -> PluginHarness? = { PluginHarness.live() },
         defaults: UserDefaults? = HookServer.isTestHost ? nil : .standard, now: @escaping () -> Date = { Date() },
         runner: (@MainActor ([String], Data?) async -> LoginShell.Output?)? = nil) {
        self.harness = harness
        self.defaults = defaults
        self.now = now
        self.runner = runner
    }

    var cliIsRecentEnough: Bool {
        guard case .ready(let version, _) = status else { return false }
        return ClaudePluginInstaller.version(version, isAtLeast: ClaudePluginInstaller.minimumVersion)
    }

    var installed: ClaudePluginInstaller.Installed? {
        if case .ready(_, let installed) = status { return installed }
        return nil
    }

    var updateAvailable: Bool {
        guard let installed, let bundledVersion else { return false }
        return installed.version != bundledVersion
    }

    #if !APPSTORE
    func refresh() async {
        await readStatus()
        // A token Luna saved before and that ends soon is replaced here, with no click: the person said yes to it once.
        await saveOptions(asked: false)
    }

    /// At launch and once a day: a token that ends soon is replaced though the pane is never opened, and a Harness
    /// that was away the last time is asked again. `claude` runs only when there is a token to replace.
    func renewToken() async {
        guard let harness = harness(), ClaudePluginInstaller.renews(ClaudePluginInstaller.savedToken(in: defaults), url: harness.url, now: now()) else { return }
        gaveNone.remove(harness.url)
        await refresh()
    }

    private func readStatus() async {
        if cli == nil, runner == nil { await locateCLI() }
        guard cli != nil || runner != nil, let output = await run(["--version"]),
              let version = ClaudePluginInstaller.parseVersion(output.stdout)
        else {
            status = .noCLI
            return
        }
        let list = await run(["plugin", "list", "--json"])
        let installed = list.flatMap { ClaudePluginInstaller.installedLuna(fromPluginList: Data($0.stdout.utf8)) }
        status = .ready(cliVersion: version, installed: installed)
        readSetupTools()
    }

    func install() async {
        let ran = await perform { manager in
            try manager.copyBundledMarketplace()
            let ours = ClaudePluginInstaller.marketplaceDirectory.path
            let marketplace = await manager.currentMarketplace()
            return ClaudePluginInstaller.installCommands(marketplace: marketplace,
                                                         installed: manager.installed, ourDirectory: ours)
        }
        // The click that installs or updates is also the yes to the plugin's Harness tools.
        if ran { await working { await self.saveOptions(asked: true) } }
    }

    func uninstall() async {
        await perform { manager in
            ClaudePluginInstaller.uninstallCommands(marketplace: await manager.currentMarketplace())
        }
        if installed == nil { await working { await self.revokeToken() } }
    }

    /// From the pane's button: the plugin gets its two options for the Harness set up here.
    func setUpTools() async {
        await working { await self.saveOptions(asked: true) }
    }

    private func working(_ work: () async -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        await work()
    }

    /// Runs the plan's commands, then reads the mod's state again. False when one did not run or failed.
    @discardableResult
    private func perform(_ plan: (ClaudePluginManager) async throws -> [[String]]) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        log = ""
        defer { isWorking = false }
        var ran = true
        do {
            for command in try await plan(self) {
                log += "$ claude " + command.joined(separator: " ") + "\n"
                guard let result = await run(command) else {
                    log += "Could not run claude.\n"
                    ran = false
                    break
                }
                log += result.stdout + result.stderr
                if result.exitCode != 0 { ran = false; break }
            }
        } catch {
            log += error.localizedDescription + "\n"
            ran = false
        }
        await readStatus()
        return ran
    }

    // MARK: The plugin's options

    private func readSetupTools() {
        guard let harness = harness() else { setupTools = .noHarness; return }
        let saved = ClaudePluginInstaller.savedToken(in: defaults)
        setupTools = ClaudePluginInstaller.isSaved(saved, url: harness.url, now: now()) ? .saved(until: saved?.expiresAt ?? now()) : .notSaved
    }

    /// Asks the Harness for a token that opens the setup tools alone, and saves the plugin's two options with it.
    /// `asked`: from a click, which saves a first token; without one, only a token that ends within 14 days is
    /// replaced. A Harness that makes no such token leaves the plugin as it is, and the install stands.
    private func saveOptions(asked: Bool) async {
        guard installed?.isEnabled == true, cliIsRecentEnough, !isSavingOptions, let harness = harness() else { return }
        let saved = ClaudePluginInstaller.savedToken(in: defaults)
        let at = now()
        if asked {
            if ClaudePluginInstaller.isSaved(saved, url: harness.url, now: at), !ClaudePluginInstaller.renews(saved, url: harness.url, now: at) {
                // An update over a token that works keeps it, unless the CLI says the options are gone (a reinstall by hand drops them).
                let listed = await run(ClaudePluginInstaller.readOptionsCommand)
                if listed.flatMap({ ClaudePluginInstaller.optionsAreSet(fromConfigure: Data($0.stdout.utf8)) }) != false { return }
            }
        } else {
            guard ClaudePluginInstaller.renews(saved, url: harness.url, now: at), !gaveNone.contains(harness.url) else { return }
        }
        isSavingOptions = true
        defer { isSavingOptions = false; readSetupTools() }

        let made: AgentToken
        do {
            made = try await harness.client.makeAgentToken(label: ClaudePluginInstaller.tokenLabel, scope: .setup)
        } catch {
            // An older Harness refuses the scope. Its words hold no token: none was made.
            gaveNone.insert(harness.url)
            log += "The Harness gave no token for its setup tools (\(MachineBacking.words(error))). The mod works without them.\n"
            return
        }
        guard made.scope == .setup else {
            // A Harness that ignores the scope made a token that opens every tool: it is never saved.
            gaveNone.insert(harness.url)
            try? await harness.client.revokeAgentToken(made.id)
            log += "This Harness makes no token for its setup tools alone, so none was saved. Update the Harness.\n"
            return
        }
        let command = ClaudePluginInstaller.configureCommand
        log += "$ claude " + command.joined(separator: " ") + "\n"
        let result = await run(command, input: ClaudePluginInstaller.optionValues(url: harness.url, token: made.token))
        if let result { log += ClaudePluginInstaller.scrubbed(result.stdout + result.stderr, of: made.token) }
        guard let result, result.exitCode == 0 else {
            if result == nil { log += "Could not run claude.\n" }
            // Not saved: a token nobody holds must not stay good for 90 days.
            gaveNone.insert(harness.url)
            try? await harness.client.revokeAgentToken(made.id)
            log += "The mod's options were not saved.\n"
            return
        }
        // The one it replaces, on the same Harness, ends here.
        if let saved, saved.url == harness.url, saved.id != made.id { try? await harness.client.revokeAgentToken(saved.id) }
        // One of another Harness can't be ended from here: the person is told where it still works.
        if let saved, saved.url != harness.url, saved.expiresAt > at {
            log += "The mod's old token still works on \(saved.url) until \(ClaudePluginInstaller.day(saved.expiresAt)): revoke “\(ClaudePluginInstaller.tokenLabel)” there.\n"
        }
        ClaudePluginInstaller.keep(.init(id: made.id, expiresAt: made.expiresAt, url: harness.url), in: defaults)
        gaveNone.remove(harness.url)
        log += "The mod has the Harness's setup tools until \(ClaudePluginInstaller.day(made.expiresAt)).\n"
    }

    /// The mod is gone: its token opens nothing from here on.
    private func revokeToken() async {
        guard let saved = ClaudePluginInstaller.savedToken(in: defaults) else { return }
        ClaudePluginInstaller.keep(nil, in: defaults)
        defer { readSetupTools() }
        guard let harness = harness(), harness.url == saved.url else {
            log += "The mod's token was for another Harness, or none is set up now: revoke “\(ClaudePluginInstaller.tokenLabel)” there.\n"
            return
        }
        do {
            try await harness.client.revokeAgentToken(saved.id)
            log += "The mod's token was revoked on the Harness.\n"
        } catch {
            log += "The mod's token was not revoked (\(MachineBacking.words(error))): revoke “\(ClaudePluginInstaller.tokenLabel)” in Settings → Harness → Terminals.\n"
        }
    }

    private func currentMarketplace() async -> ClaudePluginInstaller.Marketplace {
        guard let list = await run(["plugin", "marketplace", "list", "--json"]) else { return .absent }
        return ClaudePluginInstaller.marketplace(fromList: Data(list.stdout.utf8),
                                                 ourDirectory: ClaudePluginInstaller.marketplaceDirectory.path)
    }

    /// Replaces Luna's copy of the marketplace with this build's.
    private func copyBundledMarketplace() throws {
        guard let source = ClaudePluginInstaller.bundledMarketplace,
              FileManager.default.fileExists(atPath: source.path)
        else { throw CocoaError(.fileNoSuchFile) }
        let destination = ClaudePluginInstaller.marketplaceDirectory
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: destination)
    }

    // MARK: Running claude

    /// `claude` is wherever the user's login shell finds it — Homebrew, npm,
    /// the native installer — and a GUI app does not inherit that PATH.
    private func locateCLI() async {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let found = await LoginShell.locate("claude", fallbacks: [
            home + "/.local/bin/claude", home + "/.claude/local/claude",
            "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
        ])
        cli = found.url
        shellPath = found.path
    }

    /// `input` goes on the command's stdin, and nowhere else.
    private func run(_ arguments: [String], input: Data? = nil) async -> LoginShell.Output? {
        if let runner { return await runner(arguments, input) }
        guard let cli else { return nil }
        return await LoginShell.run(cli, arguments, path: shellPath, timeout: 120, input: input)
    }
    #endif
}
