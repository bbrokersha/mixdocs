import AppKit

/// Mouse button that toggles the mixer. Raw values are `NSEvent.buttonNumber`s (0 = off).
enum MouseTrigger: Int, CaseIterable, Identifiable {
    case none = 0
    case middle = 2
    case button4 = 3
    case button5 = 4

    var id: Int { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .none: "Off"
        case .middle: "Middle button (wheel click)"
        case .button4: "Button 4 (Back)"
        case .button5: "Button 5 (Forward)"
        }
    }
}

/// Modifier key that must be held together with the mouse button.
enum MouseTriggerModifier: Int, CaseIterable, Identifiable {
    case none = 0, option, control, command, shift

    var id: Int { rawValue }

    var flags: NSEvent.ModifierFlags {
        switch self {
        case .none: []
        case .option: .option
        case .control: .control
        case .command: .command
        case .shift: .shift
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .none: "No modifier"
        case .option: "⌥ Option"
        case .control: "⌃ Control"
        case .command: "⌘ Command"
        case .shift: "⇧ Shift"
        }
    }
}

/// Watches "other" mouse buttons system-wide and toggles the mixer.
///
/// Global monitors for mouse events don't need Accessibility permission (only key events do).
/// They can't swallow the click, so e.g. Button 4 still also means "Back" in a browser —
/// requiring a modifier avoids that.
@MainActor
final class MouseTriggerMonitor {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var trigger: MouseTrigger = .none
    private var modifier: MouseTriggerModifier = .none

    func update(trigger: MouseTrigger, modifier: MouseTriggerModifier) {
        self.trigger = trigger
        self.modifier = modifier
        removeMonitors()
        guard trigger != .none else { return }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .otherMouseDown) { event in
            let button = event.buttonNumber
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            Task { @MainActor in MouseTriggerMonitor.handle(button: button, flags: flags) }
        }
        // While our own window (the mixer) is key, global monitors don't see the click.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let handled = MainActor.assumeIsolated {
                MouseTriggerMonitor.handle(button: event.buttonNumber, flags: flags)
            }
            return handled ? nil : event
        }
        Self.current = self
    }

    private static weak var current: MouseTriggerMonitor?

    @discardableResult
    static func handle(button: Int, flags: NSEvent.ModifierFlags) -> Bool {
        guard let monitor = current, monitor.trigger != .none,
              button == monitor.trigger.rawValue, flags == monitor.modifier.flags else { return false }
        MenuBarController.toggleMixer()
        return true
    }

    private func removeMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }
}
