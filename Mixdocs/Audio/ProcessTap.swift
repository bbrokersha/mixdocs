import CoreAudio
import Foundation
import OSLog

private let log = Logger(subsystem: "io.github.bbrokersha.Mixdocs", category: "ProcessTap")

/// What a tap captures: processes by bundle ID (macOS 26+, follows helpers that restart) plus
/// process objects that have no bundle ID (command-line tools).
struct TapTarget: Equatable, Sendable {
    var bundleIDs: [String] = []
    var processObjects: [AudioObjectID] = []

    var isEmpty: Bool { bundleIDs.isEmpty && processObjects.isEmpty }

    init(bundleIDs: [String] = [], processObjects: [AudioObjectID] = []) {
        self.bundleIDs = Array(Set(bundleIDs)).sorted()
        self.processObjects = Array(Set(processObjects)).sorted()
    }
}

/// One Core Audio process tap + private aggregate device + IOProc.
///
/// `.process` mode mutes the app's original output, applies gain and plays the result on
/// `outputDeviceUID`. `.meter` mode leaves the app untouched and only measures its level.
final class ProcessTap: @unchecked Sendable {
    enum Mode: Sendable { case process, meter }

    let target: TapTarget
    let mode: Mode
    let outputDeviceUID: String
    /// When an app plays to several devices at once, each tap only captures the app's audio for
    /// its own device. `false` captures everything the app plays (single-device case).
    let filtersByDevice: Bool
    /// Called (on the main queue) when the tap's format changes; the tap must be rebuilt.
    var onFormatChange: (@Sendable () -> Void)?
    let control: TapControl
    let renderState: RenderState

    private(set) var tapID: AudioObjectID = .unknown
    private(set) var aggregateID: AudioDeviceID = .unknown
    private var ioProcID: AudioDeviceIOProcID?
    private let ioQueue: DispatchQueue
    private(set) var isRunning = false
    private let tapUUID = UUID()
    private var formatListener: PropertyListener?

    /// - Parameters:
    ///   - fadeIn: ramp in over ~25 ms (used when cross-fading from another processing tap).
    ///   - initialGain: gain applied to the very first buffer (1 when taking over from the
    ///     untouched app, so there's no dip).
    init(target: TapTarget,
         mode: Mode = .process,
         outputDeviceUID: String,
         filtersByDevice: Bool = false,
         control: TapControl,
         fadeIn: Bool,
         initialGain: Float = 1,
         label: String) {
        self.target = target
        self.mode = mode
        self.outputDeviceUID = outputDeviceUID
        self.filtersByDevice = filtersByDevice
        self.control = control
        self.renderState = RenderState(startFadedIn: !fadeIn, initialGain: initialGain, meterOnly: mode == .meter)
        self.ioQueue = DispatchQueue(label: "mixdocs.io.\(label)", qos: .userInteractive)
    }

    deinit { invalidate() }

    func start() throws {
        guard !isRunning else { return }
        do {
            try createTap()
            if let format = tapFormat, format.mChannelsPerFrame > 0 {
                renderState.tapChannels.store(format.mChannelsPerFrame, ordering: .relaxed)
            }
            try createAggregate()
            try startIO()
            let initial = tapFormat
            formatListener = try? PropertyListener(
                object: tapID, address: AudioObjectPropertyAddress(kAudioTapPropertyFormat)
            ) { [weak self] in
                // Only a real change of rate / channel count requires a rebuild.
                guard let self, let now = self.tapFormat else { return }
                if now.mSampleRate != initial?.mSampleRate || now.mChannelsPerFrame != initial?.mChannelsPerFrame {
                    self.onFormatChange?()
                }
            }
            isRunning = true
        } catch {
            invalidate()
            throw error
        }
    }

    /// Ramp output to silence and wait for the ramp to finish.
    func fadeOut(duration: TimeInterval = 0.05) async {
        renderState.setFade(0)
        try? await Task.sleep(for: .seconds(duration))
    }

    func invalidate() {
        formatListener?.cancel()
        formatListener = nil
        if aggregateID.isValid {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        ioProcID = nil
        aggregateID = .unknown
        if tapID.isValid {
            AudioHardwareDestroyProcessTap(tapID)
        }
        tapID = .unknown
        isRunning = false
    }

    // MARK: - Setup

    private func createTap() throws {
        let description = CATapDescription(stereoMixdownOfProcesses: target.processObjects)
        if !target.bundleIDs.isEmpty {
            description.bundleIDs = target.bundleIDs
            description.isProcessRestoreEnabled = true
        }
        if filtersByDevice {
            description.deviceUID = outputDeviceUID
        }
        description.uuid = tapUUID
        description.name = "Mixdocs tap"
        description.isPrivate = true
        description.muteBehavior = mode == .process ? .mutedWhenTapped : .unmuted

        var id = AudioObjectID.unknown
        try check(AudioHardwareCreateProcessTap(description, &id), "AudioHardwareCreateProcessTap")
        tapID = id
        log.debug("Created \(String(describing: self.mode)) tap \(id) for \(self.target.bundleIDs) \(self.target.processObjects)")
    }

    private func createAggregate() throws {
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Mixdocs-\(tapUUID.uuidString.prefix(8))",
            kAudioAggregateDeviceUIDKey: "io.github.bbrokersha.mixdocs.aggregate.\(tapUUID.uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputDeviceUID]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                ]
            ],
        ]
        var id = AudioDeviceID.unknown
        try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &id),
                  "AudioHardwareCreateAggregateDevice")
        aggregateID = id
    }

    private func startIO() throws {
        let control = self.control
        let state = self.renderState
        var procID: AudioDeviceIOProcID?
        let block: AudioDeviceIOBlock = { _, inInputData, _, outOutputData, _ in
            GainProcessor.render(input: inInputData, output: outOutputData, control: control, state: state)
        }
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue, block),
                  "AudioDeviceCreateIOProcIDWithBlock")
        ioProcID = procID
        try check(AudioDeviceStart(aggregateID, procID), "AudioDeviceStart")
    }

    /// Format the tap delivers.
    var tapFormat: AudioStreamBasicDescription? {
        guard tapID.isValid else { return nil }
        return try? tapID.read(AudioObjectPropertyAddress(kAudioTapPropertyFormat), default: AudioStreamBasicDescription())
    }
}
