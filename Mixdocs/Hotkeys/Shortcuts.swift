import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// Show / hide the mixer from anywhere. Default ⌥⌘V.
    static let toggleMixer = Self("toggleMixer", initial: .init(.v, modifiers: [.option, .command]))
    /// Optional second shortcut for the mixer (no default).
    static let toggleMixerAlternate = Self("toggleMixerAlternate")
    /// Open the settings window from anywhere. Default ⌥⌘,.
    static let openSettings = Self("openSettings", initial: .init(.comma, modifiers: [.option, .command]))
}

@MainActor
enum Hotkeys {
    static func register() {
        KeyboardShortcuts.onKeyUp(for: .toggleMixer) {
            MenuBarController.toggleMixer()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleMixerAlternate) {
            MenuBarController.toggleMixer()
        }
        KeyboardShortcuts.onKeyUp(for: .openSettings) {
            MenuBarController.openSettings()
        }
    }
}
