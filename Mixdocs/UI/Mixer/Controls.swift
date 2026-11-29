import SwiftUI

/// Maps a linear peak (0...1+) to a meter position 0...1 on a −50…0 dB scale.
func meterPosition(_ level: Float) -> Double {
    guard level > 0 else { return 0 }
    let db = 20 * log10(Double(level))
    return min(max((db + 50) / 50, 0), 1)
}

/// Volume slider rendered according to the theme.
struct VolumeSlider: View {
    @Environment(\.theme) private var theme
    @Binding var value: Float
    var range: ClosedRange<Float>
    var muted = false

    var body: some View {
        switch theme.slider {
        case .native:
            Slider(value: $value, in: range)
                .controlSize(.small)
                .tint(muted ? theme.colors.mutedTint : (value > 1 ? .orange : theme.colors.accent))
        case .segmented(let count):
            SegmentedSlider(value: $value, range: range, count: count, muted: muted)
        }
    }
}

/// Discrete block slider (used by themes like Pixel).
struct SegmentedSlider: View {
    @Environment(\.theme) private var theme
    @Binding var value: Float
    var range: ClosedRange<Float>
    var count: Int
    var muted: Bool

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2
            let width = (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count)
            let fraction = Double((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let lit = Int((fraction * Double(count)).rounded())
            HStack(spacing: spacing) {
                ForEach(0..<count, id: \.self) { i in
                    Rectangle()
                        .fill(i < lit ? (muted ? theme.colors.mutedTint : theme.meterColor(at: Double(i) / Double(count))) : theme.colors.track)
                        .frame(width: width)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let f = min(max(g.location.x / geo.size.width, 0), 1)
                let stepped = (f * Double(count)).rounded() / Double(count)
                value = range.lowerBound + Float(stepped) * (range.upperBound - range.lowerBound)
            })
        }
        .frame(height: 12)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) / Float(count)
            switch direction {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
        }
    }
}

/// Small VU meter.
struct LevelMeter: View {
    @Environment(\.theme) private var theme
    var level: Float

    var body: some View {
        let position = meterPosition(level)
        switch theme.meter {
        case .capsule:
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.colors.track)
                    Capsule()
                        .fill(LinearGradient(colors: [theme.colors.meterLow, theme.colors.meterLow, theme.colors.meterMid, theme.colors.meterHigh],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width)
                        .mask(alignment: .leading) {
                            Capsule().frame(width: geo.size.width * position)
                        }
                }
            }
            .frame(height: 3)
            .animation(.linear(duration: 0.05), value: position)
        case .segmented(let count):
            HStack(spacing: 1) {
                ForEach(0..<count, id: \.self) { i in
                    let p = Double(i) / Double(count)
                    Rectangle().fill(position > p ? theme.meterColor(at: p) : theme.colors.track)
                }
            }
            .frame(height: 4)
        }
    }
}

/// Square or glass icon button depending on the theme.
struct ThemedIconButton: View {
    @Environment(\.theme) private var theme
    var systemImage: String
    var help: LocalizedStringKey
    var tint: Color? = nil
    var action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 18, height: 18)
                .contentTransition(.symbolEffect(.replace))
        }
        .help(help)
        .foregroundStyle(tint ?? theme.colors.primaryText)

        switch theme.background {
        case .glass:
            button.buttonStyle(.glass).buttonBorderShape(.circle)
        case .solid:
            button.buttonStyle(SquareButtonStyle(theme: theme))
        }
    }
}

/// Flat square button for solid themes.
struct SquareButtonStyle: ButtonStyle {
    let theme: Theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(5)
            .background(
                RoundedRectangle(cornerRadius: theme.controlCornerRadius)
                    .fill(configuration.isPressed ? theme.colors.track.opacity(2) : theme.colors.sectionFill)
            )
            .overlay(RoundedRectangle(cornerRadius: theme.controlCornerRadius).strokeBorder(theme.colors.track, lineWidth: 1))
    }
}

/// Theme-appropriate style for text buttons (bordered on Glass, flat square on solid themes).
struct ThemedTextButton: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        switch theme.background {
        case .glass: content.buttonStyle(.bordered)
        case .solid: content.buttonStyle(SquareButtonStyle(theme: theme)).font(theme.font(12))
        }
    }
}
