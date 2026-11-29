#if DEBUG
import AppKit
import CoreAudio
import Foundation

/// `--selftest-routing <out.json> [deviceUID] [secondDeviceUID]`: checks that taps play on the
/// device the app uses (not the default output), survive a sample-rate change of that device, and
/// follow the app when it switches to another device while playing.
@MainActor
enum RoutingSelfTest {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest-routing") else { return false }
        let out = i + 1 < args.count ? args[i + 1] : NSTemporaryDirectory() + "mixdocs-routing.json"
        let preferred = i + 2 < args.count ? args[i + 2] : "BuiltInSpeakerDevice"
        let second = i + 3 < args.count ? args[i + 3] : nil
        Task { @MainActor in
            let report = await run(preferredUID: preferred, secondUID: second)
            let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            FileManager.default.createFile(atPath: out, contents: data)
            exit(0)
        }
        return true
    }

    static func run(preferredUID: String, secondUID: String?) async -> [String: Any] {
        var report: [String: Any] = [:]
        var checks: [String: Bool] = [:] {
            didSet { report["checks"] = checks }
        }

        let permission = AudioPermission()
        if permission.status != .authorized { report["permissionGranted"] = await permission.request() }

        let defaultUID = (try? CoreAudioSystem.deviceUID(CoreAudioSystem.defaultOutputDevice())) ?? ""
        let deviceID = CoreAudioSystem.deviceID(forUID: preferredUID)
        report["defaultDevice"] = defaultUID
        report["testDevice"] = preferredUID
        guard deviceID.isValid, preferredUID != defaultUID else {
            report["error"] = "test device must exist and differ from the default output"; return report
        }
        let originalRate = CoreAudioSystem.nominalSampleRate(deviceID)
        report["originalRate"] = originalRate

        // 1. A separate process playing on the non-default device.
        let player = Process()
        player.executableURL = Bundle.main.executableURL
        player.arguments = ["--play-tone", preferredUID, "0.2"] + (secondUID.map { [$0] } ?? [])
        do { try player.run() } catch { report["error"] = "player: \(error)"; return report }
        defer { player.terminate() }

        var playerObject = AudioObjectID.unknown
        for _ in 0..<80 {
            if let obj = try? CoreAudioSystem.processObject(for: player.processIdentifier), obj.isValid, obj.processIsRunningOutput {
                playerObject = obj; break
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard playerObject.isValid else { report["error"] = "player never started output"; return report }
        let playerDevices = playerObject.processOutputDevices
        report["playerOutputDevices"] = playerDevices.map { CoreAudioSystem.deviceName($0) }
        checks["monitor sees player's own device"] = playerDevices == [deviceID]

        // 2. Engine routes the processed audio to that device.
        let engine = TapEngine()
        var uids = playerDevices.compactMap { try? CoreAudioSystem.deviceUID($0) }
        engine.update(key: "player", target: TapTarget(processObjects: [playerObject]), deviceUIDs: uids,
                      isPlaying: true, volume: 0.5, muted: false)
        defer { engine.stopAll() }
        try? await Task.sleep(for: .milliseconds(700))
        report["tapDevices"] = engine.debugTapDevices(key: "player")
        checks["tap is on the app's device"] = engine.debugTapDevices(key: "player") == [preferredUID]

        let own = (try? CoreAudioSystem.processObject(for: getpid())) ?? .unknown
        let ownDevices = own.processOutputDevices
        report["mixdocsOutputDevices"] = ownDevices.map { CoreAudioSystem.deviceName($0) }
        checks["Mixdocs outputs to the app's device, not the default"] = ownDevices == [deviceID]

        // 3. Levels (expected RMS of a 0.2 sine × gain).
        var meterDevice = preferredUID
        func measure(_ label: String, gain: Float) async -> Double {
            let meter = MeterTap(including: [own], outputDeviceUID: meterDevice)
            guard (try? meter.start()) != nil else { return -1 }
            defer { meter.invalidate() }
            engine.update(key: "player", target: TapTarget(processObjects: [playerObject]), deviceUIDs: uids,
                          isPlaying: true, volume: gain, muted: false)
            try? await Task.sleep(for: .milliseconds(400))
            let (l, r) = await meter.measure(seconds: 1.0)
            let expected = 0.2 / 2.0.squareRoot() * Double(gain)
            report["rms_\(label)"] = String(format: "L %.4f R %.4f (expected %.4f)", l, r, expected)
            return (l + r) / 2 / expected
        }
        let r1 = await measure("0.50_at_\(Int(originalRate))", gain: 0.5)
        let r2 = await measure("0.25_at_\(Int(originalRate))", gain: 0.25)
        checks["gain correct before rate change"] = abs(r1 - 1) < 0.03 && abs(r2 - 1) < 0.03

        // 4. Sample-rate change of the device.
        let newRate: Float64 = originalRate == 44_100 ? 48_000 : 44_100
        let rebuildsBefore = engine.debugDeviceRebuilds
        let tapsBefore = engine.debugTapIdentity(key: "player")
        defer {
            try? deviceID.write(AudioObjectPropertyAddress(kAudioDevicePropertyNominalSampleRate), value: originalRate)
        }
        do {
            try deviceID.write(AudioObjectPropertyAddress(kAudioDevicePropertyNominalSampleRate), value: newRate)
        } catch { report["error"] = "set rate: \(error)"; return report }
        try? await Task.sleep(for: .seconds(1.5))
        report["rateAfterChange"] = CoreAudioSystem.nominalSampleRate(deviceID)
        report["playerStillPlaying"] = playerObject.processIsRunningOutput
        report["rebuilds"] = engine.debugDeviceRebuilds - rebuildsBefore
        checks["tap rebuilt after rate change"] = engine.debugDeviceRebuilds > rebuildsBefore
            && engine.debugTapIdentity(key: "player") != tapsBefore
            && engine.debugTapDevices(key: "player") == [preferredUID]
        let r3 = await measure("0.50_at_\(Int(newRate))", gain: 0.5)
        checks["gain correct after rate change"] = abs(r3 - 1) < 0.03

        // 5. Restore and check again.
        try? deviceID.write(AudioObjectPropertyAddress(kAudioDevicePropertyNominalSampleRate), value: originalRate)
        try? await Task.sleep(for: .seconds(1.5))
        report["rateRestored"] = CoreAudioSystem.nominalSampleRate(deviceID)
        let r4 = await measure("0.50_restored", gain: 0.5)
        checks["gain correct after restoring rate"] = abs(r4 - 1) < 0.03
        checks["rate restored"] = CoreAudioSystem.nominalSampleRate(deviceID) == originalRate

        // 6. The app switches device while playing → the monitor notices, the tap follows.
        if let secondUID, CoreAudioSystem.deviceID(forUID: secondUID).isValid {
            let secondID = CoreAudioSystem.deviceID(forUID: secondUID)
            let monitor = AudioProcessMonitor()
            monitor.pollInterval = .milliseconds(500)
            kill(player.processIdentifier, SIGUSR1)
            var seen: [AudioDeviceID] = []
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(100))
                seen = monitor.processes.first { $0.objectID == playerObject }?.outputDevices ?? []
                if seen == [secondID] { break }
            }
            report["playerDevicesAfterSwitch"] = seen.map { CoreAudioSystem.deviceName($0) }
            checks["monitor notices the app switched device"] = seen == [secondID]
            uids = seen.compactMap { try? CoreAudioSystem.deviceUID($0) }
            meterDevice = secondUID
            engine.update(key: "player", target: TapTarget(processObjects: [playerObject]), deviceUIDs: uids,
                          isPlaying: true, volume: 0.5, muted: false)
            try? await Task.sleep(for: .milliseconds(700))
            report["tapDevicesAfterSwitch"] = engine.debugTapDevices(key: "player")
            checks["tap moved to the new device"] = engine.debugTapDevices(key: "player") == [secondUID]
            let ownNow = own.processOutputDevices
            report["mixdocsOutputDevicesAfterSwitch"] = ownNow.map { CoreAudioSystem.deviceName($0) }
            checks["Mixdocs output moved with the app"] = ownNow == [secondID]
            let r5 = await measure("0.50_after_switch", gain: 0.5)
            checks["gain correct after device switch"] = abs(r5 - 1) < 0.03
        }
        return report
    }
}
#endif
