// GridSpan.swift

/// How many grid columns and rows one tile covers. `.one` is a normal single-cell tile.
struct GridSpan: Sendable, Hashable {
    let columns: Int
    let rows: Int

    init(columns: Int, rows: Int = 1) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
    }

    static let one = GridSpan(columns: 1, rows: 1)
}
