import Foundation
import Synchronization
import Testing
@testable import TactEngineKit

@Suite(.timeLimit(.minutes(1))) struct LiveEngineClientTests {
    /// A dictation takes the helper down, and the transcript that was made beside it did nothing wrong.
    @Test func aSessionExplainsTheCrashItWentDownWith() async {
        let time = Mutex(Date(timeIntervalSince1970: 0))
        let client = LiveEngineClient(
            connect: { NSXPCConnection(serviceName: "Kryptic.Tact.NoSuchHelper") },
            now: { time.withLock { $0 } }
        )
        #expect(!client.explainsCrash)
        let (events, told) = AsyncStream.makeStream(of: LiveEvent.self)
        client.start(LiveJob(language: "ko", modelDirectory: "/m", purpose: .typing)) { told.yield($0) }
        for await event in events {
            #expect(event == .crashed)
            break
        }
        #expect(!client.isRunning)
        // The transcript can hear of it later.
        #expect(client.explainsCrash)
        time.withLock { $0 += 10 }
        #expect(!client.explainsCrash)
    }
}
