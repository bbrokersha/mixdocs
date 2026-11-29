import SwiftUI

extension Theme {
    /// Default theme: modern macOS look with Liquid Glass, system font, native sliders.
    static let glass = Theme(
        id: "glass",
        displayName: "Glass",
        colors: Colors(
            accent: .accentColor,
            primaryText: .primary,
            secondaryText: .secondary,
            sectionFill: Color.primary.opacity(0.05),
            track: Color.primary.opacity(0.12),
            meterLow: .green,
            meterMid: .yellow,
            meterHigh: .red,
            mutedTint: .secondary
        ),
        background: .glass,
        slider: .native,
        meter: .capsule,
        cornerRadius: 16,
        controlCornerRadius: 8,
        colorScheme: nil,
        fontProvider: { size, weight in .system(size: size, weight: weight) }
    )
}
