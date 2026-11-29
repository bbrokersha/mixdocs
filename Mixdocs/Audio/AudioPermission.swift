import AppKit
import Foundation
import OSLog

/// Authorization for "System Audio Recording" (TCC service kTCCServiceAudioCapture).
///
/// macOS has no public API to query this permission. Like Apple's own sample code community
/// (e.g. AudioCap), we use the TCC preflight/request SPI when it's available and fall back to
/// "unknown" — in which case the system prompt appears on first tap creation.
@MainActor
@Observable
final class AudioPermission {
    enum Status: Equatable { case unknown, authorized, denied }

    private(set) var status: Status = .unknown

    private static let service = "kTCCServiceAudioCapture" as CFString
    private typealias PreflightFn = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias RequestFn = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    private let preflightFn: PreflightFn?
    private let requestFn: RequestFn?

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
        if let handle, let p = dlsym(handle, "TCCAccessPreflight") {
            preflightFn = unsafeBitCast(p, to: PreflightFn.self)
        } else { preflightFn = nil }
        if let handle, let r = dlsym(handle, "TCCAccessRequest") {
            requestFn = unsafeBitCast(r, to: RequestFn.self)
        } else { requestFn = nil }
        refresh()
    }

    /// Whether the TCC SPI could be loaded (otherwise the status is always `.unknown`).
    var canQuery: Bool { preflightFn != nil }

    func refresh() {
        guard let preflightFn else { status = .unknown; return }
        switch preflightFn(Self.service, nil) {
        case 0: status = .authorized
        case 1: status = .denied
        default: status = .unknown
        }
    }

    /// Shows the system prompt (if not decided yet). Returns whether access was granted.
    @discardableResult
    func request() async -> Bool {
        guard let requestFn else {
            // No SPI: creating a tap will trigger the prompt.
            return true
        }
        let granted = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            requestFn(Self.service, nil) { granted in cont.resume(returning: granted) }
        }
        status = granted ? .authorized : .denied
        return granted
    }

    func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!
        NSWorkspace.shared.open(url)
    }
}
