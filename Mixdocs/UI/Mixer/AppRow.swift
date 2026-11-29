import SwiftUI

struct AppRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let app: AudioApp

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 28, height: 28)
                .saturation(app.muted ? 0 : 1)
                .opacity(app.muted ? 0.55 : (app.isPlaying ? 1 : 0.75))

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(app.name)
                        .font(theme.font(13, .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(app.muted ? "Muted" : "\(Int((app.volume * 100).rounded()))%")
                        .font(theme.font(11).monospacedDigit())
                        .foregroundStyle(app.volume > 1 && !app.muted ? Color.orange : theme.colors.secondaryText)
                }
                VolumeSlider(
                    value: Binding(get: { app.volume }, set: { state.setVolume(app, $0) }),
                    range: 0...state.maxVolume,
                    muted: app.muted
                )
                LevelMeter(level: app.level)
            }

            ThemedIconButton(systemImage: app.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             help: app.muted ? "Unmute" : "Mute",
                             tint: app.muted ? .red : nil) {
                state.toggleMute(app)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Reset to 100%") { state.setVolume(app, 1) }
        }
    }
}
