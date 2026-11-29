import AppKit
import CoreAudio
import Observation
import OSLog

private let log = Logger(subsystem: "io.github.bbrokersha.Mixdocs", category: "AppState")

/// Root state: glues process monitoring, grouping, persistence and the tap engine together.
@MainActor
@Observable
final class AppState {
    let permission = AudioPermission()
    let devices = OutputDeviceManager()

    /// Apps shown in the mixer (playing now or a moment ago), sorted by name.
    private(set) var apps: [AudioApp] = []
    private(set) var lastError: String?

    /// Show volume above 100% (up to 200%).
    var allowBoost: Bool {
        didSet {
            UserDefaults.standard.set(allowBoost, forKey: Keys.allowBoost)
            if !allowBoost { for app in known.values where app.volume > 1 { setVolume(app, 1) } }
        }
    }

    var themeID: String {
        didSet { UserDefaults.standard.set(themeID, forKey: Keys.theme) }
    }

    /// Show the Master (system volume) row at the top of the mixer.
    var showMaster: Bool {
        didSet { UserDefaults.standard.set(showMaster, forKey: Keys.showMaster) }
    }

    /// Mouse button that toggles the mixer (global), plus a required modifier.
    var mouseTrigger: MouseTrigger {
        didSet {
            UserDefaults.standard.set(mouseTrigger.rawValue, forKey: Keys.mouseTrigger)
            mouseMonitor.update(trigger: mouseTrigger, modifier: mouseModifier)
        }
    }

    var mouseModifier: MouseTriggerModifier {
        didSet {
            UserDefaults.standard.set(mouseModifier.rawValue, forKey: Keys.mouseModifier)
            mouseMonitor.update(trigger: mouseTrigger, modifier: mouseModifier)
        }
    }

    var theme: Theme { Theme.named(themeID) }

    var maxVolume: Float { allowBoost ? 2 : 1 }

    /// Whether the menu bar window is shown (bound to the MenuBarExtra via MenuBarExtraAccess).
    var isMixerPresented = false

    /// Set by the mixer window; enables VU metering.
    var isMixerVisible = false {
        didSet {
            guard isMixerVisible != oldValue else { return }
            if isMixerVisible { permission.refresh() }
            monitor.pollInterval = isMixerVisible ? .milliseconds(500) : .seconds(3)
            updateEngineMode()
            refresh()
        }
    }

    /// Whether taps may be created (permission granted, or not queryable — then the system prompts).
    var canProcess: Bool { !isPassive && (permission.status == .authorized || !permission.canQuery) }

    /// A passive state never creates taps (used while a debug self-test drives the audio engine
    /// itself, so the user's saved per-app volumes don't interfere with measurements).
    @ObservationIgnored let isPassive: Bool

    @ObservationIgnored private let monitor = AudioProcessMonitor()
    @ObservationIgnored private let engine = TapEngine()
    @ObservationIgnored private let store = AppVolumeStore()
    @ObservationIgnored private let grouping = AppGrouping()
    @ObservationIgnored private let mouseMonitor = MouseTriggerMonitor()
    @ObservationIgnored private var known: [String: AudioApp] = [:]
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var lingerTask: Task<Void, Never>?
    @ObservationIgnored private let ownBundleID = Bundle.main.bundleIdentifier ?? ""

    /// How long an app stays in the list after it stops playing.
    private let linger: TimeInterval = 4

    private enum Keys {
        static let allowBoost = "allowBoost"
        static let theme = "theme"
        static let showMaster = "showMaster"
        static let mouseTrigger = "mouseTrigger"
        static let mouseModifier = "mouseModifier"
    }

    init(passive: Bool = false) {
        isPassive = passive
        let defaults = UserDefaults.standard
        allowBoost = defaults.bool(forKey: Keys.allowBoost)
        themeID = defaults.string(forKey: Keys.theme) ?? Theme.glass.id
        showMaster = defaults.object(forKey: Keys.showMaster) == nil ? true : defaults.bool(forKey: Keys.showMaster)
        mouseTrigger = MouseTrigger(rawValue: defaults.integer(forKey: Keys.mouseTrigger)) ?? .none
        mouseModifier = MouseTriggerModifier(rawValue: defaults.integer(forKey: Keys.mouseModifier)) ?? .none
        mouseMonitor.update(trigger: mouseTrigger, modifier: mouseModifier)

        monitor.onChange = { [weak self] in self?.refresh() }
        engine.onError = { [weak self] error in
            guard let self else { return }
            self.lastError = String(describing: error)
            self.permission.refresh()
        }
        engine.onDefaultDeviceChange = { [weak self] in
            // Apps following the default device switch over a moment later; look quickly.
            self?.monitor.burstPoll()
        }
        engine.onTapStarted = { [weak self] in
            guard let self else { return }
            self.lastError = nil
            // A tap starting means the system granted access (relevant when TCC isn't queryable).
            if self.permission.status != .authorized { self.permission.refresh() }
        }
        refresh()
    }

    #if DEBUG
    var debugMonitor: String {
        "processes=\(monitor.processes.count) playing=\(monitor.playing.map { "\($0.bundleID)/\($0.pid)" })"
    }
    #endif

    // MARK: - Intents

    func setVolume(_ app: AudioApp, _ volume: Float) {
        let v = min(max(volume, 0), maxVolume)
        app.volume = v
        if app.muted && v > 0 { app.muted = false }
        persistAndApply(app)
    }

    func toggleMute(_ app: AudioApp) {
        app.muted.toggle()
        persistAndApply(app)
    }

    func requestPermission() {
        Task {
            await permission.request()
            updateEngineMode()
            refresh()
        }
    }

    // MARK: - Sync

    private func persistAndApply(_ app: AudioApp) {
        store.set(.init(volume: app.volume, muted: app.muted), for: app.id)
        applyToEngine(app)
    }

    private func applyToEngine(_ app: AudioApp) {
        guard canProcess else { return }
        engine.update(key: app.id, target: app.target, deviceUIDs: app.outputDeviceUIDs,
                      isPlaying: app.isPlaying, volume: min(app.volume, maxVolume), muted: app.muted)
    }

    private func updateEngineMode() {
        engine.isMetering = isMixerVisible && canProcess
        if isMixerVisible {
            startMeterLoop()
        } else {
            meterTask?.cancel()
            meterTask = nil
            for app in known.values { app.level = 0 }
        }
    }

    /// Rebuild app groups from the current Core Audio process list.
    func refresh() {
        struct Group {
            var identity: AppIdentity
            var processes: [AudioProcessInfo] = []
            var playing = false
        }
        let processes = monitor.processes
        var groups: [String: Group] = [:]
        for process in processes {
            let identity = grouping.identity(for: process)
            guard identity.id != ownBundleID else { continue }
            groups[identity.id, default: Group(identity: identity)].processes.append(process)
            if process.isRunningOutput { groups[identity.id]?.playing = true }
        }
        grouping.prune(keeping: Set(processes.map(\.pid)))

        // A bundle ID shared by several apps (e.g. un-rebranded Electron helpers) must not be
        // tapped by bundle ID, or one app's slider would affect the other.
        var bundleOwners: [String: Set<String>] = [:]
        for (key, group) in groups {
            for p in group.processes where !p.bundleID.isEmpty { bundleOwners[p.bundleID, default: []].insert(key) }
        }

        let now = Date()
        for (key, group) in groups {
            let app: AudioApp
            if let existing = known[key] {
                app = existing
            } else {
                let saved = store.setting(for: key)
                app = AudioApp(identity: group.identity, volume: min(saved.volume, maxVolume), muted: saved.muted)
                known[key] = app
            }
            var bundleIDs: [String] = []
            var objects: [AudioObjectID] = []
            for p in group.processes {
                if !p.bundleID.isEmpty, bundleOwners[p.bundleID]?.count == 1 {
                    bundleIDs.append(p.bundleID)
                } else {
                    objects.append(p.objectID)
                }
            }
            app.target = TapTarget(bundleIDs: bundleIDs, processObjects: objects)
            // Where the app plays: devices of its playing processes (or of any process, while idle).
            let playingDevices = group.processes.filter(\.isRunningOutput).flatMap(\.outputDevices)
            let devices = playingDevices.isEmpty ? group.processes.flatMap(\.outputDevices) : playingDevices
            app.outputDeviceUIDs = Array(Set(devices)).compactMap { try? CoreAudioSystem.deviceUID($0) }.sorted()
            if app.isPlaying != group.playing { app.isPlaying = group.playing }
            if group.playing { app.lastActive = now }
            applyToEngine(app)
        }

        // Apps whose processes are all gone.
        for key in known.keys where groups[key] == nil {
            engine.remove(key: key)
            known.removeValue(forKey: key)
        }

        let visible = known.values
            .filter { $0.isPlaying || now.timeIntervalSince($0.lastActive) < linger }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if visible.map(\.id) != apps.map(\.id) { apps = visible }

        scheduleLingerRefresh(now: now)
    }

    private func scheduleLingerRefresh(now: Date) {
        lingerTask?.cancel()
        let pending = known.values.filter { !$0.isPlaying && now.timeIntervalSince($0.lastActive) < linger }
        guard let soonest = pending.map({ linger - now.timeIntervalSince($0.lastActive) }).min() else { return }
        lingerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(soonest + 0.05))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func startMeterLoop() {
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                for app in self.apps {
                    let peak = self.engine.control(for: app.id).takePeak()
                    var level = max(peak, app.level * 0.8)
                    if level < 0.001 { level = 0 }
                    if abs(level - app.level) > 0.001 { app.level = level }
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }
}
