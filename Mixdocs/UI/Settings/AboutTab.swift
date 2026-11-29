import SwiftUI

struct AboutTab: View {
    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
            Text("Mixdocs").font(.title.bold())
            Text("Version \(version)").foregroundStyle(.secondary)
            Text("Per-app volume mixer for the macOS menu bar.\nBuilt on Core Audio process taps — no drivers, no kernel extensions.")
                .multilineTextAlignment(.center)
                .font(.callout)
            Link("github.com/bbrokersha/mixdocs", destination: URL(string: "https://github.com/bbrokersha/mixdocs")!)
                .font(.callout)
            Divider().padding(.horizontal, 40)
            VStack(spacing: 4) {
                Text("Released under the MIT License.")
                Text("KeyboardShortcuts by Sindre Sorhus (MIT).")
                Text("MenuBarExtraAccess by Steffan Andrews (MIT).")
                Text("Pixelify Sans font — SIL Open Font License 1.1.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}
