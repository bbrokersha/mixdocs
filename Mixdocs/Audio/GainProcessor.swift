import CoreAudio
import Synchronization

/// Lock-free control surface shared between the UI and the real-time IOProc of an app's tap.
///
/// Floats are stored as their bit patterns inside `Atomic<UInt32>`; for non-negative floats the
/// integer ordering matches float ordering, which lets us use atomic `max` for peak metering.
final class TapControl: Sendable {
    private let volumeBits = Atomic<UInt32>(Float(1).bitPattern)
    private let mutedFlag = Atomic<Bool>(false)
    private let peakBits = Atomic<UInt32>(0)

    init(volume: Float = 1, muted: Bool = false) {
        self.volume = volume
        self.muted = muted
    }

    /// Linear gain, 0...2.
    var volume: Float {
        get { Float(bitPattern: volumeBits.load(ordering: .relaxed)) }
        set { volumeBits.store(min(max(newValue, 0), 2).bitPattern, ordering: .relaxed) }
    }

    var muted: Bool {
        get { mutedFlag.load(ordering: .relaxed) }
        set { mutedFlag.store(newValue, ordering: .relaxed) }
    }

    /// Effective target gain the render thread ramps toward.
    var targetGain: Float { muted ? 0 : volume }

    /// Called from the render thread.
    func reportPeak(_ peak: Float) {
        peakBits.max(min(peak, 4).bitPattern, ordering: .relaxed)
    }

    /// Returns the highest peak seen since the previous call and resets it. Called from the UI.
    func takePeak() -> Float {
        Float(bitPattern: peakBits.exchange(0, ordering: .relaxed))
    }
}

/// Per-tap render state touched only from that tap's IO thread (plus fade target from outside).
final class RenderState: Sendable {
    /// Gain currently applied (smoothed). Only the IO thread writes it.
    let currentGain = Atomic<UInt32>(Float(0).bitPattern)
    /// Fade multiplier used for make-before-break device switches: 0 = silent, 1 = full.
    let fadeTarget = Atomic<UInt32>(Float(1).bitPattern)
    let currentFade = Atomic<UInt32>(Float(0).bitPattern)

    #if DEBUG
    /// Diagnostics: channel count and peak of up to 4 input buffers (written by the IO thread).
    let dc0 = Atomic<UInt32>(0), dc1 = Atomic<UInt32>(0), dc2 = Atomic<UInt32>(0), dc3 = Atomic<UInt32>(0)
    let dp0 = Atomic<UInt32>(0), dp1 = Atomic<UInt32>(0), dp2 = Atomic<UInt32>(0), dp3 = Atomic<UInt32>(0)
    #endif

    /// Number of channels the tap delivers. Aggregate devices list the output sub-device's own
    /// input streams (e.g. a headset mic) *before* the tap streams, so the renderer reads only the
    /// trailing `tapChannels` input channels.
    let tapChannels = Atomic<UInt32>(2)

    /// Meter-only taps don't mute the app and must not output anything — they only measure.
    let meterOnly: Bool

    init(startFadedIn: Bool, initialGain: Float, meterOnly: Bool) {
        self.meterOnly = meterOnly
        if startFadedIn { currentFade.store(Float(1).bitPattern, ordering: .relaxed) }
        currentGain.store(initialGain.bitPattern, ordering: .relaxed)
    }

    func setFade(_ value: Float) { fadeTarget.store(value.bitPattern, ordering: .relaxed) }
    var fade: Float { Float(bitPattern: currentFade.load(ordering: .relaxed)) }
}

enum GainProcessor {
    /// Fade speed per sample (≈ 25 ms full fade at 48 kHz).
    static let fadeStepPerFrame: Float = 1.0 / 1200.0

    /// Soft limiter: transparent below the threshold, smoothly saturates above it.
    @inline(__always)
    static func softLimit(_ x: Float) -> Float {
        let threshold: Float = 0.89
        let ax = abs(x)
        guard ax > threshold else { return x }
        let range = 1 - threshold
        let y = threshold + range * tanhf((ax - threshold) / range)
        return x < 0 ? -y : y
    }

    /// Real-time safe: no allocation, no locks, no Objective-C.
    static func render(input: UnsafePointer<AudioBufferList>,
                       output: UnsafeMutablePointer<AudioBufferList>,
                       control: TapControl,
                       state: RenderState) {
        let inList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outList = UnsafeMutableAudioBufferListPointer(output)

        #if DEBUG
        for (i, buf) in inList.enumerated() where i < 4 {
            var pk: Float = 0
            if let d = buf.mData?.assumingMemoryBound(to: Float.self) {
                for j in 0..<(Int(buf.mDataByteSize) / 4) { pk = max(pk, abs(d[j])) }
            }
            let ch = UInt32(buf.mNumberChannels)
            switch i {
            case 0: state.dc0.store(ch, ordering: .relaxed); state.dp0.max(pk.bitPattern, ordering: .relaxed)
            case 1: state.dc1.store(ch, ordering: .relaxed); state.dp1.max(pk.bitPattern, ordering: .relaxed)
            case 2: state.dc2.store(ch, ordering: .relaxed); state.dp2.max(pk.bitPattern, ordering: .relaxed)
            default: state.dc3.store(ch, ordering: .relaxed); state.dp3.max(pk.bitPattern, ordering: .relaxed)
            }
        }
        #endif

        // Count channels / frames. Only the trailing tap channels are used.
        var totalInChannels = 0
        for buf in inList where buf.mNumberChannels > 0 && buf.mData != nil {
            totalInChannels += Int(buf.mNumberChannels)
        }
        let tapCh = Int(state.tapChannels.load(ordering: .relaxed))
        let skip = max(0, totalInChannels - tapCh)
        let inChannels = totalInChannels - skip
        var inFrames = Int.max
        var seen = 0
        for buf in inList where buf.mNumberChannels > 0 && buf.mData != nil {
            if seen >= skip {
                inFrames = min(inFrames, Int(buf.mDataByteSize) / (MemoryLayout<Float>.size * Int(buf.mNumberChannels)))
            }
            seen += Int(buf.mNumberChannels)
        }

        var outFrames = 0
        for buf in outList where buf.mNumberChannels > 0 && buf.mData != nil {
            outFrames = max(outFrames, Int(buf.mDataByteSize) / (MemoryLayout<Float>.size * Int(buf.mNumberChannels)))
        }

        let g0 = Float(bitPattern: state.currentGain.load(ordering: .relaxed))
        let target = control.targetGain
        let f0 = Float(bitPattern: state.currentFade.load(ordering: .relaxed))
        let fTarget = Float(bitPattern: state.fadeTarget.load(ordering: .relaxed))

        guard inChannels > 0, inFrames != Int.max, inFrames > 0, outFrames > 0 else {
            for buf in outList where buf.mData != nil { buf.mData!.initializeMemory(as: UInt8.self, repeating: 0, count: Int(buf.mDataByteSize)) }
            return
        }
        if state.meterOnly {
            var peak: Float = 0
            var seenCh = 0
            for buf in inList where buf.mNumberChannels > 0 && buf.mData != nil {
                let n = Int(buf.mNumberChannels)
                defer { seenCh += n }
                guard seenCh >= skip else { continue }
                let d = buf.mData!.assumingMemoryBound(to: Float.self)
                for j in 0..<(Int(buf.mDataByteSize) / MemoryLayout<Float>.size) { peak = max(peak, abs(d[j])) }
            }
            for buf in outList where buf.mData != nil { memset(buf.mData!, 0, Int(buf.mDataByteSize)) }
            control.reportPeak(peak * target)
            return
        }

        let frames = min(inFrames, outFrames)
        let gainStep = (target - g0) / Float(frames)
        let limit = target > 1 || g0 > 1

        // Fade: linear, clamped to target.
        let fadeDelta = fTarget - f0
        let fadeStep = fadeDelta == 0 ? 0 : (fadeDelta > 0 ? fadeStepPerFrame : -fadeStepPerFrame)

        var peak: Float = 0
        var outChannelIndex = 0
        var endFade = f0
        for outBuf in outList {
            guard let outData = outBuf.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let outStride = Int(outBuf.mNumberChannels)
            let outBufFrames = Int(outBuf.mDataByteSize) / (MemoryLayout<Float>.size * max(outStride, 1))
            for ch in 0..<outStride {
                // Map output channel -> input channel (wrap for mono/surround).
                let src = locate(channel: skip + outChannelIndex % inChannels, in: inList)
                outChannelIndex += 1
                guard let (srcData, srcStride) = src else { continue }
                var g = g0
                var fade = f0
                for f in 0..<frames {
                    g += gainStep
                    if fadeStep != 0 {
                        fade += fadeStep
                        if (fadeStep > 0 && fade > fTarget) || (fadeStep < 0 && fade < fTarget) { fade = fTarget }
                    }
                    var y = srcData[f * srcStride] * g * fade
                    if limit { y = softLimit(y) }
                    outData[f * outStride + ch] = y
                    let a = abs(y)
                    if a > peak { peak = a }
                }
                endFade = fade
                // Zero any tail if output buffer is longer than input.
                if outBufFrames > frames {
                    for f in frames..<outBufFrames { outData[f * outStride + ch] = 0 }
                }
            }
        }

        state.currentGain.store(target.bitPattern, ordering: .relaxed)
        state.currentFade.store(endFade.bitPattern, ordering: .relaxed)
        control.reportPeak(peak)
    }

    @inline(__always)
    private static func locate(channel: Int, in list: UnsafeMutableAudioBufferListPointer) -> (UnsafeMutablePointer<Float>, Int)? {
        var remaining = channel
        for buf in list {
            let n = Int(buf.mNumberChannels)
            guard n > 0, let data = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
            if remaining < n { return (data + remaining, n) }
            remaining -= n
        }
        return nil
    }
}
