import Darwin

/// What macOS says of a Markdown file without opening it. One of these differs once the file was written, replaced or renamed.
struct FileFacts: Equatable, Sendable {
    /// Whole numbers, as the disk has them: a `Date` would round away a change soon after another.
    struct Moment: Equatable, Sendable {
        let seconds: Int
        let nanoseconds: Int

        init(_ time: timespec) {
            seconds = time.tv_sec
            nanoseconds = time.tv_nsec
        }
    }

    let size: Int
    let contentChanged: Moment
    /// A tool that puts back the time above, as some that sync do, still changes this one.
    let attributesChanged: Moment

    /// Nil for a file that isn't to be read: it is far larger than any Tact writes, or its content is only in iCloud or
    /// with another service, where reading it would download it, and the rest of the folder after it.
    init?(ofReadable status: stat) {
        guard status.st_size < 4_000_000, status.st_flags & UInt32(SF_DATALESS) == 0 else {
            return nil
        }
        size = Int(status.st_size)
        contentChanged = Moment(status.st_mtimespec)
        attributesChanged = Moment(status.st_ctimespec)
    }
}
