import AVFoundation
import CoreMedia
import Testing

@testable import Pashari

struct AudioMixerTests {
    @Test func singleSourceEmitsStereoSamplesAlignedToStartTime() throws {
        let mixer = try AudioMixer(sources: [.system], maximumDuration: CMTime(value: 10, timescale: 1))
        let start = TestVideos.time(0)
        var emitted: [CMSampleBuffer] = []

        let straddling = try TestVideos.audioBuffer(frames: 960, at: -0.01) { _, channel in
            channel == 0 ? 0.25 : -0.5
        }
        try mixer.append(straddling, from: .system, at: straddling.presentationTimeStamp, startTime: start) {
            emitted.append($0)
            return true
        }
        try mixer.flush(upTo: TestVideos.time(1), startTime: start) { emitted.append($0); return true }

        let samples = extractFloats(from: emitted)
        #expect(samples.count == 480 * 2)
        #expect(emitted.first?.presentationTimeStamp == start)
        #expect(abs(samples[0] - 0.25) < 0.001)
        #expect(abs(samples[1] - (-0.5)) < 0.001)
    }

    @Test func dualSourcesMixIntoOneStereoStreamAndClampPeaks() throws {
        let mixer = try AudioMixer(sources: [.system, .microphone], maximumDuration: CMTime(value: 10, timescale: 1))
        let start = TestVideos.time(0)
        var emitted: [CMSampleBuffer] = []

        let system = try TestVideos.audioBuffer(frames: 960, at: 0) { _, channel in
            channel == 0 ? 0.6 : 0.7
        }
        let mic1 = try TestVideos.audioBuffer(channels: 1, interleaved: false, frames: 480, at: 0) { _, _ in 0.25 }
        let mic2 = try TestVideos.audioBuffer(channels: 1, interleaved: false, frames: 480, at: 0.01) { _, _ in 0.6 }

        try mixer.append(system, from: .system, at: system.presentationTimeStamp, startTime: start) { emitted.append($0); return true }
        #expect(emitted.isEmpty)

        try mixer.append(mic1, from: .microphone, at: mic1.presentationTimeStamp, startTime: start) { emitted.append($0); return true }
        try mixer.append(mic2, from: .microphone, at: mic2.presentationTimeStamp, startTime: start) { emitted.append($0); return true }
        try mixer.flush(upTo: TestVideos.time(0.02), startTime: start) { emitted.append($0); return true }

        let samples = extractFloats(from: emitted)
        #expect(samples.count == 960 * 2)
        #expect(abs(samples[0] - 0.85) < 0.001)
        #expect(abs(samples[1] - 0.95) < 0.001)
        #expect(abs(samples[480 * 2] - 1.0) < 0.001)
        #expect(abs(samples[480 * 2 + 1] - 1.0) < 0.001)
    }

    @Test func oneActiveSourceFlushesAheadWhenTheOtherIsSilent() throws {
        let mixer = try AudioMixer(sources: [.system, .microphone], maximumDuration: CMTime(value: 10, timescale: 1))
        let start = TestVideos.time(0)
        var emitted: [CMSampleBuffer] = []

        let chunks = 65
        for chunk in 0..<chunks {
            let buffer = try TestVideos.audioBuffer(channels: 1, frames: 960, at: Double(chunk) * 0.02) { _, _ in 0.3 }
            try mixer.append(buffer, from: .microphone, at: buffer.presentationTimeStamp, startTime: start) {
                emitted.append($0)
                return true
            }
        }
        let streamedFrames = extractFloats(from: emitted).count / 2
        #expect(streamedFrames >= chunks * 960 - Int(AudioMixer.maximumLeadFrames))
        #expect(streamedFrames > 0)

        try mixer.flush(upTo: TestVideos.time(Double(chunks) * 0.02), startTime: start) {
            emitted.append($0)
            return true
        }
        let totalFrames = extractFloats(from: emitted).count / 2
        #expect(totalFrames == chunks * 960)
    }

    @Test func aMicrophoneThatDeliversLateIsStillMixedIn() throws {
        let mixer = try AudioMixer(sources: [.system, .microphone], maximumDuration: CMTime(value: 10, timescale: 1))
        let start = TestVideos.time(0)
        var emitted: [CMSampleBuffer] = []
        let chunks = 100
        let lag = 15

        func appendMicrophone(_ chunk: Int) throws {
            let buffer = try TestVideos.audioBuffer(channels: 1, frames: 960, at: Double(chunk) * 0.02) { _, _ in 0.3 }
            try mixer.append(buffer, from: .microphone, at: buffer.presentationTimeStamp, startTime: start) {
                emitted.append($0)
                return true
            }
        }
        for chunk in 0..<chunks {
            let system = try TestVideos.audioBuffer(frames: 960, at: Double(chunk) * 0.02) { _, _ in 0 }
            try mixer.append(system, from: .system, at: system.presentationTimeStamp, startTime: start) {
                emitted.append($0)
                return true
            }
            if chunk >= lag {
                try appendMicrophone(chunk - lag)
            }
        }
        for chunk in (chunks - lag)..<chunks {
            try appendMicrophone(chunk)
        }
        try mixer.flush(upTo: TestVideos.time(Double(chunks) * 0.02), startTime: start) {
            emitted.append($0)
            return true
        }

        let samples = extractFloats(from: emitted)
        let frames = samples.count / 2
        let heard = (0..<frames).filter { abs(samples[$0 * 2] - 0.3) < 0.001 }.count
        #expect(frames == chunks * 960)
        #expect(heard == frames, "only \(heard) of \(frames) frames carry the microphone")
    }

    @Test func lowSampleRateInt16MonoMicConvertsToCentered48kHzStereo() throws {
        let mixer = try AudioMixer(sources: [.microphone], maximumDuration: CMTime(value: 10, timescale: 1))
        let start = TestVideos.time(0)
        var emitted: [CMSampleBuffer] = []

        for chunk in 0..<5 {
            let buffer = try TestVideos.audioBuffer(
                sampleRate: 16_000,
                channels: 1,
                interleaved: true,
                isInt16: true,
                frames: 320,
                at: Double(chunk) * 0.02
            ) { _, _ in 0.5 }
            try mixer.append(buffer, from: .microphone, at: buffer.presentationTimeStamp, startTime: start) {
                emitted.append($0)
                return true
            }
        }
        try mixer.flush(upTo: TestVideos.time(0.1), startTime: start) { emitted.append($0); return true }

        let samples = extractFloats(from: emitted)
        let frames = samples.count / 2
        #expect(frames > 4_400 && frames <= 4_800)
        let mid = frames / 2
        #expect(abs(samples[mid * 2] - 0.5) < 0.05)
        #expect(abs(samples[mid * 2 + 1] - 0.5) < 0.05)
    }

    @Test func smallJitterStitchesWithoutGapsAndLargeGapsFillWithSilence() throws {
        let mixer = try AudioMixer(sources: [.system], maximumDuration: CMTime(value: 10, timescale: 1))
        let start = TestVideos.time(0)
        var emitted: [CMSampleBuffer] = []

        let first = try TestVideos.audioBuffer(frames: 960, at: 0) { _, _ in 0.4 }
        let jittered = try TestVideos.audioBuffer(frames: 960, at: 0.021) { _, _ in 0.4 }
        let afterGap = try TestVideos.audioBuffer(frames: 480, at: 0.1) { _, _ in 0.4 }

        for buffer in [first, jittered, afterGap] {
            try mixer.append(buffer, from: .system, at: buffer.presentationTimeStamp, startTime: start) {
                emitted.append($0)
                return true
            }
        }

        let samples = extractFloats(from: emitted)
        #expect(samples.count == 5_280 * 2)
        #expect(abs(samples[960 * 2] - 0.4) < 0.001)
        #expect(samples[2_500 * 2] == 0)
        #expect(abs(samples[4_800 * 2] - 0.4) < 0.001)
    }

    @Test func aDroppedTenMillisecondBufferIsPreservedAsSilenceWithoutShiftingLaterAudio() throws {
        let mixer = try AudioMixer(sources: [.system], maximumDuration: CMTime(value: 10, timescale: 1))
        let start = TestVideos.time(0)
        var emitted: [CMSampleBuffer] = []

        let b0 = try TestVideos.audioBuffer(frames: 480, at: 0.00) { _, _ in 0.25 }
        let b2 = try TestVideos.audioBuffer(frames: 480, at: 0.02) { _, _ in 0.5 }
        let b3 = try TestVideos.audioBuffer(frames: 480, at: 0.03) { _, _ in 0.75 }
        for buffer in [b0, b2, b3] {
            try mixer.append(buffer, from: .system, at: buffer.presentationTimeStamp, startTime: start) {
                emitted.append($0)
                return true
            }
        }

        let samples = extractFloats(from: emitted)
        #expect(samples.count == 1_920 * 2)
        #expect(abs(samples[0] - 0.25) < 0.001)
        #expect(samples[480 * 2] == 0)
        #expect(samples[959 * 2] == 0)
        #expect(abs(samples[960 * 2] - 0.5) < 0.001)
        #expect(abs(samples[1_440 * 2] - 0.75) < 0.001)
    }

    @Test func audioStraddlingEndTimeIsTruncatedSampleAccurately() throws {
        let mixer = try AudioMixer(sources: [.system], maximumDuration: CMTime(value: 10, timescale: 1))
        let start = TestVideos.time(0)
        let stopAt = TestVideos.time(0.01)
        var emitted: [CMSampleBuffer] = []

        let straddling = try TestVideos.audioBuffer(frames: 960, at: 0) { frame, _ in
            frame < 480 ? 0.25 : 0.9
        }
        try mixer.append(straddling, from: .system, at: straddling.presentationTimeStamp, startTime: start, upTo: stopAt) {
            emitted.append($0)
            return true
        }
        try mixer.flush(upTo: stopAt, startTime: start) { emitted.append($0); return true }

        let samples = extractFloats(from: emitted)
        #expect(samples.count == 480 * 2)
        #expect(samples.allSatisfy { abs($0 - 0.25) < 0.001 })
    }

    @Test func endTimeTruncationExcludesPostStopSamplesEvenWithJitterSnappingOrResampling() throws {
        do {
            let mixer = try AudioMixer(sources: [.system], maximumDuration: CMTime(value: 10, timescale: 1))
            let start = TestVideos.time(0)
            let stopAt = TestVideos.time(0.031)
            var emitted: [CMSampleBuffer] = []

            let first = try TestVideos.audioBuffer(frames: 960, at: 0.0) { _, _ in 0 }
            let second = try TestVideos.audioBuffer(frames: 960, at: 0.021) { frame, _ in
                frame < 480 ? 0 : 0.9
            }
            try mixer.append(first, from: .system, at: first.presentationTimeStamp, startTime: start, upTo: stopAt) {
                emitted.append($0)
                return true
            }
            try mixer.append(second, from: .system, at: second.presentationTimeStamp, startTime: start, upTo: stopAt) {
                emitted.append($0)
                return true
            }
            try mixer.flush(upTo: stopAt, startTime: start) { emitted.append($0); return true }

            let samples = extractFloats(from: emitted)
            let peak = samples.map(abs).max() ?? 0
            #expect(peak < 0.001, "post-stop samples leaked via jitter snapping (peak \(peak))")
        }

        do {
            let mixer = try AudioMixer(sources: [.microphone], maximumDuration: CMTime(value: 10, timescale: 1))
            let start = TestVideos.time(0)
            let stopAt = TestVideos.time(0.02)
            var emitted: [CMSampleBuffer] = []

            let resampled = try TestVideos.audioBuffer(
                sampleRate: 44_100,
                channels: 1,
                frames: 1_764,
                at: 0
            ) { frame, _ in
                frame < 882 ? 0 : 0.9
            }
            try mixer.append(resampled, from: .microphone, at: resampled.presentationTimeStamp, startTime: start, upTo: stopAt) {
                emitted.append($0)
                return true
            }
            try mixer.flush(upTo: stopAt, startTime: start) { emitted.append($0); return true }

            let samples = extractFloats(from: emitted)
            let peak = samples.map(abs).max() ?? 0
            #expect(peak < 0.001, "post-stop 44.1 kHz samples bled through resampler (peak \(peak))")
        }

        do {
            let mixer = try AudioMixer(sources: [.system], maximumDuration: CMTime(value: 31, timescale: 1_000))
            let start = TestVideos.time(0)
            var emitted: [CMSampleBuffer] = []

            let first = try TestVideos.audioBuffer(frames: 960, at: 0.0) { _, _ in 0 }
            let second = try TestVideos.audioBuffer(frames: 960, at: 0.021) { frame, _ in
                frame < 480 ? 0 : 0.9
            }
            try mixer.append(first, from: .system, at: first.presentationTimeStamp, startTime: start) {
                emitted.append($0)
                return true
            }
            try mixer.append(second, from: .system, at: second.presentationTimeStamp, startTime: start) {
                emitted.append($0)
                return true
            }
            try mixer.flush(upTo: TestVideos.time(1), startTime: start) { emitted.append($0); return true }

            let samples = extractFloats(from: emitted)
            let peak = samples.map(abs).max() ?? 0
            #expect(peak < 0.001, "post-maximumDuration samples leaked via jitter snapping (peak \(peak))")
        }

        for startSeconds in [0.0, 100_000.0] {
            for exactFrames in [1, 1_489] {
                let mixer = try AudioMixer(
                    sources: [.system],
                    maximumDuration: CMTime(value: Int64(exactFrames), timescale: 48_000)
                )
                let start = TestVideos.time(startSeconds)
                var emitted: [CMSampleBuffer] = []

                let buffer = try TestVideos.audioBuffer(frames: exactFrames + 10, at: startSeconds) { _, _ in 0.5 }
                try mixer.append(buffer, from: .system, at: start, startTime: start) {
                    emitted.append($0)
                    return true
                }
                try mixer.flush(upTo: TestVideos.time(startSeconds + 1), startTime: start) {
                    emitted.append($0)
                    return true
                }

                let frames = extractFloats(from: emitted).count / 2
                #expect(frames == exactFrames)
            }
        }

        do {
            let mixer = try AudioMixer(sources: [.system], maximumDuration: CMTime(value: 300, timescale: 1))
            let start = CMTime(value: 0, timescale: 96_000)
            let bufferStart = CMTime(value: -1, timescale: 96_000)
            let stopAt = CMTime(value: 961, timescale: 96_000)
            var emitted: [CMSampleBuffer] = []

            let buffer = try TestVideos.audioBuffer(frames: 960, at: 0) { frame, _ in
                frame < 481 ? 0 : 0.9
            }
            try mixer.append(buffer, from: .system, at: bufferStart, startTime: start, upTo: stopAt) {
                emitted.append($0)
                return true
            }
            try mixer.flush(upTo: stopAt, startTime: start) { emitted.append($0); return true }

            let samples = extractFloats(from: emitted)
            let frames = samples.count / 2
            let peak = samples.map(abs).max() ?? 0
            #expect(frames == 480)
            #expect(peak < 0.001, "sample at exact endTime leaked under half-frame offsets (peak \(peak))")
        }

        for useExplicitEndTime in [true, false] {
            let limit = CMTime(value: 20, timescale: 1_000)
            let mixer = try AudioMixer(
                sources: [.microphone],
                maximumDuration: useExplicitEndTime ? CMTime(value: 300, timescale: 1) : limit
            )
            let start = CMTime(value: 0, timescale: 96_000)
            let endTime: CMTime? = useExplicitEndTime ? limit : nil

            let prefix = try TestVideos.audioBuffer(
                sampleRate: 96_000,
                channels: 2,
                frames: 1_919,
                at: 0
            ) { _, _ in 0.25 }
            let tail = try TestVideos.audioBuffer(
                sampleRate: 96_000,
                channels: 2,
                frames: 1,
                at: 0
            ) { _, _ in 0.25 }

            var prefixEmitted: [CMSampleBuffer] = []
            try mixer.append(prefix, from: .microphone, at: start, startTime: start, upTo: endTime) {
                prefixEmitted.append($0)
                return true
            }
            let framesBeforeTail = extractFloats(from: prefixEmitted).count / 2

            var tailEmitted: [CMSampleBuffer] = []
            try mixer.append(
                tail,
                from: .microphone,
                at: CMTime(value: 1_919, timescale: 96_000),
                startTime: start,
                upTo: endTime
            ) {
                tailEmitted.append($0)
                return true
            }
            try mixer.flush(upTo: limit, startTime: start) {
                tailEmitted.append($0)
                return true
            }
            let framesAfterTail = framesBeforeTail + extractFloats(from: tailEmitted).count / 2
            #expect(framesAfterTail == framesBeforeTail + 1)
        }

        do {
            let mixer = try AudioMixer(sources: [.microphone], maximumDuration: CMTime(value: 1, timescale: 1))
            let start = CMTime(value: 0, timescale: 96_000, flags: .valid, epoch: 1)
            let stopAt = CMTime(value: 3_840, timescale: 96_000, flags: .valid, epoch: 1)
            var emitted: [CMSampleBuffer] = []

            let silent1 = try TestVideos.audioBuffer(sampleRate: 96_000, channels: 2, frames: 960, at: 0) { _, _ in 0 }
            let wrongEpochLoud = try TestVideos.audioBuffer(sampleRate: 96_000, channels: 2, frames: 960, at: 0) { _, _ in 0.9 }
            let silent2 = try TestVideos.audioBuffer(sampleRate: 96_000, channels: 2, frames: 960, at: 0) { _, _ in 0 }

            try mixer.append(silent1, from: .microphone, at: start, startTime: start, upTo: stopAt) {
                emitted.append($0)
                return true
            }
            try mixer.append(
                wrongEpochLoud,
                from: .microphone,
                at: CMTime(value: 960, timescale: 96_000, flags: .valid, epoch: 2),
                startTime: start,
                upTo: stopAt
            ) {
                emitted.append($0)
                return true
            }
            try mixer.append(
                silent2,
                from: .microphone,
                at: CMTime(value: 960, timescale: 96_000, flags: .valid, epoch: 1),
                startTime: start,
                upTo: stopAt
            ) {
                emitted.append($0)
                return true
            }
            try mixer.flush(upTo: stopAt, startTime: start) { emitted.append($0); return true }

            let samples = extractFloats(from: emitted)
            let peak = samples.map(abs).max() ?? 0
            #expect(samples.count > 0)
            #expect(peak < 0.001, "mismatched-epoch buffer polluted resampler state (peak \(peak))")
        }
    }

    @Test func disjointBuffersUnderBackpressureDoNotAllocateSilenceAndRespectBufferLimit() throws {
        let mixer = try AudioMixer(
            sources: [.system],
            maximumDuration: CMTime(value: 300, timescale: 1),
            maximumBufferedFrames: 1_440
        )
        let start = TestVideos.time(0)

        let early = try TestVideos.audioBuffer(frames: 960, at: 0) { _, _ in 0.2 }
        let late = try TestVideos.audioBuffer(frames: 960, at: 285) { _, _ in 0.8 }
        try mixer.append(early, from: .system, at: early.presentationTimeStamp, startTime: start) { _ in false }
        #expect(mixer.bufferedFrames == 960)
        try mixer.append(late, from: .system, at: late.presentationTimeStamp, startTime: start) { _ in false }
        #expect(mixer.bufferedFrames == 1_440)
    }

    @Test func audioPastMaximumDurationIsTruncated() throws {
        let mixer = try AudioMixer(sources: [.system], maximumDuration: CMTime(value: 1, timescale: 1))
        let start = TestVideos.time(0)
        var emitted: [CMSampleBuffer] = []

        let tail = try TestVideos.audioBuffer(frames: 960, at: 0.99) { _, _ in 0.25 }
        let past = try TestVideos.audioBuffer(frames: 960, at: 1.05) { _, _ in 0.75 }
        try mixer.append(tail, from: .system, at: tail.presentationTimeStamp, startTime: start) { emitted.append($0); return true }
        try mixer.append(past, from: .system, at: past.presentationTimeStamp, startTime: start) { emitted.append($0); return true }
        try mixer.flush(upTo: TestVideos.time(2), startTime: start) { emitted.append($0); return true }

        let frames = extractFloats(from: emitted).count / 2
        #expect(frames == 48_000)
    }

    @Test func backpressureDuringALongSilenceGapPreservesResumedAudio() throws {
        let mixer = try AudioMixer(sources: [.system], maximumDuration: CMTime(value: 30, timescale: 1))
        let start = TestVideos.time(0)
        var emitted: [CMSampleBuffer] = []

        let first = try TestVideos.audioBuffer(frames: 960, at: 0) { _, _ in 0.2 }
        try mixer.append(first, from: .system, at: first.presentationTimeStamp, startTime: start) {
            emitted.append($0)
            return true
        }

        let resumed = try TestVideos.audioBuffer(frames: 960, at: 2.0) { _, _ in 0.75 }
        var acceptedWhileBusy = 0
        try mixer.append(resumed, from: .system, at: resumed.presentationTimeStamp, startTime: start) { buffer in
            guard acceptedWhileBusy < 3 else { return false }
            acceptedWhileBusy += 1
            emitted.append(buffer)
            return true
        }
        #expect(acceptedWhileBusy == 3)

        try mixer.flush(upTo: TestVideos.time(2.02), startTime: start) {
            emitted.append($0)
            return true
        }

        let samples = extractFloats(from: emitted)
        #expect(samples.count == 96_960 * 2)
        #expect(samples[50_000 * 2] == 0)
        #expect(abs(samples[96_000 * 2] - 0.75) < 0.001)
    }

    @Test func microphoneTimestampConversionPassesThroughWithoutSourceClockAndConvertsAcrossClocks() {
        let hostClock = CMClockGetHostTimeClock()
        let time = CMTime(seconds: 12.5, preferredTimescale: 1_000_000_000)
        #expect(MicrophoneCapture.convertTimestamp(time, from: nil, to: hostClock) == time)

        let converted = MicrophoneCapture.convertTimestamp(time, from: hostClock, to: hostClock)
        #expect(abs(converted.seconds - time.seconds) < 0.001)
    }

    private func extractFloats(from buffers: [CMSampleBuffer]) -> [Float] {
        var samples: [Float] = []
        for buffer in buffers {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(
                block,
                atOffset: 0,
                lengthAtOffsetOut: nil,
                totalLengthOut: &length,
                dataPointerOut: &pointer
            ) == kCMBlockBufferNoErr, let pointer else { continue }
            let count = length / MemoryLayout<Float>.size
            pointer.withMemoryRebound(to: Float.self, capacity: count) { floats in
                samples.append(contentsOf: UnsafeBufferPointer(start: floats, count: count))
            }
        }
        return samples
    }
}
