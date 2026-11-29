import Foundation

/// Persists per-app volume and mute by bundle ID (or path key) in UserDefaults.
@MainActor
final class AppVolumeStore {
    struct Setting: Codable, Equatable {
        var volume: Float = 1
        var muted: Bool = false
    }

    private let defaults: UserDefaults
    private let key = "appVolumes.v1"
    private var settings: [String: Setting]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: Setting].self, from: data) {
            settings = decoded
        } else {
            settings = [:]
        }
    }

    func setting(for id: String) -> Setting { settings[id] ?? Setting() }

    func set(_ setting: Setting, for id: String) {
        if setting == Setting() {
            settings.removeValue(forKey: id) // keep the store small: defaults aren't stored
        } else {
            settings[id] = setting
        }
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
        }
    }
}
