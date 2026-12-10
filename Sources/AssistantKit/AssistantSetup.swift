import Foundation

/// The one thing Settings shows for the library assistant: where setup
/// stands, so the owner only ever sees the next step. Turning the switch on
/// already serves the library and adds CrateDigger to Claude Desktop; what is
/// left is usually starting Claude Desktop again, because it reads its list
/// of servers only at launch.
public enum AssistantSetup: Equatable {
    /// The switch is off.
    case off
    /// This build has no `CrateDiggerMCP` helper beside the app, so no
    /// client can reach it (a build that skipped packaging).
    case noHelper
    /// The socket wouldn't open; carries the reason when there is one.
    case notListening(String?)
    /// No Claude Desktop on this Mac. Another MCP client can still be set up
    /// with the copied configuration.
    case noClaudeDesktop
    /// Claude Desktop has no entry for this copy of CrateDigger (adding it
    /// failed, or the switch was turned on from Terminal before there was
    /// one).
    case addToClaudeDesktop
    /// The entry is in place but Claude Desktop is closed.
    case openClaudeDesktop
    /// Claude Desktop is running but started before the entry was written,
    /// so it hasn't loaded CrateDigger yet.
    case restartClaudeDesktop
    /// Claude Desktop is running and loaded the entry.
    case ready

    /// - Parameters:
    ///   - claudeLaunchedAt: when the running Claude Desktop started, nil
    ///     when it isn't running.
    ///   - configWrittenAt: when CrateDigger last wrote its entry, nil when
    ///     unknown (not in this run). Unknown counts as loaded: better to say
    ///     ready than to ask for a restart nothing needs.
    public static func step(
        enabled: Bool,
        helperExists: Bool,
        isListening: Bool,
        listenError: String?,
        claudeDesktopInstalled: Bool,
        config: ClaudeDesktopConfig.Status,
        claudeLaunchedAt: Date?,
        configWrittenAt: Date?
    ) -> AssistantSetup {
        guard enabled else { return .off }
        guard helperExists else { return .noHelper }
        guard isListening else { return .notListening(listenError) }
        guard claudeDesktopInstalled else { return .noClaudeDesktop }
        guard config == .installed else { return .addToClaudeDesktop }
        guard let claudeLaunchedAt else { return .openClaudeDesktop }
        if let configWrittenAt, configWrittenAt > claudeLaunchedAt {
            return .restartClaudeDesktop
        }
        return .ready
    }
}
