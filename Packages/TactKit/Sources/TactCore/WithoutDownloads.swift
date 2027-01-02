import Darwin

/// Does `body` without bringing anything from iCloud or another service to this Mac. What is only there fails to open
/// (EDEADLK) instead, a file as well as the list of what is in a folder, whatever the system said of it a moment before.
///
/// The system keeps this for each thread. `body` can't wait for anything, so it ends on the thread it began on, and no
/// one else's work on that thread comes in between.
func withoutDownloads<T>(_ body: () throws -> T) rethrows -> T {
    let before = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
    guard before >= 0, setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                                      IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
        // What the system says is only in the cloud is still left alone by those who ask (`isOnlyInCloud`).
        return try body()
    }
    defer { setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, before) }
    return try body()
}

extension stat {
    /// The content of the file, or the list of what is in the folder, isn't on this Mac: to read it is to download it.
    var isOnlyInCloud: Bool { st_flags & UInt32(SF_DATALESS) != 0 }
}
