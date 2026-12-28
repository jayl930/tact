/// Too little free space for a model: what it needs and what is free, in bytes. As text the need is rounded
/// up and the free space down, so the two never read the same when it doesn't fit.
public struct ModelShortage: Equatable, Sendable {
    public var needed: Int64
    public var free: Int64

    public init(needed: Int64, free: Int64) {
        self.needed = needed
        self.free = free
    }

    /// "4.0 GB"
    public var neededText: String { Self.text(tenths: (max(0, needed) + Self.tenth - 1) / Self.tenth) }

    /// "1.6 GB"
    public var freeText: String { Self.text(tenths: max(0, free) / Self.tenth) }

    /// A tenth of a gigabyte, counted in thousands as Finder does.
    private static let tenth: Int64 = 100_000_000

    private static func text(tenths: Int64) -> String {
        "\(tenths / 10).\(tenths % 10) GB"
    }
}
