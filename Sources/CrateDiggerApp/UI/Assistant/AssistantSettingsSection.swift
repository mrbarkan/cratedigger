import AppKit
import AssistantKit
import SwiftUI

/// Settings ▸ Advanced: the library assistant's switch and, while it is on,
/// the one next step (`AssistantSetup`). Turning it on serves the library and
/// adds CrateDigger to Claude Desktop, so setup is the switch and, at most,
/// one Restart Claude Desktop. Shipped in 2.4 without an announcement, so it
/// lives with the sharp tools rather than Integrations.
struct AssistantSettingsSection: View {
    @ObservedObject private var controller = AssistantController.shared
    @State private var setup: AssistantSetup = .off
    @State private var message: String?
    @State private var isRelaunching = false
    @State private var copied = false

    private let workspace = NSWorkspace.shared.notificationCenter

    var body: some View {
        Section("Library Assistant (Labs)") {
            Toggle("Let Claude use your library", isOn: Binding(
                get: { controller.isEnabled },
                set: { enabled in
                    message = controller.setEnabled(enabled)
                    refresh()
                }))

            if controller.isEnabled {
                LabeledContent("Claude Desktop") { nextStep }
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                LabeledContent("Undo history") {
                    HStack {
                        Text(controller.changeCount == 0
                             ? "Nothing to undo"
                             : "\(controller.changeCount) change\(controller.changeCount == 1 ? "" : "s") can be undone")
                            .foregroundStyle(.secondary)
                        Button("Clear History") { controller.clearHistory() }
                            .disabled(controller.changeCount == 0)
                    }
                }
            }

            Text(controller.isEnabled
                 ? "Claude Desktop can read your library and organise it while CrateDigger is open. It sees tags, crates, playlists and play counts, never file paths. Crates, playlists and streams it changes can be undone with Edit ▸ Undo AI Change; tag edits wait for you in a review sheet before anything is written."
                 : "Off, so Claude can't reach your library. Turn it on to let Claude Desktop read your library and organise it while CrateDigger is open.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { refresh() }
        // Claude Desktop opening or quitting changes the next step.
        .onReceive(workspace.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
        .onReceive(controller.$isListening) { _ in refresh() }
    }

    @ViewBuilder
    private var nextStep: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(setup == .ready ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
            Text(stepText)
                .foregroundStyle(setup == .ready ? .primary : .secondary)
            switch setup {
            case .addToClaudeDesktop:
                Button("Add to Claude Desktop") { add() }
            case .openClaudeDesktop:
                Button("Open Claude Desktop") { relaunch() }
                    .disabled(isRelaunching)
            case .restartClaudeDesktop:
                Button("Restart Claude Desktop") { relaunch() }
                    .disabled(isRelaunching)
            case .noClaudeDesktop:
                Button(copied ? "Copied" : "Copy Configuration") { copyConfiguration() }
                    .help("For another MCP client that launches local servers.")
            case .off, .noHelper, .notListening, .ready:
                EmptyView()
            }
        }
    }

    private var stepText: String {
        switch setup {
        case .off: return ""
        case .noHelper: return "This build has no CrateDiggerMCP helper, so Claude can't reach it"
        case .notListening(let reason): return reason ?? "CrateDigger couldn't start listening"
        case .noClaudeDesktop: return "Claude Desktop isn't installed"
        case .addToClaudeDesktop: return "Not added yet"
        case .openClaudeDesktop: return "Added. Open Claude Desktop to start"
        case .restartClaudeDesktop: return "Added. Restart Claude Desktop to load it"
        case .ready: return "Ready. Ask Claude about your library"
        }
    }

    private func refresh() {
        setup = controller.setup()
    }

    private func add() {
        do {
            try controller.installInClaudeDesktop()
            message = nil
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    private func relaunch() {
        isRelaunching = true
        message = nil
        Task {
            message = await controller.relaunchClaudeDesktop()
            isRelaunching = false
            refresh()
        }
    }

    private func copyConfiguration() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(controller.configSnippet, forType: .string)
        copied = true
    }
}
