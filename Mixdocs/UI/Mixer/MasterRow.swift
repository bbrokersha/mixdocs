import SwiftUI

struct MasterRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme

    var body: some View {
        let devices = state.devices
        HStack(spacing: 10) {
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.colors.primaryText)
                .frame(width: 28, height: 28)
                .background(theme.colors.track, in: RoundedRectangle(cornerRadius: theme.controlCornerRadius, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Master").font(theme.font(13, .semibold))
                    Spacer()
                    Text(devices.masterMuted ? "Muted" : "\(Int((devices.masterVolume * 100).rounded()))%")
                        .font(theme.font(11).monospacedDigit())
                        .foregroundStyle(theme.colors.secondaryText)
                }
                VolumeSlider(
                    value: Binding(get: { devices.masterVolume }, set: { devices.setMasterVolume($0) }),
                    range: 0...1,
                    muted: devices.masterMuted
                )
                .disabled(!devices.hasVolumeControl)
            }

            ThemedIconButton(systemImage: devices.masterMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             help: devices.masterMuted ? "Unmute" : "Mute",
                             tint: devices.masterMuted ? .red : nil) {
                devices.setMasterMuted(!devices.masterMuted)
            }
        }
        .help(devices.hasVolumeControl ? "" : "This output device doesn't support software volume control")
    }
}
