import Foundation
import Testing
@testable import TactEngineKit

private struct FakeEncoder: EncoderPreparing {
    var seen: Box<String>
    func prepare(directory: String, progress: @Sendable (Double) -> Void) throws {
        seen.set(directory)
        progress(1)
    }
}

@Suite struct EncoderTests {
    let stamp = EncoderStamp(engine: "1 100", system: "26B131", directory: "/m/coreml-encoder", encoder: "abc")

    @Test func aStoredStampMatchesOnlyTheSameBuildSystemFolderAndFiles() {
        #expect(EncoderStamp(stored: stamp.stored) == stamp)
        for change: (inout EncoderStamp) -> Void in [
            { $0.engine = "2 100" }, { $0.system = "26C1" }, { $0.directory = "/n" }, { $0.encoder = "def" },
        ] {
            var other = stamp
            change(&other)
            #expect(EncoderStamp(stored: stamp.stored) != other)
        }
    }

    @Test func aMeetingUsesItOnlyWhenOnInstalledAndPrepared() {
        var updated = stamp
        updated.engine = "2 100"
        #expect(EncoderStamp.usableDirectory(now: stamp, prepared: stamp, isOn: true) == "/m/coreml-encoder")
        #expect(EncoderStamp.usableDirectory(now: stamp, prepared: stamp, isOn: false) == nil)
        #expect(EncoderStamp.usableDirectory(now: updated, prepared: stamp, isOn: true) == nil)
        #expect(EncoderStamp.usableDirectory(now: stamp, prepared: nil, isOn: true) == nil)
        #expect(EncoderStamp.usableDirectory(now: nil, prepared: nil, isOn: true) == nil)
    }

    @Test func nothingOrDamageStoredCountsAsNeverPrepared() {
        #expect(EncoderStamp(stored: nil) == nil)
        #expect(EncoderStamp(stored: Data("x".utf8)) == nil)
    }

    @Test func theJobPreparesItsFolderWithoutATranscriber() async throws {
        let seen = Box<String>()
        let pipeline = EnginePipeline(transcriber: nil, diarizer: FailingDiarizer(), loader: FakeLoader(seconds: 1),
                                      encoder: FakeEncoder(seen: seen))
        let job = EngineJob.prepareEncoder(EncoderJob(directory: "/m/coreml-encoder"))
        let sent = try EngineCoding.decode(EngineJob.self, from: EngineCoding.encode(job))
        #expect(try await pipeline.run(sent) { _ in } == .installed)
        #expect(seen.value == "/m/coreml-encoder")
    }
}
