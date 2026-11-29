import AppKit
import CoreAudio
import OSLog

private let log = Logger(subsystem: "io.github.bbrokersha.Mixdocs", category: "ProcessMonitor")

/// A Core Audio process object with the info we need.
struct AudioProcessInfo: Hashable, Sendable {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningOutput: Bool
    /// Devices the process is sending output to (empty when idle).
    let outputDevices: [AudioDeviceID]
}

/// Tracks which processes exist in Core Audio and which of them are producing output.
///
/// - Process list changes come from a `kAudioHardwarePropertyProcessObjectList` listener.
/// - Each process' output devices (`kAudioProcessPropertyDevices`) are tracked too, so taps can
///   play on the device the app actually uses (not just the system default).
/// - `kAudioProcessPropertyIsRunningOutput` change notifications are **not delivered** reliably
///   (on macOS 26/27 a listener registers fine but never fires), and a new process usually
///   appears in the list *before* it starts output. So output state is also polled: a few quick
///   re-checks right after the list changes, plus a cheap periodic poll — fast while the mixer
///   is open, slow otherwise.
@MainActor
@Observable
final class AudioProcessMonitor {
    private(set) var processes: [AudioProcessInfo] = []
    /// Called on the main actor whenever `processes` changes.
    @ObservationIgnored var onChange: (() -> Void)?

    /// Seconds between output-state polls. Set lower while the mixer is visible.
    @ObservationIgnored var pollInterval: Duration = .seconds(3) {
        didSet { if pollInterval != oldValue { startPolling() } }
    }

    @ObservationIgnored private var listListener: PropertyListener?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var recheckTask: Task<Void, Never>?
    @ObservationIgnored private let ownPID = ProcessInfo.processInfo.processIdentifier

    init() {
        do {
            listListener = try PropertyListener(
                object: .system,
                address: AudioObjectPropertyAddress(kAudioHardwarePropertyProcessObjectList)
            ) { [weak self] in
                Task { @MainActor in self?.processListChanged() }
            }
        } catch {
            log.error("Process list listener failed: \(String(describing: error))")
        }
        reload()
        startPolling()
    }

    /// Processes currently producing output (excluding ourselves).
    var playing: [AudioProcessInfo] { processes.filter { $0.isRunningOutput } }

    /// Full re-read of the process list and every process' properties.
    func reload() {
        let objects = (try? CoreAudioSystem.processObjects()) ?? []
        var result: [AudioProcessInfo] = []
        result.reserveCapacity(objects.count)
        let previous = Dictionary(uniqueKeysWithValues: processes.map { ($0.objectID, $0) })
        for object in objects {
            // PID and bundle ID never change for a process object; reuse them.
            let pid = previous[object]?.pid ?? object.processPID
            guard pid > 0, pid != ownPID else { continue }
            let bundleID = previous[object]?.bundleID ?? object.processBundleID
            result.append(AudioProcessInfo(objectID: object, pid: pid, bundleID: bundleID,
                                           isRunningOutput: object.processIsRunningOutput,
                                           outputDevices: object.processOutputDevices))
        }
        publish(result)
    }

    // MARK: - Internals

    private func publish(_ result: [AudioProcessInfo]) {
        guard result != processes else { return }
        processes = result
        onChange?()
    }

    /// Cheap check: only re-read output state and output devices of known processes.
    private func pollOutputState() {
        var changed = false
        let updated = processes.map { p -> AudioProcessInfo in
            let running = p.objectID.processIsRunningOutput
            let devices = p.objectID.processOutputDevices
            if running != p.isRunningOutput || devices != p.outputDevices { changed = true }
            return AudioProcessInfo(objectID: p.objectID, pid: p.pid, bundleID: p.bundleID,
                                    isRunningOutput: running, outputDevices: devices)
        }
        if changed { publish(updated) }
    }

    /// Re-check quickly a few times, e.g. right after the default output device changed
    /// (apps move to the new device a moment later).
    func burstPoll() {
        processListChanged()
    }

    private func processListChanged() {
        reload()
        // New processes typically start output a moment after they appear in the list.
        recheckTask?.cancel()
        recheckTask = Task { [weak self] in
            for delay in [200, 400, 900] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled else { return }
                self?.pollOutputState()
            }
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        let interval = pollInterval
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                self?.pollOutputState()
            }
        }
    }
}
