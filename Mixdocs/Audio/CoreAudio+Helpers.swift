import CoreAudio
import Foundation

/// Error thrown by thin Core Audio wrappers.
struct CoreAudioError: Error, CustomStringConvertible {
    let status: OSStatus
    let context: String

    var description: String {
        "\(context) failed: \(status) (\(Self.fourCC(status)))"
    }

    static func fourCC(_ status: OSStatus) -> String {
        let n = UInt32(bitPattern: status)
        let bytes = [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
        if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) {
            return String(decoding: bytes, as: UTF8.self)
        }
        return "\(status)"
    }
}

@inline(__always)
func check(_ status: OSStatus, _ context: @autoclosure () -> String) throws {
    guard status == noErr else { throw CoreAudioError(status: status, context: context()) }
}

extension AudioObjectPropertyAddress {
    init(_ selector: AudioObjectPropertySelector,
         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
         _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) {
        self.init(mSelector: selector, mScope: scope, mElement: element)
    }
}

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let unknown = AudioObjectID(kAudioObjectUnknown)

    var isValid: Bool { self != .unknown }

    func hasProperty(_ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        return AudioObjectHasProperty(self, &address)
    }

    /// Reads a fixed-size POD property.
    func read<T: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, default value: T) throws -> T {
        var address = address
        var size = UInt32(MemoryLayout<T>.size)
        var result = value
        try check(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &result),
                  "Get \(CoreAudioError.fourCC(OSStatus(bitPattern: address.mSelector))) on \(self)")
        return result
    }

    /// Reads a variable-length array property.
    func readArray<T>(_ address: AudioObjectPropertyAddress, of _: T.Type) throws -> [T] {
        var address = address
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size), "GetSize on \(self)")
        let count = Int(size) / MemoryLayout<T>.stride
        guard count > 0 else { return [] }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { buffer.deallocate() }
        try check(AudioObjectGetPropertyData(self, &address, 0, nil, &size, buffer), "GetArray on \(self)")
        let typed = buffer.bindMemory(to: T.self, capacity: count)
        return Array(UnsafeBufferPointer(start: typed, count: Int(size) / MemoryLayout<T>.stride))
    }

    func readString(_ address: AudioObjectPropertyAddress) throws -> String {
        var address = address
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        try check(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value), "GetString on \(self)")
        return value?.takeRetainedValue() as String? ?? ""
    }

    func write<T: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, value: T) throws {
        var address = address
        var value = value
        try check(AudioObjectSetPropertyData(self, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value),
                  "Set on \(self)")
    }

    func isSettable(_ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(self, &address, &settable) == noErr && settable.boolValue
    }
}

// MARK: - System-level queries

enum CoreAudioSystem {
    static func defaultOutputDevice() throws -> AudioDeviceID {
        try AudioObjectID.system.read(AudioObjectPropertyAddress(kAudioHardwarePropertyDefaultOutputDevice),
                                      default: AudioDeviceID.unknown)
    }

    static func setDefaultOutputDevice(_ id: AudioDeviceID) throws {
        try AudioObjectID.system.write(AudioObjectPropertyAddress(kAudioHardwarePropertyDefaultOutputDevice), value: id)
    }

    static func deviceUID(_ id: AudioDeviceID) throws -> String {
        try id.readString(AudioObjectPropertyAddress(kAudioDevicePropertyDeviceUID))
    }

    static func deviceName(_ id: AudioDeviceID) -> String {
        (try? id.readString(AudioObjectPropertyAddress(kAudioObjectPropertyName))) ?? "Unknown device"
    }

    /// Device ID for a UID, or `.unknown` if no such device exists (anymore).
    static func deviceID(forUID uid: String) -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(kAudioHardwarePropertyTranslateUIDToDevice)
        var cfUID = uid as CFString
        var result = AudioDeviceID.unknown
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &cfUID) { ptr in
            AudioObjectGetPropertyData(.system, &address, UInt32(MemoryLayout<CFString>.size), ptr, &size, &result)
        }
        return status == noErr ? result : .unknown
    }

    static func isAlive(_ id: AudioDeviceID) -> Bool {
        guard id.isValid else { return false }
        return ((try? id.read(AudioObjectPropertyAddress(kAudioDevicePropertyDeviceIsAlive), default: UInt32(0))) ?? 0) != 0
    }

    static func nominalSampleRate(_ id: AudioDeviceID) -> Float64 {
        (try? id.read(AudioObjectPropertyAddress(kAudioDevicePropertyNominalSampleRate), default: Float64(0))) ?? 0
    }

    static func processObjects() throws -> [AudioObjectID] {
        try AudioObjectID.system.readArray(AudioObjectPropertyAddress(kAudioHardwarePropertyProcessObjectList),
                                           of: AudioObjectID.self)
    }

    static func processObject(for pid: pid_t) throws -> AudioObjectID {
        var address = AudioObjectPropertyAddress(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid
        var result = AudioObjectID.unknown
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(.system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &result),
                  "TranslatePIDToProcessObject(\(pid))")
        return result
    }
}

// MARK: - Process object properties

extension AudioObjectID {
    var processPID: pid_t {
        (try? read(AudioObjectPropertyAddress(kAudioProcessPropertyPID), default: pid_t(-1))) ?? -1
    }

    var processBundleID: String {
        (try? readString(AudioObjectPropertyAddress(kAudioProcessPropertyBundleID))) ?? ""
    }

    /// Devices the process currently uses for output (the physical devices, sorted).
    var processOutputDevices: [AudioDeviceID] {
        let address = AudioObjectPropertyAddress(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)
        return ((try? readArray(address, of: AudioDeviceID.self)) ?? []).filter { $0.isValid }.sorted()
    }

    var processIsRunningOutput: Bool {
        ((try? read(AudioObjectPropertyAddress(kAudioProcessPropertyIsRunningOutput), default: UInt32(0))) ?? 0) != 0
    }
}

// MARK: - Property listeners

/// Owns a block-based Core Audio property listener and removes it on deinit / `cancel()`.
final class PropertyListener: @unchecked Sendable {
    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let queue: DispatchQueue
    private let block: AudioObjectPropertyListenerBlock
    private var active = false

    init(object: AudioObjectID,
         address: AudioObjectPropertyAddress,
         queue: DispatchQueue = .main,
         handler: @escaping @Sendable () -> Void) throws {
        self.object = object
        self.address = address
        self.queue = queue
        self.block = { _, _ in handler() }
        try check(AudioObjectAddPropertyListenerBlock(object, &self.address, queue, block), "AddPropertyListener")
        active = true
    }

    func cancel() {
        guard active else { return }
        active = false
        AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
    }

    deinit { cancel() }
}
