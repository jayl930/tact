import Foundation
import GRDB
import os

extension DatabaseError {
    /// It may go through later: the disk was full, the file couldn't be reached, or something else was writing it. A
    /// damaged library, or a change it doesn't take, stays as it is.
    var mayPass: Bool {
        [ResultCode.SQLITE_FULL, .SQLITE_IOERR, .SQLITE_CANTOPEN, .SQLITE_BUSY].contains(resultCode)
    }
}

/// What becomes of recordings, in the library. On a full disk it can't be written, and what happened meanwhile
/// (a recording ended, or a transcription did) happens only once: it is kept here until it can be.
extension ProcessingQueue {
    /// What became of a change.
    public enum Writing: Equatable, Sendable {
        case done
        /// The library can't be written for now. The change is kept, and written first once it can be.
        case waits
        /// Another try would end the same way: why, in plain words.
        case refused(String)
    }

    /// A change that waits for the library.
    struct Unsaved {
        let id: Recording.ID
        let change: (inout Recording) -> Void
        let saved: () -> Void
        /// The library can be written again, and doesn't take it: why, in plain words.
        let refused: (String) -> Void
    }

    /// Saves how a recording ended, and calls `saved` once it is. False when that isn't at once: `onUnsavedEnd` was
    /// told why. It is told once more if the library refuses in the end what it couldn't take yet.
    public func end(_ id: Recording.ID, as end: RecordingEnd, saved: @escaping () -> Void) -> Bool {
        let written = write(id, { [library] in $0 = end.applied(to: $0, in: library) }, saved: saved, refused: { [weak self] reason in
            self?.onUnsavedEnd?(.refused(reason))
        })
        if written == .waits {
            onUnsavedEnd?(.waits)
        }
        return written == .done
    }

    /// Changes a recording, now or as soon as the library can be written. One of `saved` and `refused` is called, now or
    /// then. Only quitting loses a change that waits.
    @discardableResult
    func write(_ id: Recording.ID, _ change: @escaping (inout Recording) -> Void, saved: @escaping () -> Void = {},
               refused: @escaping (String) -> Void = { _ in }) -> Writing {
        var written = Writing.waits
        // In the order it happened: what is kept may be about the same recording.
        if saveUnsaved() {
            written = attempt { try library.update(id, change) }
        }
        switch written {
        case .done:
            saved()
        case .waits:
            unsaved.append(Unsaved(id: id, change: change, saved: saved, refused: refused))
            kick(after: saveWait)
        case .refused(let reason):
            refused(reason)
        }
        return written
    }

    /// Writes what is kept. False while the library still can't be written.
    func saveUnsaved() -> Bool {
        while let first = unsaved.first {
            let written = attempt { try library.update(first.id, first.change) }
            guard written != .waits else {
                return false
            }
            unsaved.removeFirst()
            if case .refused(let reason) = written {
                first.refused(reason)
            } else {
                first.saved()
            }
        }
        return true
    }

    /// The recording as it will be once what is kept of it is saved.
    func upcoming(_ recording: Recording) -> Recording {
        var recording = recording
        for kept in unsaved where kept.id == recording.id {
            kept.change(&recording)
        }
        return recording
    }

    /// Whether the library took a change, or might later.
    func attempt(_ change: () throws -> Void) -> Writing {
        do {
            try change()
            return .done
        } catch {
            logger.error("Could not save a recording: \(error.localizedDescription, privacy: .public)")
            guard let refusal = error as? DatabaseError else {
                return .refused(error.localizedDescription)
            }
            return refusal.mayPass ? .waits : .refused(refusal.message ?? refusal.localizedDescription)
        }
    }
}
