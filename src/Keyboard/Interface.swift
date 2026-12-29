/// Physical ANSI keys shared by shortcut recording, grid navigation and label entry.
package enum KeyLayout {
    private static let rows = [Array("QWERTYUIOP"), Array("ASDFGHJKL;"), Array("ZXCVBNM,./")]
    private static let codes: [[UInt16]] = [
        [12,13,14,15,17,16,32,34,31,35],
        [0,1,2,3,5,4,38,40,37,41],
        [6,7,8,9,11,45,46,43,47,44]
    ]
    private static let positions = Dictionary(uniqueKeysWithValues: codes.enumerated().flatMap { row, keys in
        keys.enumerated().map { column, code in (code, (row, column)) }
    })

    package static var rowCount: Int { rows.count }
    package static var columnCount: Int { rows[0].count }

    package static func position(of code: UInt16) -> (row: Int, column: Int)? { positions[code] }
    package static func character(row: Int, column: Int) -> Character { rows[row][column] }
    package static func character(for code: UInt16) -> Character? {
        positions[code].map { rows[$0.0][$0.1] }
    }
}
