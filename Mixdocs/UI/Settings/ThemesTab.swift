import SwiftUI

struct ThemesTab: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                ForEach(Theme.all) { theme in
                    ThemeCard(theme: theme, isSelected: theme.id == state.themeID) {
                        state.themeID = theme.id
                    }
                }
            }
            .padding(20)
        }
        .frame(minHeight: 260)
    }
}

private struct ThemeCard: View {
    let theme: Theme
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                ThemePreview(theme: theme)
                    .frame(height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack {
                    Text(theme.displayName).font(.headline)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quaternary.opacity(0.5)))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Miniature mixer row rendered with the given theme.
private struct ThemePreview: View {
    let theme: Theme
    @State private var volume: Float = 0.7

    var body: some View {
        ZStack {
            switch theme.background {
            case .glass:
                LinearGradient(colors: [.blue.opacity(0.5), .purple.opacity(0.5), .orange.opacity(0.4)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            case .solid(let color):
                color
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "music.note")
                    Text("Music").font(theme.font(12, .medium))
                    Spacer()
                    Text("70%").font(theme.font(10).monospacedDigit()).foregroundStyle(theme.colors.secondaryText)
                }
                VolumeSlider(value: $volume, range: 0...1)
                LevelMeter(level: 0.35)
            }
            .foregroundStyle(theme.colors.primaryText)
            .themedSection(theme, padding: 10)
            .padding(10)
        }
        .environment(\.theme, theme)
        .environment(\.colorScheme, theme.colorScheme ?? .light)
        .allowsHitTesting(false)
    }
}
