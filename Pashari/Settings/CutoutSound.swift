import AVFAudio

enum CutoutSound {
    nonisolated private static let sampleRate = 48_000.0
    nonisolated private static let whooshDuration = 0.24
    nonisolated private static let popStart = 0.17
    nonisolated private static let duration = 0.42
    nonisolated private static let volume = 0.198

    static func play() {
        Task { await playToEnd() }
    }

    @concurrent private static func playToEnd() async {
        guard let engine = startPlaying() else { return }
        try? await Task.sleep(for: .seconds(duration + 2))
        engine.stop()
    }

    nonisolated private static func startPlaying() -> AVAudioEngine? {
        guard let buffer = makeBuffer() else { return nil }
        let engine = AVAudioEngine()
        let output = engine.outputNode.outputFormat(forBus: 0)
        guard output.sampleRate > 0, output.channelCount > 0 else { return nil }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
        player.scheduleBuffer(buffer)
        do {
            try engine.start()
        } catch {
            Log.capture.error("Could not play the cutout sound: \(error.localizedDescription)")
            return nil
        }
        player.play()
        return engine
    }

    nonisolated static func makeBuffer() -> AVAudioPCMBuffer? {
        let frameCount = Int(sampleRate * duration)
        guard
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
            let samples = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(frameCount)

        var low = Band(from: 250, to: 900, sampleRate: sampleRate)
        var high = Band(from: 1800, to: 6500, sampleRate: sampleRate)
        var popPhase = 0.0
        for frame in 0..<frameCount {
            let time = Double(frame) / sampleRate
            var level = 0.0

            let progress = time / whooshDuration
            if progress < 1 {
                let noise = Double.random(in: -1...1)
                let swell = pow(sin(.pi * pow(progress, 1.6)), 2)
                level += 0.47 * swell * (low.filter(noise) * (1 - progress) - high.filter(noise) * progress)
            }

            let age = time - popStart
            if age >= 0 {
                popPhase += 2 * .pi * (260 + 620 * min(age / 0.05, 1)) / sampleRate
                level += 0.5 * min(age / 0.002, 1) * exp(-age / 0.05) * sin(popPhase)
            }

            let release = min(Double(frameCount - 1 - frame) / (0.02 * sampleRate), 1)
            samples[frame] = Float(level * release * volume)
        }
        return buffer
    }
}

nonisolated private struct Band {
    private var highPass: Biquad
    private var lowPass: Biquad

    init(from lowest: Double, to highest: Double, sampleRate: Double) {
        highPass = Biquad(cutoff: lowest / sampleRate, isHighPass: true)
        lowPass = Biquad(cutoff: highest / sampleRate, isHighPass: false)
    }

    mutating func filter(_ input: Double) -> Double {
        lowPass.filter(highPass.filter(input))
    }
}

nonisolated private struct Biquad {
    private let b0, b1, a1, a2: Double
    private var z1 = 0.0
    private var z2 = 0.0

    init(cutoff: Double, isHighPass: Bool) {
        let cosine = cos(2 * .pi * cutoff)
        let alpha = sin(2 * .pi * cutoff) / 2.0.squareRoot()
        let a0 = 1 + alpha
        b1 = (isHighPass ? -(1 + cosine) : 1 - cosine) / a0
        b0 = abs(b1) / 2
        a1 = -2 * cosine / a0
        a2 = (1 - alpha) / a0
    }

    mutating func filter(_ input: Double) -> Double {
        let output = b0 * input + z1
        z1 = b1 * input - a1 * output + z2
        z2 = b0 * input - a2 * output
        return output
    }
}
