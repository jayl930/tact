import Darwin
import Foundation
import Synchronization
import Testing
@testable import TactCore

/// The system downloads nothing for a thread that says so. A file that is only in the cloud can't be made here, so this
/// is about what is said, and when.
@Suite struct WithoutDownloadsTests {
    private struct Stopped: Error {}

    private static func policy() -> Int32 {
        getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
    }

    private static func set(_ policy: Int32) -> Int32 {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, policy)
    }

    /// Without a pause, so all of it is on one thread, which is given back as it was.
    @Test(arguments: [IOPOL_MATERIALIZE_DATALESS_FILES_DEFAULT, IOPOL_MATERIALIZE_DATALESS_FILES_OFF, IOPOL_MATERIALIZE_DATALESS_FILES_ON])
    func theThreadIsAsItWasAfterwards(_ start: Int32) {
        let found = Self.policy()
        defer { _ = Self.set(found) }
        let answer = Self.set(start)
        #expect(answer == 0)
        let inside = withoutDownloads { Self.policy() }
        #expect(inside == IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        #expect(Self.policy() == start)
        #expect(throws: Stopped.self) {
            try withoutDownloads { throw Stopped() }
        }
        #expect(Self.policy() == start)
    }

    @Test func aLookReadsFilesAndDownloadsNone() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let mark = FileKind.transcript.mark(UUID())
        try mark.write(to: folder.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        let policies = Mutex<[Int32]>([])
        let index = FileIndex { file in
            policies.withLock { $0.append(Self.policy()) }
            return FileFinder.marks(in: file)
        }
        #expect(await index.files(in: [folder.path])[mark]?.map(\.lastPathComponent) == ["a.md"])
        #expect(policies.withLock { $0 } == [IOPOL_MATERIALIZE_DATALESS_FILES_OFF])
    }
}
