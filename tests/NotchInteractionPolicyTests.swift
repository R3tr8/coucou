import Foundation

@main
enum NotchInteractionPolicyTests {
    static func main() {
        func allows(codex: Bool = false, cursor: Bool = false, vscode: Bool = false, terminal: Bool) -> Bool {
            NotchInteractionPolicy.allowsCard(isCodex: codex, isCursorEditor: cursor,
                                              isVSCodeEditor: vscode, terminalRepliesEnabled: terminal)
        }

        // Codex / Cursor / VS Code: card regardless of the setting (upstream behaviour)
        for setting in [false, true] {
            precondition(allows(codex: true, terminal: setting))
            precondition(allows(cursor: true, terminal: setting))
            precondition(allows(vscode: true, terminal: setting))
        }

        // Plain terminal session: card only when the setting is on
        precondition(allows(terminal: false) == false)
        precondition(allows(terminal: true))

        // Setting: off by default, read from UserDefaults
        let suite = "coucou.policy.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(NotchInteractionPolicy.terminalRepliesEnabled(defaults) == false)
        defaults.set(true, forKey: NotchInteractionPolicy.terminalRepliesKey)
        precondition(NotchInteractionPolicy.terminalRepliesEnabled(defaults))

        print("Notch interaction policy: 10 cases passed")
    }
}
