#if DEBUG
import AVFoundation
import CoreAudio

/// `--play-tone <deviceUID> <amplitude> [<secondUID>]`: plays a 440 Hz sine on a specific output
/// device until killed; on SIGUSR1 it moves to `<secondUID>`. Used by the routing self-test as an
/// "app that plays to a non-default device" and "app that switches device while playing".
enum TonePlayer {
    private final class Phase: @unchecked Sendable { var value: Double = 0 }
    nonisolated(unsafe) private static var engine: AVAudioEngine?
    nonisolated(unsafe) private static var signalSource: DispatchSourceSignal?

    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--play-tone"), i + 2 < args.count else { return }
        let uid = args[i + 1]
        let amplitude = Float(args[i + 2]) ?? 0.2
        let device = CoreAudioSystem.deviceID(forUID: uid)
        let second = i + 3 < args.count ? CoreAudioSystem.deviceID(forUID: args[i + 3]) : AudioDeviceID.unknown

        let engine = AVAudioEngine()
        let output = engine.outputNode
        if device.isValid { try? output.auAudioUnit.setDeviceID(device) }
        let format = output.outputFormat(forBus: 0)
        let rate = format.sampleRate > 0 ? format.sampleRate : 48_000
        let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let phase = Phase()
        let step = 2 * Double.pi * 440 / rate
        let source = AVAudioSourceNode(format: stereo) { _, _, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            for frame in 0..<Int(frameCount) {
                let v = amplitude * Float(sin(phase.value))
                phase.value += step
                for buffer in buffers { buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = v }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: stereo)
        do { try engine.start() } catch { exit(2) }
        Self.engine = engine
        // Like a real app: AVAudioEngine stops when the device format changes; restart it.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
            guard let engine = Self.engine else { return }
            if device.isValid { try? engine.outputNode.auAudioUnit.setDeviceID(device) }
            try? engine.start()
        }
        if second.isValid {
            signal(SIGUSR1, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
            source.setEventHandler {
                guard let engine = Self.engine else { return }
                engine.stop()
                try? engine.outputNode.auAudioUnit.setDeviceID(second)
                try? engine.start()
            }
            source.resume()
            Self.signalSource = source
        }
        RunLoop.main.run() // never returns; the self-test terminates us
    }
}
#endif
