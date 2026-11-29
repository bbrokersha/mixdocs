import SwiftUI

struct OutputDeviceBar: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme

    var body: some View {
        let devices = state.devices
        HStack(spacing: 8) {
            Menu {
                ForEach(devices.devices) { device in
                    Button {
                        devices.select(device)
                    } label: {
                        if device.id == devices.current?.id {
                            Label(device.name, systemImage: "checkmark")
                        } else {
                            Label(device.name, systemImage: device.symbolName)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: devices.current?.symbolName ?? "speaker.slash")
                    Text(devices.current?.name ?? String(localized: "No output device"))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(theme.font(12))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .help("Output device")

            Spacer(minLength: 0)

            ThemedIconButton(systemImage: "gearshape.fill", help: "Settings (⌘,)") {
                MenuBarController.openSettings()
            }

            ThemedIconButton(systemImage: "power", help: "Quit Mixdocs") {
                NSApp.terminate(nil)
            }
        }
    }
}
