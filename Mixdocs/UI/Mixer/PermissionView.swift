import SwiftUI

/// Shown until the user grants "System Audio Recording" access.
struct PermissionView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme

    var body: some View {
        let denied = state.permission.status == .denied
        VStack(alignment: .leading, spacing: 8) {
            Label(denied ? "Audio access denied" : "Audio access needed",
                  systemImage: denied ? "exclamationmark.triangle.fill" : "waveform.badge.mic")
                .font(theme.font(13, .semibold))
            Text(denied
                 ? "Allow Mixdocs in System Settings → Privacy & Security → Screen & System Audio Recording, under “System Audio Recording Only”."
                 : "To change the volume of individual apps, Mixdocs needs permission to capture system audio. Audio never leaves your Mac.")
                .font(theme.font(11))
                .foregroundStyle(theme.colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if denied {
                    Button("Open System Settings") { state.permission.openSystemSettings() }
                    Button("Check Again") { state.permission.refresh() }
                } else {
                    Button("Allow Access") { state.requestPermission() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.small)
            .modifier(ThemedTextButton())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedSection(theme)
    }
}
