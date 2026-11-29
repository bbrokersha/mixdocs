import ServiceManagement
import SwiftUI

struct GeneralTab: View {
    @Environment(AppState.self) private var state
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        @Bindable var state = state
        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if loginStatus == .requiresApproval {
                    HStack {
                        Text("Approve Mixdocs in System Settings → General → Login Items.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let loginError {
                    Text(loginError).font(.callout).foregroundStyle(.red)
                }
            }

            Section("Mixer") {
                Toggle("Show Master volume", isOn: $state.showMaster)
                Text("When off, the mixer lists only the apps that are playing audio.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Allow boost above 100%", isOn: $state.allowBoost)
                Text("Lets app sliders go up to 200%. A soft limiter prevents harsh clipping, but loud sources may still distort.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Audio access") {
                LabeledContent("System audio recording") {
                    switch state.permission.status {
                    case .authorized: Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .denied: Label("Denied", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                    case .unknown: Label("Not determined", systemImage: "questionmark.circle").foregroundStyle(.secondary)
                    }
                }
                Button("Open Privacy Settings…") { state.permission.openSystemSettings() }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            state.permission.refresh()
            loginStatus = SMAppService.mainApp.status
            launchAtLogin = loginStatus == .enabled || loginStatus == .requiresApproval
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled { try service.register() }
            } else {
                if service.status == .enabled || service.status == .requiresApproval { try service.unregister() }
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = service.status
    }
}
