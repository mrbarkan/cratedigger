import AppKit
import AssistantKit
import CrateDiggerCore
import Foundation

/// The library assistant's life in the app: the socket the MCP helper talks
/// to, the tools behind it, and the undo history. One instance, because the
/// Settings window and the Edit menu need it as much as the main window does,
/// and neither of those holds the view model.
///
/// Nothing here runs unless the switch in Settings ▸ Advanced is on
/// (`PreferencesStore.assistantEnabled`): no socket and no Edit-menu item.
/// The switch takes effect at once, both ways. The design is
/// `docs/superpowers/specs/2026-10-17-llm-library-assistant-design.md`.
@MainActor
final class AssistantController: ObservableObject {
    static let shared = AssistantController()

    /// Follows the Settings switch; change it through `setEnabled(_:)`.
    @Published private(set) var isEnabled = PreferencesStore.shared.assistantEnabled

    @Published private(set) var isListening = false
    @Published private(set) var listenError: String?
    /// The newest change that can be undone, for the Edit menu.
    @Published private(set) var lastChangeSummary: String?
    @Published private(set) var changeCount = 0

    private(set) var assistant: LibraryAssistant?
    private var server: AssistantSocketServer?
    /// The library, kept from launch even while the switch is off, so turning
    /// it on in Settings can start serving without a relaunch.
    private weak var host: LibraryAssistantHost?

    private init() {}

    /// Starts serving the helper with `host` as the library. Remembers the
    /// host either way; does nothing more when the feature is off or already
    /// running.
    func start(host: LibraryAssistantHost) {
        self.host = host
        guard isEnabled, server == nil else { return }
        let assistant = LibraryAssistant(host: host, journal: AssistantJournal(fileURL: Self.journalURL))
        self.assistant = assistant
        let server = AssistantSocketServer { call in
            await AssistantController.shared.handle(call)
        }
        do {
            try server.start()
            self.server = server
            isListening = true
            listenError = nil
            AppLog.library.notice("Library assistant listening at \(server.path, privacy: .public)")
        } catch {
            isListening = false
            listenError = error.localizedDescription
            AppLog.library.error("Library assistant couldn't start: \(error.localizedDescription, privacy: .public)")
        }
        journalDidChange()
    }

    /// A debug run on a scratch library (`CRATEDIGGER_CRATES_DIR`) keeps its
    /// undo history with that library, so testing never touches the real one.
    private static var journalURL: URL {
        #if DEBUG
        if let dir = LibraryViewModel.debugCratesDirectory {
            return dir.appendingPathComponent("assistant-journal.json")
        }
        #endif
        return AssistantJournal.defaultURL
    }

    func stop() {
        server?.stop()
        server = nil
        isListening = false
    }

    /// The Settings switch. On starts serving the library at once; off closes
    /// the socket, so Claude reads CrateDigger as closed. The undo history
    /// stays on disk and comes back when it is turned on again.
    ///
    /// Turning it on also adds CrateDigger to Claude Desktop when it is on
    /// this Mac, so all that is left is starting Claude Desktop again
    /// (`AssistantSetup`). Returns why adding it failed, if it did.
    @discardableResult
    func setEnabled(_ enabled: Bool) -> String? {
        guard enabled != isEnabled else { return nil }
        PreferencesStore.shared.assistantEnabled = enabled
        isEnabled = enabled
        AppLog.library.notice("Library assistant turned \(enabled ? "on" : "off", privacy: .public) in Settings")
        if enabled {
            if let host { start(host: host) }
            guard claudeDesktopURL != nil, helperExists, claudeDesktopStatus() != .installed else { return nil }
            do {
                try installInClaudeDesktop()
                return nil
            } catch {
                return error.localizedDescription
            }
        } else {
            stop()
            // An open tag review closes unapplied, as Discard would: applied
            // with the assistant gone, its writes could never be undone.
            (host as? LibraryViewModel)?.assistantTagProposal = nil
            assistant = nil
            listenError = nil
            journalDidChange()
            return nil
        }
    }

    private func handle(_ call: AssistantCall) async -> MCPToolResult {
        guard let assistant else { return .failure("CrateDigger's assistant isn't running.") }
        AppLog.library.info("Assistant tool call: \(call.tool, privacy: .public)")
        return await assistant.call(call)
    }

    func journalDidChange() {
        lastChangeSummary = assistant?.journal.last?.summary
        changeCount = assistant?.journal.entries.count ?? 0
    }

    func undoLast() -> MCPToolResult {
        guard let assistant else { return .failure("CrateDigger's assistant isn't running.") }
        return assistant.undoLast()
    }

    func clearHistory() {
        try? assistant?.journal.removeAll()
        journalDidChange()
    }

    // MARK: - Claude Desktop

    /// The helper Claude Desktop launches: next to the app's own executable,
    /// which is `Contents/MacOS` in the bundle and the build folder in a
    /// `swift build` run.
    var helperURL: URL {
        let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        return executable.deletingLastPathComponent().appendingPathComponent("CrateDiggerMCP")
    }

    var helperExists: Bool { FileManager.default.isExecutableFile(atPath: helperURL.path) }

    func claudeDesktopStatus() -> ClaudeDesktopConfig.Status {
        ClaudeDesktopConfig.status(of: try? Data(contentsOf: ClaudeDesktopConfig.defaultURL),
                                   helperPath: helperURL.path)
    }

    func installInClaudeDesktop() throws {
        try ClaudeDesktopConfig.install(helperPath: helperURL.path)
        entryWrittenAt = Date()
    }

    /// When this run last wrote CrateDigger's entry. Not the settings file's
    /// date: Claude Desktop rewrites that file itself while running, which
    /// would ask for restarts nothing needs.
    private var entryWrittenAt: Date?

    /// Claude Desktop's own identifier, as its `Info.plist` gives it.
    private static let claudeDesktopBundleID = "com.anthropic.claudefordesktop"

    var claudeDesktopURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.claudeDesktopBundleID)
    }

    private var runningClaudeDesktop: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeDesktopBundleID)
            .first { !$0.isTerminated }
    }

    /// Where setup stands right now, for Settings to show the next step.
    func setup() -> AssistantSetup {
        AssistantSetup.step(
            enabled: isEnabled,
            helperExists: helperExists,
            isListening: isListening,
            listenError: listenError,
            claudeDesktopInstalled: claudeDesktopURL != nil,
            config: claudeDesktopStatus(),
            claudeLaunchedAt: runningClaudeDesktop.map { $0.launchDate ?? .distantPast },
            configWrittenAt: entryWrittenAt)
    }

    /// Quits Claude Desktop if it is running, waits up to ten seconds for it
    /// to go, then opens it, so it loads CrateDigger. Returns why it couldn't,
    /// written for the owner.
    func relaunchClaudeDesktop() async -> String? {
        guard let url = claudeDesktopURL else { return "Claude Desktop isn't installed." }
        if let running = runningClaudeDesktop {
            guard running.terminate() else {
                return "Claude Desktop didn't quit. Quit it yourself and open it again."
            }
            for _ in 0..<50 where !running.isTerminated {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard running.isTerminated else {
                return "Claude Desktop is still quitting. Open it again once it has closed."
            }
        }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return nil
        } catch {
            AppLog.library.error("Couldn't open Claude Desktop: \(error.localizedDescription, privacy: .public)")
            return "Claude Desktop couldn't be opened. Open it from Applications."
        }
    }

    /// The entry to paste into another MCP client's settings by hand.
    var configSnippet: String {
        let data = try? ClaudeDesktopConfig.merged(existing: nil, helperPath: helperURL.path)
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
