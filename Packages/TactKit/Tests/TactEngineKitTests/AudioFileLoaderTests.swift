import Foundation
import Testing
@testable import TactEngineKit

@Suite struct AudioFileLoaderTests {
    @Test(arguments: ["", "this is not audio"])
    func filesWithoutAudioAreUnreadable(_ contents: String) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: EngineError.unreadableAudio) {
            try AudioFileLoader().load(path: url.path)
        }
    }
}
