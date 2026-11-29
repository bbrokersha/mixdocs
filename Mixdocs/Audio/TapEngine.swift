import CoreAudio
import Foundation
import OSLog

private let log = Logger(subsystem: "io.github.bbrokersha.Mixdocs", category: "TapEngine")

/// Owns one `ProcessTap` per app and keeps them on the current default output device.
///
/// Per app the engine picks one of three states:
/// - **process** — the app isn't at unity (≠100% or muted): its output is muted and re-rendered
///   with gain. Kept while the app's processes exist, so playback never starts unprocessed.
/// - **meter** — app at unity, mixer open and app playing: an unmuted tap that only measures
///   the level for the VU meter. The app's audio is not touched.
/// - **none** — the app plays untouched; costs nothing.
@MainActor
final class TapEngine {
    private struct Entry {
        let control: TapControl
        var target = TapTarget()
        var isPlaying = false
        var tap: ProcessTap?
        var releaseTask: Task<Void, Never>?
    }

    private var entries: [String: Entry] = [:]
    private(set) var outputDeviceID: AudioDeviceID = .unknown
    private(set) var outputDeviceUID: String = ""
    private var defaultDeviceListener: PropertyListener?
    private var aliveListener: PropertyListener?

    /// Called with errors from tap creation (e.g. permission denied).
    var onError: ((Error) -> Void)?
    /// Called after a tap started successfully.
    var onTapStarted: (() -> Void)?

    /// How long an app must stay at unity before its processing tap is torn down.
    var unityReleaseDelay: Duration = .seconds(3)

    /// While true, playing apps at unity get meter-only taps (VU meters in the open mixer).
    var isMetering = false {
        didSet {
            guard isMetering != oldValue else { return }
            for key in entries.keys { reconcile(key: key) }
        }
    }

    init() {
        refreshOutputDevice()
        defaultDeviceListener = try? PropertyListener(
            object: .system,
            address: AudioObjectPropertyAddress(kAudioHardwarePropertyDefaultOutputDevice)
        ) { [weak self] in
            Task { @MainActor in self?.handleOutputDeviceChange() }
        }
    }

    // MARK: - Public API

    func control(for key: String) -> TapControl {
        if let e = entries[key] { return e.control }
        let entry = Entry(control: TapControl())
        entries[key] = entry
        return entry.control
    }

    /// Updates what an app consists of and how loud it should be; creates/tears down taps as needed.
    func update(key: String, target: TapTarget, isPlaying: Bool, volume: Float, muted: Bool) {
        let control = control(for: key)
        control.volume = volume
        control.muted = muted
        entries[key]?.target = target
        entries[key]?.isPlaying = isPlaying
        reconcile(key: key)
    }

    /// Remove an app entirely (all of its processes are gone).
    func remove(key: String) {
        guard let entry = entries.removeValue(forKey: key) else { return }
        entry.releaseTask?.cancel()
        entry.tap?.invalidate()
    }

    func stopAll() {
        for key in Array(entries.keys) { remove(key: key) }
    }

    // MARK: - State machine

    private func desiredMode(_ entry: Entry) -> ProcessTap.Mode? {
        guard !entry.target.isEmpty, !outputDeviceUID.isEmpty else { return nil }
        let atUnity = !entry.control.muted && abs(entry.control.volume - 1) < 0.001
        if !atUnity { return .process }
        return isMetering && entry.isPlaying ? .meter : nil
    }

    private func reconcile(key: String) {
        guard let entry = entries[key] else { return }
        let desired = desiredMode(entry)
        let current = entry.tap?.mode

        // Leaving processing for unity: wait a bit, the user may still be dragging the slider.
        if current == .process, desired != .process {
            if entry.releaseTask == nil {
                let delay = unityReleaseDelay
                entries[key]?.releaseTask = Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled, let self else { return }
                    self.entries[key]?.releaseTask = nil
                    self.releaseProcessing(key: key)
                }
            }
            if entry.tap?.target != entry.target { rebuild(key: key, mode: .process) }
            return
        }
        entries[key]?.releaseTask?.cancel()
        entries[key]?.releaseTask = nil

        switch desired {
        case nil:
            if let tap = entry.tap {
                entries[key]?.tap = nil
                tap.invalidate()
            }
        case .some(let mode):
            if current != mode || entry.tap?.target != entry.target || entry.tap?.outputDeviceUID != outputDeviceUID {
                rebuild(key: key, mode: mode)
            }
        }
    }

    private func releaseProcessing(key: String) {
        guard let entry = entries[key], entry.tap?.mode == .process else { return }
        let desired = desiredMode(entry)
        if desired == .process { return }
        if desired == .meter {
            rebuild(key: key, mode: .meter)
        } else {
            // At unity the processed signal equals the original, so swapping back is seamless.
            entries[key]?.tap = nil
            entry.tap?.invalidate()
        }
    }

    /// Make-before-break: start the new tap first, then retire the old one.
    private func rebuild(key: String, mode: ProcessTap.Mode) {
        guard var entry = entries[key], !entry.target.isEmpty, !outputDeviceUID.isEmpty else { return }
        let old = entry.tap
        // Cross-fade only between two processing taps; when taking over from the untouched app,
        // start at unity gain so the switch is inaudible.
        let crossFade = old?.mode == .process && mode == .process
        let new = ProcessTap(target: entry.target,
                             mode: mode,
                             outputDeviceUID: outputDeviceUID,
                             control: entry.control,
                             fadeIn: crossFade,
                             initialGain: crossFade ? entry.control.targetGain : 1,
                             label: key)
        do {
            try new.start()
        } catch {
            log.error("Tap start failed for \(key): \(String(describing: error))")
            onError?(error)
            return
        }
        entry.tap = new
        entries[key] = entry
        onTapStarted?()

        guard let old else { return }
        if crossFade {
            Task {
                await old.fadeOut()
                old.invalidate()
            }
        } else {
            old.invalidate()
        }
    }

    // MARK: - Output device

    private func refreshOutputDevice() {
        outputDeviceID = (try? CoreAudioSystem.defaultOutputDevice()) ?? .unknown
        outputDeviceUID = outputDeviceID.isValid ? ((try? CoreAudioSystem.deviceUID(outputDeviceID)) ?? "") : ""
        aliveListener = outputDeviceID.isValid ? try? PropertyListener(
            object: outputDeviceID,
            address: AudioObjectPropertyAddress(kAudioDevicePropertyDeviceIsAlive)
        ) { [weak self] in
            Task { @MainActor in self?.handleOutputDeviceChange() }
        } : nil
    }

    private func handleOutputDeviceChange() {
        let previous = outputDeviceUID
        refreshOutputDevice()
        guard outputDeviceUID != previous else { return }
        log.info("Output device changed: \(previous) -> \(self.outputDeviceUID)")
        for key in entries.keys {
            guard let mode = entries[key]?.tap?.mode else { reconcile(key: key); continue }
            rebuild(key: key, mode: mode)
        }
    }
}
