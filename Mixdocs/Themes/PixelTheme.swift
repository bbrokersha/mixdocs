import SwiftUI

extension Theme {
    /// Retro theme: dark background, bundled pixel font (Pixelify Sans, OFL), segmented
    /// green → yellow → red volume blocks and square, unrounded controls.
    static let pixel = Theme(
        id: "pixel",
        displayName: "Pixel",
        colors: Colors(
            accent: Color(hex: 0x3DDC84),
            primaryText: Color(hex: 0xE8E6E3),
            secondaryText: Color(hex: 0x8B90A0),
            sectionFill: Color(hex: 0x1C1F27),
            track: Color(hex: 0x2E3240),
            meterLow: Color(hex: 0x3DDC84),
            meterMid: Color(hex: 0xF5C542),
            meterHigh: Color(hex: 0xF0544F),
            mutedTint: Color(hex: 0x4A4F5E)
        ),
        background: .solid(Color(hex: 0x111318)),
        slider: .segmented(count: 20),
        meter: .segmented(count: 20),
        cornerRadius: 0,
        controlCornerRadius: 0,
        colorScheme: .dark,
        fontProvider: { size, weight in
            .custom(FontRegistry.pixelFamily, size: size * 1.08).weight(weight)
        }
    )
}

extension Color {
    /// `0xRRGGBB`.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}
