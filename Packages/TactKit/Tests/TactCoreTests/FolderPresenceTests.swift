import Foundation
import Testing
@testable import TactCore

/// Says which folders are there, and keeps whoever asks about a slow one waiting until told to answer.
private actor Drives {
    private var there: Set<String>
    private var slow: Set<String>
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private(set) var asked: [String] = []

    init(there: [Folder], slow: [Folder] = []) {
        self.there = Set(there.map(\.path))
        self.slow = Set(slow.map(\.path))
    }

    func has(_ path: String) async -> Bool {
        let answer = there.contains(path)
        asked.append(path)
        if slow.contains(path) {
            await withCheckedContinuation { waiting.append($0) }
        }
        return answer
    }

    func bringBack(_ folder: Folder) {
        there.insert(folder.path)
    }

    func answer() {
        slow = []
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

@MainActor
@Suite struct FolderPresenceTests {
    private let here = Folder(name: "Here", path: "/drive/here", position: 0)
    private let gone = Folder(name: "Gone", path: "/drive/gone", position: 1)

    private func watching(_ drives: Drives) -> FolderPresence {
        FolderPresence { await drives.has($0) }
    }

    @Test func aFolderIsThereUntilItIsNotFound() async {
        let drives = Drives(there: [here])
        let presence = watching(drives)
        presence.check([here, gone])
        #expect(!presence.isMissing(here) && !presence.isMissing(gone))
        await presence.finishChecking()
        #expect(!presence.isMissing(here) && presence.isMissing(gone))

        await drives.bringBack(gone)
        presence.check([here, gone])
        await presence.finishChecking()
        #expect(!presence.isMissing(gone))
    }

    /// A drive that doesn't answer keeps nobody else's folder waiting.
    @Test(.timeLimit(.minutes(1))) func aSlowDriveHoldsUpNoOther() async {
        let slow = Folder(name: "Slow", path: "/network/slow", position: 2)
        let drives = Drives(there: [here], slow: [slow])
        let presence = watching(drives)
        presence.check([slow, here, gone])
        while !presence.isMissing(gone) {
            await Task.yield()
        }
        #expect(!presence.isMissing(slow) && !presence.isMissing(here))
        await drives.answer()
        await presence.finishChecking()
        #expect(presence.isMissing(slow) && !presence.isMissing(here))
    }

    /// An answer from before the drive came back isn't the last word, and nothing is asked twice meanwhile.
    @Test(.timeLimit(.minutes(1))) func anOldAnswerIsAskedForAgain() async {
        let drives = Drives(there: [], slow: [gone])
        let presence = watching(drives)
        presence.check([gone])
        while await drives.asked.isEmpty {
            await Task.yield()
        }
        await drives.bringBack(gone)
        presence.check([gone])
        presence.check([gone])
        #expect(await drives.asked.count == 1)
        await drives.answer()
        await presence.finishChecking()
        #expect(!presence.isMissing(gone))
        #expect(await drives.asked.count == 2)
    }

    @Test(.timeLimit(.minutes(1))) func aLateAnswerAboutARemovedFolderIsDropped() async {
        let drives = Drives(there: [], slow: [gone])
        let presence = watching(drives)
        presence.check([gone])
        while await drives.asked.isEmpty {
            await Task.yield()
        }
        presence.check([])
        await drives.answer()
        await presence.finishChecking()
        #expect(!presence.isMissing(gone))
        // On the list again, it is looked for again.
        presence.check([gone])
        await presence.finishChecking()
        #expect(presence.isMissing(gone))
    }

    /// Found with Locate…, it is at its new place from that moment on.
    @Test func aFolderThatMovedIsThereAgain() async {
        let drives = Drives(there: [here])
        let presence = watching(drives)
        presence.check([gone])
        await presence.finishChecking()
        var found = gone
        found.path = here.path
        #expect(presence.isMissing(gone) && !presence.isMissing(found))
        presence.check([found])
        await presence.finishChecking()
        #expect(!presence.isMissing(found))
    }
}
