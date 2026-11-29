import AppKit
import Darwin

/// The user-facing app a process belongs to.
struct AppIdentity: Hashable, Sendable {
    /// Stable key: bundle ID of the parent app, or `path:<executable>` for bundle-less tools.
    let id: String
    let bundleID: String?
    let name: String
    let bundleURL: URL?
}

/// Maps audio processes (incl. helpers: Chrome, Discord, Electron, WebKit, …) to their parent app.
///
/// Resolution order:
/// 1. The process' own executable lives inside an `.app` → use the *outermost* `.app`
///    (`Google Chrome.app/Contents/Frameworks/…/Google Chrome Helper.app` → Google Chrome).
/// 2. Otherwise use the "responsible" process (XPC services such as WebKit's WebContent are
///    attributed to Safari / the embedding app) and repeat step 1 for it.
/// 3. Otherwise fall back to a running app whose bundle ID is a prefix of the process' bundle ID
///    (`com.foo.App.helper` → `com.foo.App`), then to the executable name.
@MainActor
final class AppGrouping {
    private var cache: [pid_t: AppIdentity] = [:]

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private let responsibleFn: ResponsibleFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()

    func identity(for process: AudioProcessInfo) -> AppIdentity {
        if let cached = cache[process.pid] { return cached }
        let identity = resolve(process)
        cache[process.pid] = identity
        return identity
    }

    /// Drop cache entries for processes that no longer exist.
    func prune(keeping pids: Set<pid_t>) {
        cache = cache.filter { pids.contains($0.key) }
    }

    private func resolve(_ process: AudioProcessInfo) -> AppIdentity {
        let ownPath = Self.executablePath(process.pid)

        if let ownPath, let app = Self.outermostApp(in: ownPath), let identity = Self.identity(appURL: app) {
            return identity
        }
        if let responsibleFn {
            let rpid = responsibleFn(process.pid)
            if rpid > 0, rpid != process.pid, let rpath = Self.executablePath(rpid),
               let app = Self.outermostApp(in: rpath), let identity = Self.identity(appURL: app) {
                return identity
            }
        }
        if !process.bundleID.isEmpty {
            let candidates = NSWorkspace.shared.runningApplications.compactMap { app -> (String, URL)? in
                guard let id = app.bundleIdentifier, let url = app.bundleURL else { return nil }
                return (id, url)
            }
            if let match = candidates
                .filter({ process.bundleID == $0.0 || process.bundleID.hasPrefix($0.0 + ".") })
                .max(by: { $0.0.count < $1.0.count }),
               let identity = Self.identity(appURL: match.1) {
                return identity
            }
        }
        let name = ownPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "pid \(process.pid)"
        let id = process.bundleID.isEmpty ? "path:\(ownPath ?? name)" : process.bundleID
        return AppIdentity(id: id, bundleID: process.bundleID.isEmpty ? nil : process.bundleID, name: name, bundleURL: nil)
    }

    // MARK: - Helpers

    static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let bytes = buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func outermostApp(in path: String) -> URL? {
        var components: [String] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            components.append(String(component))
            if component.hasSuffix(".app") {
                return URL(fileURLWithPath: "/" + components.joined(separator: "/"), isDirectory: true)
            }
        }
        return nil
    }

    static func identity(appURL: URL) -> AppIdentity? {
        guard let bundle = Bundle(url: appURL) else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? FileManager.default.displayName(atPath: appURL.path).replacingOccurrences(of: ".app", with: "")
        let bundleID = bundle.bundleIdentifier
        return AppIdentity(id: bundleID ?? "path:\(appURL.path)", bundleID: bundleID, name: name, bundleURL: appURL)
    }

    static func icon(for identity: AppIdentity) -> NSImage {
        if let url = identity.bundleURL {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .unixExecutable)
    }
}
