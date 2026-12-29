import AppKit
import Keyboard

struct Grid {
    var bounds: CGRect
    var history: [CGRect] = []
    var rect: CGRect { history.last ?? bounds }
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    var divisible: Bool { rect.width >= CGFloat(count) && rect.height >= CGFloat(KeyLayout.rowCount) }
    var count: Int { history.isEmpty ? KeyLayout.columnCount : 4 }
    func cell(_ row: Int, _ col: Int) -> CGRect {
        let w = rect.width / CGFloat(count), h = rect.height / CGFloat(KeyLayout.rowCount)
        return CGRect(x: rect.minX + CGFloat(col)*w, y: rect.minY + CGFloat(row)*h, width: w, height: h)
    }
    @discardableResult mutating func select(_ key: UInt16) -> Bool {
        guard divisible, let position = KeyLayout.position(of:key), position.column < count else { return false }
        history.append(cell(position.row,position.column))
        return true
    }
    mutating func move(_ dx: CGFloat, _ dy: CGFloat) {
        let x = min(max(center.x + dx, 0), bounds.width - 1)
        let y = min(max(center.y + dy, 0), bounds.height - 1)
        history.append(CGRect(x:x, y:y, width:0, height:0))
    }
}
