// ShelfSnap.swift

/// Rest behavior of a shelf's horizontal scroll. Mirrors `orthogonalScrollingBehavior`.
public enum ShelfSnap: Sendable, Hashable {
    case continuous
    case paging
    case leadingBoundary
}
