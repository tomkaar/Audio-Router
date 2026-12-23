/// Columns, aligned with spaces: a header row, then one row per item.
///
/// Widths count characters of the plain text; colour is added after padding, so escape codes never shift a column.
/// The last column isn't padded (no trailing spaces).
struct Table: Equatable {
    struct Cell: Equatable {
        var text: String
        var paint: Style.Paint = .none

        init(_ text: String, _ paint: Style.Paint = .none) {
            self.text = text
            self.paint = paint
        }
    }

    var header: [String]
    var rows: [[Cell]]

    func render(_ style: Style) -> [String] {
        let all = [header.map { Cell($0, .dim) }] + rows
        let widths = header.indices.map { column in all.map { $0[column].text.count }.max() ?? 0 }
        return all.map { row in
            row.indices.map { column in
                let cell = row[column]
                let isLast = column == row.count - 1
                let padding = isLast ? "" : String(repeating: " ", count: widths[column] - cell.text.count)
                return style.paint(cell.text, cell.paint) + padding
            }
            .joined(separator: "  ")
        }
    }
}
