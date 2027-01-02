import Foundation
import Observation

/// Which folders on the list can't be found: moved away, or on a drive that is. Views read it while they draw, so
/// nobody waits for a drive that doesn't answer: the answers come later, and each folder's by itself. Until the first
/// one a folder counts as there.
@MainActor
@Observable
public final class FolderPresence {
    private var missing: Set<String> = []
    @ObservationIgnored private var listed: Set<String> = []
    /// By path, those that aren't answered yet.
    @ObservationIgnored private var questions: [String: Question] = [:]
    @ObservationIgnored private let exists: @Sendable (String) async -> Bool

    private struct Question {
        let answer: Task<Void, Never>
        /// Asked for again meanwhile: the answer may be from before what changed.
        var isOld = false
    }

    public init(exists: @escaping @Sendable (String) async -> Bool = { await FolderPresence.isThere($0) }) {
        self.exists = exists
    }

    public func isMissing(_ folder: Folder) -> Bool {
        missing.contains(folder.path)
    }

    /// Looks for the folders on the list. Call when one may have come or gone.
    public func check(_ folders: [Folder]) {
        listed = Set(folders.map(\.path))
        if !missing.isSubset(of: listed) {
            missing.formIntersection(listed)
        }
        listed.forEach(ask)
    }

    /// Never twice at a time: each question to a drive that doesn't answer holds a thread until it does.
    private func ask(_ path: String) {
        guard questions[path] == nil else {
            questions[path]?.isOld = true
            return
        }
        questions[path] = Question(answer: Task {
            let isThere = await exists(path)
            let isOld = questions.removeValue(forKey: path)?.isOld == true
            guard listed.contains(path) else {
                return
            }
            // Only when it changed: what reads it is drawn again.
            if !isThere, !missing.contains(path) {
                missing.insert(path)
            } else if isThere, missing.contains(path) {
                missing.remove(path)
            }
            if isOld {
                ask(path)
            }
        })
    }

    /// Waits until every question is answered.
    func finishChecking() async {
        while let question = questions.values.first {
            await question.answer.value
        }
    }

    /// Not on one of Swift's own threads: there are only a few, and everything else that waits for one would wait too.
    public nonisolated static func isThere(_ path: String) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: FileManager.default.fileExists(atPath: path))
            }
        }
    }
}
