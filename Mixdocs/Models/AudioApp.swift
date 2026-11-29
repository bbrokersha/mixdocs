import AppKit
import Observation

/// One row in the mixer: an app (with all its helper processes) that is or recently was playing.
@MainActor
@Observable
final class AudioApp: Identifiable {
    let id: String
    let name: String
    let icon: NSImage

    var volume: Float
    var muted: Bool
    var isPlaying = false
    /// Smoothed peak level 0...1+ for the VU meter.
    var level: Float = 0

    @ObservationIgnored var target = TapTarget()
    /// UIDs of the devices the app outputs to (empty = unknown → default output).
    @ObservationIgnored var outputDeviceUIDs: [String] = []
    @ObservationIgnored var lastActive = Date.distantPast

    init(identity: AppIdentity, volume: Float, muted: Bool) {
        self.id = identity.id
        self.name = identity.name
        self.icon = AppGrouping.icon(for: identity)
        self.volume = volume
        self.muted = muted
    }
}
