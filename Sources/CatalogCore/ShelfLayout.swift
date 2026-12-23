import CoreGraphics

/// Where everything on a shelf is, from its start. Sizes are known before anything is drawn, so books can
/// go in at either end while those in view stay exactly where they are.
public struct ShelfLayout: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var id: String
        /// The same book can have another id on another shelf
        public var record: String?
        public var length: CGFloat

        public init(id: String, record: String? = nil, length: CGFloat) {
            self.id = id
            self.record = record
            self.length = length
        }
    }

    public let entries: [Entry]
    public let starts: [CGFloat]
    public let total: CGFloat
    private let places: [String: Int]

    public init(_ entries: [Entry], spacing: CGFloat = 0) {
        self.entries = entries
        var x: CGFloat = 0
        starts = entries.map { entry in
            defer { x += entry.length + spacing }
            return x
        }
        total = max(0, x - spacing)
        places = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func index(of id: String?) -> Int? { id.flatMap { places[$0] } }
    public func end(_ i: Int) -> CGFloat { starts[i] + entries[i].length }

    /// Those at least partly between two points
    public func indices(from low: CGFloat, to high: CGFloat) -> Range<Int> {
        let first = entries.indices.first { end($0) > low } ?? entries.count
        let last = entries.indices.last { starts[$0] < high } ?? -1
        return first..<max(first, last + 1)
    }

    /// Where to scroll to so that what was in view stays put after a change: the chosen book if it was in
    /// view, or else the first that's still there. Nil when none is.
    public func offset(from old: ShelfLayout, at offset: CGFloat, viewport: CGFloat, chosen: String?) -> CGFloat? {
        var inView = Array(old.indices(from: offset, to: offset + viewport)).filter { old.entries[$0].record != nil }
        if let i = old.index(of: chosen), inView.contains(i) { inView.insert(i, at: 0) }
        if let i = inView.first(where: { index(of: old.entries[$0].id) != nil }) {
            return starts[index(of: old.entries[i].id)!] - old.starts[i] + offset
        }
        for i in inView {
            if let now = entries.firstIndex(where: { $0.record == old.entries[i].record }) { return starts[now] - old.starts[i] + offset }
        }
        return nil
    }
}
