import KeyboardShortcuts
import SwiftUI

struct HotkeysTab: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        Form {
            Section {
                KeyboardShortcuts.Recorder("Shortcut:", name: .toggleMixer)
                KeyboardShortcuts.Recorder("Alternate shortcut:", name: .toggleMixerAlternate)
            } header: {
                Text("Show / hide mixer")
            } footer: {
                Text("Shortcuts need at least one modifier (⌘ ⌥ ⌃ ⇧), or use a function key such as F13–F19 on its own.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Mouse button:", selection: $state.mouseTrigger) {
                    ForEach(MouseTrigger.allCases) { Text($0.title).tag($0) }
                }
                Picker("While holding:", selection: $state.mouseModifier) {
                    ForEach(MouseTriggerModifier.allCases) { Text($0.title).tag($0) }
                }
                .disabled(state.mouseTrigger == .none)
            } header: {
                Text("Show / hide mixer with the mouse")
            } footer: {
                Text("The click still reaches the app under the pointer (Button 4 is also “Back” in browsers). Pick a modifier to avoid conflicts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                KeyboardShortcuts.Recorder("Shortcut:", name: .openSettings)
            } header: {
                Text("Open settings")
            } footer: {
                Text("These shortcuts work from any app. While the mixer is open, ⌘, also opens Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Restore Defaults") {
                    KeyboardShortcuts.reset(.toggleMixer, .toggleMixerAlternate, .openSettings)
                    state.mouseTrigger = .none
                    state.mouseModifier = .none
                }
            }
        }
        .formStyle(.grouped)
    }
}
