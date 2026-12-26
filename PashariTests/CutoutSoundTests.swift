import AVFAudio
import Testing

@testable import Pashari

@MainActor
struct CutoutSoundTests {
    @Test func itIsAShortSoundThatFadesOutCompletely() throws {
        let buffer = try #require(CutoutSound.makeBuffer())
        let samples = try Array(UnsafeBufferPointer(
            start: #require(buffer.floatChannelData?[0]), count: Int(buffer.frameLength)
        ))

        #expect(Double(samples.count) / buffer.format.sampleRate < 1)
        let peak = try #require(samples.map(abs).max())
        #expect(peak > 0.05 && peak < 0.5)
        #expect(try abs(#require(samples.last)) < 0.000001)
    }
}
