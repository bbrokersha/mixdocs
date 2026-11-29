#if DEBUG
import AppKit
import CoreAudio
import Foundation
import Synchronization

/// End-to-end check of the audio engine, run with `--selftest <output.json>`.
///
/// Plays a sine tone with `afplay`, routes it through a `ProcessTap` and measures what Mixdocs
/// actually sends to the output device with a second, independent tap on Mixdocs's own process.
/// Compares RMS at several gain settings against the theoretical value (0.3 / √2 ≈ 0.212).
@MainActor
enum SelfTest {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest") else { return false }
        let out = i + 1 < args.count ? args[i + 1] : NSTemporaryDirectory() + "mixdocs-selftest.json"
        Task { @MainActor in
            let result = await run()
            let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            FileManager.default.createFile(atPath: out, contents: data)
            exit(0)
        }
        return true
    }

    static func run() async -> [String: Any] {
        var report: [String: Any] = [:]
        let permission = AudioPermission()
        report["permissionBefore"] = "\(permission.status)"
        if permission.status != .authorized {
            report["permissionGranted"] = await permission.request()
        }

        // 1. Tone file.
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mixdocs-tone.wav")
        writeSine(to: url, seconds: 14, amplitude: 0.3, frequency: 440)

        // 2. Play it.
        let player = Process()
        player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        player.arguments = [url.path]
        do { try player.run() } catch {
            report["error"] = "afplay: \(error)"; return report
        }
        defer { player.terminate() }

        // 3. Find its process object once it starts output.
        var afplayObject = AudioObjectID.unknown
        for _ in 0..<60 {
            if let obj = try? CoreAudioSystem.processObject(for: player.processIdentifier),
               obj.isValid, obj.processIsRunningOutput {
                afplayObject = obj; break
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard afplayObject.isValid else { report["error"] = "afplay process object not found"; return report }
        report["afplayObject"] = afplayObject

        guard let deviceID = try? CoreAudioSystem.defaultOutputDevice(),
              let uid = try? CoreAudioSystem.deviceUID(deviceID) else {
            report["error"] = "no output device"; return report
        }
        report["outputDevice"] = CoreAudioSystem.deviceName(deviceID)

        // 4. Measurement tap: only Mixdocs's own output. The own process object exists once we do IO,
        //    so start a silent IOProc-less probe by creating the meter after the engine tap below.
        report["otherPlayingProcesses"] = ((try? CoreAudioSystem.processObjects()) ?? [])
            .filter { $0.processIsRunningOutput }.map { "\($0.processBundleID) (pid \($0.processPID))" }
        // 5. Engine tap on afplay.
        let control = TapControl(volume: 1, muted: false)
        let tap = ProcessTap(target: TapTarget(processObjects: [afplayObject]), outputDeviceUID: uid,
                             control: control, fadeIn: false, label: "selftest")
        do { try tap.start() } catch { report["error"] = "tap: \(error)"; return report }
        defer { tap.invalidate() }
        try? await Task.sleep(for: .milliseconds(300))
        guard let ownObject = try? CoreAudioSystem.processObject(for: getpid()), ownObject.isValid else {
            report["error"] = "own process object not found"; return report
        }
        let meter = MeterTap(including: [ownObject], outputDeviceUID: uid)
        do { try meter.start() } catch { report["error"] = "meter: \(error)"; return report }
        defer { meter.invalidate() }
        if let f = tap.tapFormat {
            report["tapFormat"] = "\(f.mSampleRate) Hz, \(f.mChannelsPerFrame) ch, flags \(f.mFormatFlags)"
        }

        var levels: [String: Double] = [:]
        var perChannel: [String: String] = [:]
        let steps: [(String, Float, Bool)] = [
            ("gain_1.00", 1.0, false),
            ("gain_0.50", 0.5, false),
            ("gain_0.25", 0.25, false),
            ("muted", 1.0, true),
            ("gain_2.00", 2.0, false),
        ]
        for (name, volume, muted) in steps {
            control.volume = volume
            control.muted = muted
            try? await Task.sleep(for: .milliseconds(400))
            let (l, r) = await meter.measure(seconds: 1.0)
            levels[name] = (l + r) / 2
            perChannel[name] = String(format: "L %.4f  R %.4f", l, r)
        }
        report["rms"] = levels
        report["rmsPerChannel"] = perChannel
        report["expectedUnityRMS"] = 0.3 / 2.0.squareRoot()

        let ref = levels["gain_1.00"] ?? 0
        if ref > 0 {
            var ratios: [String: String] = [:]
            for (k, v) in levels {
                let db = v > 0 ? 20 * log10(v / ref) : -.infinity
                ratios[k] = String(format: "%.3f (%.1f dB)", v / ref, db)
            }
            report["relativeToUnity"] = ratios
        }
        report["meterPeakFromEngine"] = control.takePeak()
        let rs = tap.renderState
        let chans = [rs.dc0.load(ordering: .relaxed), rs.dc1.load(ordering: .relaxed), rs.dc2.load(ordering: .relaxed), rs.dc3.load(ordering: .relaxed)]
        let peaks = [rs.dp0.load(ordering: .relaxed), rs.dp1.load(ordering: .relaxed), rs.dp2.load(ordering: .relaxed), rs.dp3.load(ordering: .relaxed)].map { Float(bitPattern: $0) }
        report["engineInputBuffers"] = zip(chans, peaks).filter { $0.0 > 0 }.map { "\($0.0) ch, peak \(String(format: "%.3f", $0.1))" }
        return report
    }

    private static func writeSine(to url: URL, seconds: Double, amplitude: Double, frequency: Double) {
        let rate = 48_000, channels = 2
        let frames = Int(seconds * Double(rate))
        var samples = [Int16](repeating: 0, count: frames * channels)
        for i in 0..<frames {
            let v = Int16(amplitude * 32767 * sin(2 * .pi * frequency * Double(i) / Double(rate)))
            samples[i * 2] = v; samples[i * 2 + 1] = v
        }
        var data = Data()
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
        let byteCount = samples.count * 2
        data.append("RIFF".data(using: .ascii)!); put(UInt32(36 + byteCount).littleEndian)
        data.append("WAVEfmt ".data(using: .ascii)!); put(UInt32(16).littleEndian)
        put(UInt16(1).littleEndian); put(UInt16(channels).littleEndian)
        put(UInt32(rate).littleEndian); put(UInt32(rate * channels * 2).littleEndian)
        put(UInt16(channels * 2).littleEndian); put(UInt16(16).littleEndian)
        data.append("data".data(using: .ascii)!); put(UInt32(byteCount).littleEndian)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        try? data.write(to: url)
    }
}

final class Accumulator: Sendable {
    /// Sum of squares for left / right and frame count.
    let m = Mutex<(l: Double, r: Double, frames: Int)>((0, 0, 0))
}

/// Independent, unmuted tap on Mixdocs's own process that accumulates RMS of everything it hears.
final class MeterTap: @unchecked Sendable {
    private let processes: [AudioObjectID]
    private let outputDeviceUID: String
    private var tapID = AudioObjectID.unknown
    private var aggregateID = AudioDeviceID.unknown
    private var procID: AudioDeviceIOProcID?
    private let accum = Accumulator()
    private let uuid = UUID()

    init(including: [AudioObjectID], outputDeviceUID: String) {
        self.processes = including
        self.outputDeviceUID = outputDeviceUID
    }

    func start() throws {
        let desc = CATapDescription(stereoMixdownOfProcesses: processes)
        desc.uuid = uuid
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(desc, &tapID), "meter tap")

        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Mixdocs-meter",
            kAudioAggregateDeviceUIDKey: "io.github.bbrokersha.mixdocs.meter.\(uuid.uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputDeviceUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: uuid.uuidString]],
        ]
        try check(AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggregateID), "meter aggregate")

        let accum = self.accum
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, DispatchQueue(label: "mixdocs.meter")) { _, input, _, output, _ in
            // The tap's buffer is the last one (device input streams come first).
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            var l = 0.0, r = 0.0, frames = 0
            if let buf = list.last(where: { $0.mData != nil && $0.mNumberChannels > 0 }) {
                let p = buf.mData!.assumingMemoryBound(to: Float.self)
                let ch = Int(buf.mNumberChannels)
                frames = Int(buf.mDataByteSize) / (MemoryLayout<Float>.size * ch)
                for f in 0..<frames {
                    let a = Double(p[f * ch]); l += a * a
                    let b = Double(p[f * ch + (ch > 1 ? 1 : 0)]); r += b * b
                }
            }
            for buf in UnsafeMutableAudioBufferListPointer(output) where buf.mData != nil {
                memset(buf.mData!, 0, Int(buf.mDataByteSize))
            }
            accum.m.withLock { $0.l += l; $0.r += r; $0.frames += frames }
        }, "meter ioproc")
        try check(AudioDeviceStart(aggregateID, procID), "meter start")
    }

    /// Returns (left RMS, right RMS).
    func measure(seconds: Double) async -> (Double, Double) {
        accum.m.withLock { $0 = (0, 0, 0) }
        try? await Task.sleep(for: .seconds(seconds))
        let (l, r, n) = accum.m.withLock { $0 }
        guard n > 0 else { return (0, 0) }
        return ((l / Double(n)).squareRoot(), (r / Double(n)).squareRoot())
    }

    func invalidate() {
        if let procID { AudioDeviceStop(aggregateID, procID); AudioDeviceDestroyIOProcID(aggregateID, procID) }
        procID = nil
        if aggregateID.isValid { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID.isValid { AudioHardwareDestroyProcessTap(tapID) }
        aggregateID = .unknown; tapID = .unknown
    }
}
#endif
