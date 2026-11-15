import Foundation

// MARK: - Notch interaction policy (Foundation-only, testable)
//
// Single decision point: does a hook request (approval or AskUserQuestion) get a card
// in the notch, or is it answered "ask" so the agent re-asks in its own terminal?

enum NotchInteractionPolicy {
    /// UserDefaults key of the Settings → Agents toggle. Off by default (upstream behaviour).
    static let terminalRepliesKey = "notchRepliesForTerminalSessions"

    /// Codex, Cursor and VS Code requests always get a card. Any other session
    /// (plain terminal such as Ghostty, iTerm, Terminal…) gets one only when the user opted in.
    static func allowsCard(isCodex: Bool,
                           isCursorEditor: Bool,
                           isVSCodeEditor: Bool,
                           terminalRepliesEnabled: Bool) -> Bool {
        if isCodex || isCursorEditor || isVSCodeEditor { return true }
        return terminalRepliesEnabled
    }

    static func terminalRepliesEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: terminalRepliesKey)
    }
}
