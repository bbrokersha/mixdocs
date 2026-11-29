import SwiftUI

/// Everything that defines how the mixer looks. A new theme is one file that declares a
/// `static let` of this type plus one line in `Theme.all`.
struct Theme: Identifiable, Sendable {
    enum Background: Sendable {
        /// Liquid Glass (`.glassEffect()`), follows the system light/dark appearance.
        case glass
        /// Opaque fill.
        case solid(Color)
    }

    enum SliderStyle: Sendable {
        /// Native `Slider`.
        case native
        /// Row of discrete blocks colored low → mid → high.
        case segmented(count: Int)
    }

    enum MeterStyle: Sendable {
        case capsule
        case segmented(count: Int)
    }

    struct Colors: Sendable {
        var accent: Color
        var primaryText: Color
        var secondaryText: Color
        /// Fill for sections / rows on top of the window background.
        var sectionFill: Color
        /// Track / empty-segment color for sliders and meters.
        var track: Color
        var meterLow: Color
        var meterMid: Color
        var meterHigh: Color
        var mutedTint: Color
    }

    let id: String
    let displayName: String
    let colors: Colors
    let background: Background
    let slider: SliderStyle
    let meter: MeterStyle
    /// Corner radius of window sections / cards.
    let cornerRadius: CGFloat
    /// Corner radius of buttons and small controls (0 = square).
    let controlCornerRadius: CGFloat
    /// Forced color scheme, or nil to follow the system.
    let colorScheme: ColorScheme?
    let fontProvider: @Sendable (_ size: CGFloat, _ weight: Font.Weight) -> Font

    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { fontProvider(size, weight) }

    /// Color for a position 0...1 along a meter / segmented slider.
    func meterColor(at position: Double) -> Color {
        position < 0.6 ? colors.meterLow : (position < 0.85 ? colors.meterMid : colors.meterHigh)
    }

    static let all: [Theme] = [.glass, .pixel]

    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? .glass }
}

// MARK: - Environment

extension EnvironmentValues {
    @Entry var theme: Theme = .glass
}

/// Shared helpers so views stay theme-agnostic.
extension View {
    /// Background for a card / section in the current theme.
    @ViewBuilder
    func themedSection(_ theme: Theme, padding: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous)
        switch theme.background {
        case .glass:
            self.padding(padding).glassEffect(.regular, in: shape)
        case .solid:
            self.padding(padding)
                .background(theme.colors.sectionFill, in: shape)
                .overlay(shape.strokeBorder(theme.colors.track, lineWidth: 1))
        }
    }

    /// Window-level background.
    @ViewBuilder
    func themedWindowBackground(_ theme: Theme) -> some View {
        switch theme.background {
        case .glass: self
        case .solid(let color): self.background(color)
        }
    }
}
