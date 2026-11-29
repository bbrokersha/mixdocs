import CoreText
import Foundation
import OSLog

/// Registers fonts bundled with the app (process scope) so themes can use them by name.
enum FontRegistry {
    static let pixelFamily = "Pixelify Sans"

    static func registerBundledFonts() {
        for name in ["PixelifySans"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else {
                Logger(subsystem: "io.github.bbrokersha.Mixdocs", category: "Fonts").error("Missing bundled font \(name)")
                continue
            }
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                // Already registered is fine (e.g. re-entrant init in previews).
                error?.release()
            }
        }
    }
}
