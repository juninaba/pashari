import AVFAudio

/// The two rising bell notes Pashari plays when it has removed a background,
/// if the user turns them on in Settings. They are worked out here, not
/// recorded.
enum CutoutSound {
    nonisolated private static let sampleRate = 44_100.0
    nonisolated private static let duration = 0.9
    /// A5, then the E6 above it before the first has died away.
    nonisolated private static let notes = [(start: 0.0, frequency: 880.0), (start: 0.08, frequency: 1318.5)]
    /// What makes it a bell and not a beep: quieter tones above the note,
    /// which fade sooner than it does.
    nonisolated private static let partials = [
        (ratio: 1.0, level: 1.0, decay: 9.0),
        (ratio: 2.0, level: 0.3, decay: 14.0),
        (ratio: 3.01, level: 0.12, decay: 22.0),
    ]
    /// About as loud as the shutter sound.
    nonisolated private static let volume = 0.06

    /// Plays it on the output the Mac is using, without waiting for it to end.
    static func play() {
        Task { await playToEnd() }
    }

    /// Off the main thread, because starting the output can take a moment,
    /// say while Bluetooth headphones wake up. Each sound gets an engine
    /// of its own, stopped soon after it, so that it does not keep the
    /// output awake, and the next one goes to whatever output is in use by
    /// then.
    @concurrent private static func playToEnd() async {
        guard let engine = startPlaying() else { return }
        // Waiting for the player to report the end could take forever: it
        // stays silent if the output changes just as the sound starts. The
        // extra time is for an output that starts late.
        try? await Task.sleep(for: .seconds(duration + 2))
        engine.stop()
    }

    nonisolated private static func startPlaying() -> AVAudioEngine? {
        guard let buffer = makeBuffer() else { return nil }
        let engine = AVAudioEngine()
        // Without an output, such as while the last device is unplugged,
        // using the engine may raise an exception, which Swift cannot catch.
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
        for frame in 0..<frameCount {
            samples[frame] = Float(level(at: Double(frame) / sampleRate))
        }
        return buffer
    }

    nonisolated private static func level(at time: Double) -> Double {
        var level = 0.0
        for note in notes where time >= note.start {
            let age = time - note.start
            // A sudden start or end would click.
            let attack = min(age / 0.004, 1)
            for partial in partials {
                level += attack * partial.level * exp(-age * partial.decay)
                    * sin(2 * .pi * note.frequency * partial.ratio * age)
            }
        }
        let release = min((duration - time) / 0.05, 1)
        return level * release * volume
    }
}
