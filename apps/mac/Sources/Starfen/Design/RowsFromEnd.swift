import SwiftUI

/// The rows of a talk, which is read from its end. The last ones are there at once, as many as fill the window. What stands
/// above them comes a few rows at a time, and so does a page that is put above: nothing halts for all of it.
struct RowsFromEnd<Row: Identifiable, Line: View>: View where Row.ID == String {
    let rows: [Row]
    /// How high a row is at least.
    let height: (Row) -> CGFloat
    @ViewBuilder let line: (Row) -> Line
    /// The first of the rows that are there. Nil until any is.
    @State private var first: String?
    @State private var there = There()
    @Environment(\.isPicture) private var isPicture

    /// How many rows are there. It only remembers: nothing is drawn again for it.
    private final class There { var count = 0 }

    private static var atOnce: Int { 5 }

    /// Where the rows begin that are there.
    private var start: Int {
        guard !isPicture else { return 0 }
        guard let first else { return filling }
        // A line that stands for a turn goes by another name once more of that turn is read: as many stay then.
        return rows.firstIndex { $0.id == first } ?? min(filling, max(0, rows.count - there.count))
    }

    /// Where those begin that fill the window from the end.
    private var filling: Int {
        let room = (NSScreen.main?.frame.height ?? 900) * 1.1
        var filled: CGFloat = 0
        return rows.lastIndex { row in
            filled += height(row)
            return filled > room
        } ?? 0
    }

    private func begins(at start: Int) -> Int {
        there.count = rows.count - start
        return start
    }

    var body: some View {
        let start = begins(at: start)
        Color.clear.frame(height: 0).task(id: rows.first?.id) {
            var start = start
            while start < rows.count {
                first = rows[start].id
                guard start > 0 else { return }
                try? await Task.sleep(for: .milliseconds(14))
                guard !Task.isCancelled else { return }
                start = max(0, start - Self.atOnce)
            }
        }
        ForEach(rows.dropFirst(start)) { line($0) }
    }
}

extension String {
    /// How high it is at least when it is set in a talk, without setting it.
    var leastHeight: CGFloat {
        // A line has room for no more than so many bytes, of narrow letters or of wide ones.
        let full = CGFloat(utf8.count) / 110 * 20
        guard full < 1_000 else { return full }
        return 24 + max(full, CGFloat(utf8.count { $0 == 0x0A }) * 12)
    }
}
