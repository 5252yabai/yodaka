import Foundation

// Codex renders the strip on the first row, either in a split pane or at full width.
// Only the layout identifies controls. The individual toolbar icons have no URLs.
struct CodexTabStrip {
    private let bar: String
    private let ranges: [NSRange]

    init?(screen: String) {
        guard let newline = screen.firstIndex(of: "\n") else { return nil }
        let row = screen[..<newline]
        if row.last == "‹", row.count >= 4, row.dropLast().allSatisfy({ $0 == " " }) {
            bar = String(row)
            ranges = [NSRange(location: row.utf16.count - 1, length: 1)]
            return
        }
        guard row.hasSuffix("  ›") else { return nil }
        let next = screen[screen.index(after: newline)...].prefix { !$0.isNewline }
        let strip: Substring
        if let divider = row.lastIndex(of: "│") {
            guard next.contains("│") else { return nil }
            strip = row[row.index(after: divider)...]
        } else {
            // The full-width chooser leaves a blank row under an empty strip.
            guard row.contains("×") || next.allSatisfy(\.isWhitespace) else { return nil }
            strip = row
        }

        var words = strip.split(separator: " ")[...]
        var regions = [Substring]()
        // The overflow control is flush left. Tab titles have a one-cell inset.
        if words.first?.startIndex == strip.startIndex {
            guard words.first == "‹" else { return nil }
            regions.append(words.removeFirst())
        }
        if let lastClose = words.lastIndex(of: "×") {
            var title = words.startIndex
            for i in words.startIndex...lastClose where words[i] == "×" {
                let close = words[i]
                // Two padded cells and an empty column separate adjacent tabs.
                guard i == lastClose || strip[close.endIndex...].hasPrefix("   ") else { continue }
                guard title < i else { return nil }
                regions.append(strip[words[title].startIndex..<words[i - 1].endIndex])
                regions.append(close)
                title = i + 1
            }
            words = words[(lastClose + 1)...]
        }
        // Every compact control after the tabs is a separate click target.
        guard words.count >= 2, words.allSatisfy({ word in
            guard let glyph = word.first, word.count == 1 else { return false }
            return glyph.isSymbol || glyph.isPunctuation
        }) else { return nil }
        regions.append(contentsOf: words)
        bar = String(strip)
        ranges = regions.map { NSRange($0.startIndex..<$0.endIndex, in: screen) }
    }

    func targets(pid: pid_t, offset: Int) -> [TextLink] {
        ranges.map { range in
            TextLink(target: .terminal(pid, context: bar),
                     range: NSRange(location: offset + range.location, length: range.length))
        }
    }
}
