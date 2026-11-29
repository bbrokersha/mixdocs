import CoreAudio
import Foundation
import Observation
import OSLog

private let log = Logger(subsystem: "io.github.bbrokersha.Mixdocs", category: "Devices")

struct OutputDevice: Identifiable, Hashable, Sendable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32

    var symbolName: String {
        let lower = name.lowercased()
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return lower.contains("headphone") ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            if lower.contains("airpods max") { return "airpodsmax" }
            if lower.contains("airpods pro") { return "airpodspro" }
            if lower.contains("airpods") { return "airpods" }
            if lower.contains("beats") { return "beats.headphones" }
            return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "waveform"
        case kAudioDeviceTransportTypeUSB:
            return (lower.contains("headset") || lower.contains("arctis") || lower.contains("headphone"))
                ? "headphones" : "hifispeaker"
        default: return "speaker.wave.2"
        }
    }
}

/// Output devices, the default output, and the master (system) volume of the default output.
@MainActor
@Observable
final class OutputDeviceManager {
    private(set) var devices: [OutputDevice] = []
    private(set) var current: OutputDevice?
    private(set) var masterVolume: Float = 1
    private(set) var masterMuted = false
    private(set) var hasVolumeControl = false

    @ObservationIgnored private var listeners: [PropertyListener] = []
    @ObservationIgnored private var deviceListeners: [PropertyListener] = []

    init() {
        let reload: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.reload() } }
        listeners = [
            try? PropertyListener(object: .system, address: AudioObjectPropertyAddress(kAudioHardwarePropertyDevices), handler: reload),
            try? PropertyListener(object: .system, address: AudioObjectPropertyAddress(kAudioHardwarePropertyDefaultOutputDevice), handler: reload),
        ].compactMap { $0 }
        reload()
    }

    func reload() {
        let ids = (try? AudioObjectID.system.readArray(AudioObjectPropertyAddress(kAudioHardwarePropertyDevices),
                                                       of: AudioDeviceID.self)) ?? []
        devices = ids.compactMap(Self.makeOutputDevice).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let defaultID = (try? CoreAudioSystem.defaultOutputDevice()) ?? .unknown
        let newCurrent = devices.first { $0.id == defaultID }
        if newCurrent?.id != current?.id {
            current = newCurrent
            observeCurrentDevice()
        }
        readVolume()
    }

    func select(_ device: OutputDevice) {
        do { try CoreAudioSystem.setDefaultOutputDevice(device.id) } catch {
            log.error("Select device failed: \(String(describing: error))")
        }
    }

    // MARK: - Master volume

    func setMasterVolume(_ value: Float) {
        guard let id = current?.id else { return }
        let v = min(max(value, 0), 1)
        masterVolume = v
        let main = AudioObjectPropertyAddress(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain)
        if id.isSettable(main) {
            try? id.write(main, value: Float32(v))
        } else {
            for channel in Self.stereoChannels(id) {
                let addr = AudioObjectPropertyAddress(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, channel)
                if id.isSettable(addr) { try? id.write(addr, value: Float32(v)) }
            }
        }
        if masterMuted && v > 0 { setMasterMuted(false) }
    }

    func setMasterMuted(_ muted: Bool) {
        guard let id = current?.id else { return }
        let addr = AudioObjectPropertyAddress(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain)
        guard id.isSettable(addr) else { return }
        masterMuted = muted
        try? id.write(addr, value: UInt32(muted ? 1 : 0))
    }

    private func readVolume() {
        guard let id = current?.id else { hasVolumeControl = false; return }
        let main = AudioObjectPropertyAddress(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain)
        if id.hasProperty(main), let v = try? id.read(main, default: Float32(1)) {
            masterVolume = v
            hasVolumeControl = id.isSettable(main)
        } else {
            let values = Self.stereoChannels(id).compactMap { ch -> Float32? in
                let a = AudioObjectPropertyAddress(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, ch)
                return id.hasProperty(a) ? try? id.read(a, default: Float32(1)) : nil
            }
            hasVolumeControl = !values.isEmpty
            if !values.isEmpty { masterVolume = values.reduce(0, +) / Float(values.count) }
        }
        let muteAddr = AudioObjectPropertyAddress(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain)
        masterMuted = id.hasProperty(muteAddr) && ((try? id.read(muteAddr, default: UInt32(0))) ?? 0) != 0
    }

    private func observeCurrentDevice() {
        deviceListeners.removeAll()
        guard let id = current?.id else { return }
        let refresh: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.readVolume() } }
        var elements = [kAudioObjectPropertyElementMain]
        elements += Self.stereoChannels(id)
        for element in elements {
            for selector in [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute] {
                let addr = AudioObjectPropertyAddress(selector, kAudioDevicePropertyScopeOutput, element)
                if id.hasProperty(addr), let l = try? PropertyListener(object: id, address: addr, handler: refresh) {
                    deviceListeners.append(l)
                }
            }
        }
    }

    // MARK: - Device enumeration

    private static func makeOutputDevice(_ id: AudioDeviceID) -> OutputDevice? {
        guard outputChannelCount(id) > 0, let uid = try? CoreAudioSystem.deviceUID(id) else { return nil }
        if uid.hasPrefix("io.github.bbrokersha.mixdocs.") { return nil } // our own aggregates
        let transport = (try? id.read(AudioObjectPropertyAddress(kAudioDevicePropertyTransportType), default: UInt32(0))) ?? 0
        // Hide other apps' private/hidden aggregates (e.g. CADefaultDeviceAggregate).
        if transport == kAudioDeviceTransportTypeAggregate, uid.hasPrefix("CADefaultDeviceAggregate") { return nil }
        return OutputDevice(id: id, uid: uid, name: CoreAudioSystem.deviceName(id), transport: transport)
    }

    nonisolated static func outputChannelCount(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func stereoChannels(_ id: AudioDeviceID) -> [AudioObjectPropertyElement] {
        let addr = AudioObjectPropertyAddress(kAudioDevicePropertyPreferredChannelsForStereo, kAudioDevicePropertyScopeOutput)
        var pair: (UInt32, UInt32) = (1, 2)
        var address = addr
        var size = UInt32(MemoryLayout<(UInt32, UInt32)>.size)
        if AudioObjectGetPropertyData(id, &address, 0, nil, &size, &pair) != noErr { pair = (1, 2) }
        return [pair.0, pair.1]
    }
}
