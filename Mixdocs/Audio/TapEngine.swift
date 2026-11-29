import CoreAudio
import Foundation
import OSLog

private let log = Logger(subsystem: "io.github.bbrokersha.Mixdocs", category: "TapEngine")

/// Owns the `ProcessTap`s of every app and keeps them on the devices the apps actually use.
///
/// Per app the engine picks one of three modes:
/// - **process** — the app isn't at unity (≠100% or muted): its output is muted and re-rendered
///   with gain. Kept while the app's processes exist, so playback never starts unprocessed.
/// - **meter** — app at unity, mixer open and app playing: an unmuted tap that only measures
///   the level for the VU meter. The app's audio is not touched.
/// - **none** — the app plays untouched; costs nothing.
///
/// Routing: the processed audio is played on the device the app itself outputs to
/// (`kAudioProcessPropertyDevices`), falling back to the default output device. An app that
/// plays to several devices at once gets one device-filtered tap per device.
///
/// Taps are rebuilt (make-before-break) when an app moves to another device, when a device's
/// sample rate or stream layout changes, when a device disappears, and when a tap's own format
/// changes.
@MainActor
final class TapEngine {
    private struct Entry {
        let control: TapControl
        var target = TapTarget()
        /// UIDs of devices the app outputs to; empty = follow the default output device.
        var deviceUIDs: [String] = []
        var isPlaying = false
        var mode: ProcessTap.Mode?
        /// Running taps keyed by output device UID.
        var taps: [String: ProcessTap] = [:]
        var releaseTask: Task<Void, Never>?
    }

    private var entries: [String: Entry] = [:]
    private(set) var defaultDeviceUID: String = ""
    private var defaultDeviceListener: PropertyListener?
    /// Listeners on every device that currently hosts a tap.
    private var deviceListeners: [String: [PropertyListener]] = [:]
    private var deviceRebuildTasks: [String: Task<Void, Never>] = [:]
    /// Rate and output channel count of each device when its listeners were installed, so only
    /// real changes trigger rebuilds (creating aggregates can fire spurious notifications).
    private var deviceSnapshots: [String: DeviceSnapshot] = [:]

    private struct DeviceSnapshot: Equatable {
        var sampleRate: Float64
        var outputChannels: Int

        init(_ id: AudioDeviceID) {
            sampleRate = CoreAudioSystem.nominalSampleRate(id)
            outputChannels = OutputDeviceManager.outputChannelCount(id)
        }
    }

    /// Called with errors from tap creation (e.g. permission denied).
    var onError: ((Error) -> Void)?
    /// Called after a tap started successfully.
    var onTapStarted: (() -> Void)?
    /// Called when the default output device changes (apps move to it a moment later).
    var onDefaultDeviceChange: (() -> Void)?

    /// How long an app must stay at unity before its processing taps are torn down.
    var unityReleaseDelay: Duration = .seconds(3)

    /// While true, playing apps at unity get meter-only taps (VU meters in the open mixer).
    var isMetering = false {
        didSet {
            guard isMetering != oldValue else { return }
            for key in entries.keys { reconcile(key: key) }
        }
    }

    init() {
        defaultDeviceUID = Self.currentDefaultUID()
        defaultDeviceListener = try? PropertyListener(
            object: .system,
            address: AudioObjectPropertyAddress(kAudioHardwarePropertyDefaultOutputDevice)
        ) { [weak self] in
            Task { @MainActor in self?.handleDefaultDeviceChange() }
        }
    }

    // MARK: - Public API

    func control(for key: String) -> TapControl {
        if let e = entries[key] { return e.control }
        let entry = Entry(control: TapControl())
        entries[key] = entry
        return entry.control
    }

    /// Updates what an app consists of, where it plays and how loud it should be.
    func update(key: String, target: TapTarget, deviceUIDs: [String], isPlaying: Bool, volume: Float, muted: Bool) {
        let control = control(for: key)
        control.volume = volume
        control.muted = muted
        entries[key]?.target = target
        entries[key]?.deviceUIDs = Array(Set(deviceUIDs)).sorted()
        entries[key]?.isPlaying = isPlaying
        reconcile(key: key)
    }

    /// Remove an app entirely (all of its processes are gone).
    func remove(key: String) {
        guard let entry = entries.removeValue(forKey: key) else { return }
        entry.releaseTask?.cancel()
        entry.taps.values.forEach { $0.invalidate() }
        refreshDeviceListeners()
    }

    func stopAll() {
        for key in Array(entries.keys) { remove(key: key) }
    }

    #if DEBUG
    /// Output device UIDs of an app's running taps (diagnostics / self-test).
    func debugTapDevices(key: String) -> [String] { entries[key]?.taps.keys.sorted() ?? [] }
    func debugTapIdentity(key: String) -> [ObjectIdentifier] { entries[key]?.taps.values.map(ObjectIdentifier.init) ?? [] }
    private(set) var debugDeviceRebuilds = 0
    #endif

    // MARK: - State machine

    /// Devices the app's taps should play on.
    private func resolvedDevices(_ entry: Entry) -> [String] {
        let alive = entry.deviceUIDs.filter { CoreAudioSystem.isAlive(CoreAudioSystem.deviceID(forUID: $0)) }
        if !alive.isEmpty { return alive }
        return defaultDeviceUID.isEmpty ? [] : [defaultDeviceUID]
    }

    private func desiredMode(_ entry: Entry) -> ProcessTap.Mode? {
        guard !entry.target.isEmpty else { return nil }
        let atUnity = !entry.control.muted && abs(entry.control.volume - 1) < 0.001
        if !atUnity { return .process }
        return isMetering && entry.isPlaying ? .meter : nil
    }

    private func reconcile(key: String) {
        guard let entry = entries[key] else { return }
        let desired = desiredMode(entry)

        // Leaving processing for unity: wait a bit, the user may still be dragging the slider.
        if entry.mode == .process, desired != .process {
            if entry.releaseTask == nil {
                let delay = unityReleaseDelay
                entries[key]?.releaseTask = Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled, let self else { return }
                    self.entries[key]?.releaseTask = nil
                    self.releaseProcessing(key: key)
                }
            }
            sync(key: key, mode: .process)
            return
        }
        entries[key]?.releaseTask?.cancel()
        entries[key]?.releaseTask = nil

        if let desired {
            sync(key: key, mode: desired)
        } else {
            teardown(key: key)
        }
    }

    private func releaseProcessing(key: String) {
        guard let entry = entries[key], entry.mode == .process else { return }
        switch desiredMode(entry) {
        case .process: return
        case .meter: sync(key: key, mode: .meter)
        case nil:
            // At unity the processed signal equals the original, so swapping back is seamless.
            teardown(key: key)
        }
    }

    private func teardown(key: String) {
        guard let entry = entries[key], !entry.taps.isEmpty || entry.mode != nil else { return }
        entries[key]?.taps = [:]
        entries[key]?.mode = nil
        entry.taps.values.forEach { $0.invalidate() }
        refreshDeviceListeners()
    }

    /// Makes the app's taps match `mode` and its resolved devices. Make-before-break: new taps
    /// start first, then taps that are no longer needed fade out (processing) or stop.
    private func sync(key: String, mode: ProcessTap.Mode, forceRebuild devices: Set<String> = []) {
        guard var entry = entries[key] else { return }
        let wanted = resolvedDevices(entry)
        let multi = wanted.count > 1
        let modeChanged = entry.mode != mode
        var retired: [ProcessTap] = []
        var newTaps: [String: ProcessTap] = [:]

        for uid in wanted {
            if let existing = entry.taps[uid], !modeChanged, !devices.contains(uid),
               existing.target == entry.target, existing.filtersByDevice == multi, existing.isRunning {
                newTaps[uid] = existing
                continue
            }
            let old = entry.taps[uid]
            // Cross-fade only from a processing tap to a processing tap; when taking over from
            // the untouched app, start at unity gain so the switch is inaudible.
            let crossFade = (old?.mode == .process || (entry.mode == .process && !entry.taps.isEmpty)) && mode == .process
            let tap = ProcessTap(target: entry.target, mode: mode, outputDeviceUID: uid,
                                 filtersByDevice: multi, control: entry.control,
                                 fadeIn: crossFade, initialGain: crossFade ? entry.control.targetGain : 1,
                                 label: key)
            tap.onFormatChange = { [weak self] in
                Task { @MainActor in self?.rebuild(key: key, device: uid, reason: "tap format changed") }
            }
            do {
                try tap.start()
                newTaps[uid] = tap
                onTapStarted?()
            } catch {
                log.error("Tap start failed for \(key) on \(uid): \(String(describing: error))")
                onError?(error)
                if let old { newTaps[uid] = old } // keep what we had rather than going silent
            }
        }
        for (uid, tap) in entry.taps where newTaps[uid] !== tap {
            retired.append(tap)
        }

        entry.taps = newTaps
        entry.mode = newTaps.isEmpty ? nil : mode
        entries[key] = entry
        refreshDeviceListeners()

        for tap in retired {
            if tap.mode == .process && mode == .process {
                Task {
                    await tap.fadeOut()
                    tap.invalidate()
                }
            } else {
                tap.invalidate()
            }
        }
    }

    private func rebuild(key: String, device uid: String, reason: String) {
        guard let entry = entries[key], let mode = entry.mode, entry.taps[uid] != nil else { return }
        log.info("Rebuilding \(key) on \(uid): \(reason)")
        sync(key: key, mode: mode, forceRebuild: [uid])
    }

    // MARK: - Devices

    private static func currentDefaultUID() -> String {
        guard let id = try? CoreAudioSystem.defaultOutputDevice(), id.isValid else { return "" }
        return (try? CoreAudioSystem.deviceUID(id)) ?? ""
    }

    private func handleDefaultDeviceChange() {
        let previous = defaultDeviceUID
        defaultDeviceUID = Self.currentDefaultUID()
        guard defaultDeviceUID != previous else { return }
        log.info("Default output changed: \(previous) -> \(self.defaultDeviceUID)")
        onDefaultDeviceChange?()
        for key in entries.keys { reconcile(key: key) }
    }

    /// Keeps sample-rate / layout / alive listeners on exactly the devices hosting taps.
    private func refreshDeviceListeners() {
        let inUse = Set(entries.values.flatMap { $0.taps.keys })
        for uid in deviceListeners.keys where !inUse.contains(uid) {
            deviceListeners.removeValue(forKey: uid)
            deviceSnapshots.removeValue(forKey: uid)
        }
        for uid in inUse where deviceListeners[uid] == nil {
            let id = CoreAudioSystem.deviceID(forUID: uid)
            guard id.isValid else { continue }
            let handler: @Sendable () -> Void = { [weak self] in
                Task { @MainActor in self?.deviceChanged(uid: uid) }
            }
            let addresses = [
                AudioObjectPropertyAddress(kAudioDevicePropertyNominalSampleRate),
                AudioObjectPropertyAddress(kAudioDevicePropertyDeviceIsAlive),
                AudioObjectPropertyAddress(kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeOutput),
            ]
            deviceListeners[uid] = addresses.compactMap { try? PropertyListener(object: id, address: $0, handler: handler) }
            deviceSnapshots[uid] = DeviceSnapshot(id)
        }
    }

    /// A device's rate / layout / presence changed: rebuild every tap on it once things settle.
    private func deviceChanged(uid: String) {
        deviceRebuildTasks[uid]?.cancel()
        deviceRebuildTasks[uid] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150)) // coalesce bursts of notifications
            guard !Task.isCancelled, let self else { return }
            self.deviceRebuildTasks[uid] = nil
            let id = CoreAudioSystem.deviceID(forUID: uid)
            let alive = CoreAudioSystem.isAlive(id)
            if alive {
                let now = DeviceSnapshot(id)
                guard now != self.deviceSnapshots[uid] else { return } // nothing that matters changed
                self.deviceSnapshots[uid] = now
            }
            log.info("Device \(uid) changed (alive: \(alive), rate: \(CoreAudioSystem.nominalSampleRate(id)))")
            #if DEBUG
            self.debugDeviceRebuilds += 1
            #endif
            for (key, entry) in self.entries where entry.taps[uid] != nil {
                if alive {
                    self.rebuild(key: key, device: uid, reason: "device format changed")
                } else {
                    // Device is gone: re-resolve (falls back to the default output).
                    self.deviceListeners.removeValue(forKey: uid)
                    if let mode = entry.mode { self.sync(key: key, mode: mode, forceRebuild: [uid]) }
                }
            }
        }
    }
}
