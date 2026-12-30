import AppKit
import Keyboard
import Targeting

// Keep label slots independently of the short-lived scan cache. A slot never
// stores the frame or action to execute: those always come from the new scan.
struct HintLabels {
    static let alphabet = Array("ASDFJKL;GHQWERTYUIOPZXCVBNM,.")
    static let scrollKeys = "JKDUG"
    private static let initials = alphabet.filter { !scrollKeys.contains($0) } + Array("12345")
    private static let digits: [UInt16:Character] = [18:"1",19:"2",20:"3",21:"4",23:"5"]
    static let limit = initials.count * alphabet.count

    static func character(for code: UInt16) -> Character? {
        KeyLayout.character(for:code) ?? digits[code]
    }

    static func code(_ index: Int, total: Int, inGrid: Bool = false) -> String {
        let first = inGrid ? alphabet : initials
        if total <= first.count { return String(first[index]) }
        return String([first[index / alphabet.count],alphabet[index % alphabet.count]])
    }

    private struct Snapshot {
        let scope: HintScope
        let slots: [Hint.Identity:Int]
    }
    private var recent = [Snapshot]()

    mutating func assign(_ hints: [Hint], in scope: HintScope, preview: Bool, twoKeys: Bool) -> [String]? {
        let capacity = twoKeys ? HintLabels.limit : HintLabels.alphabet.count
        let previous = recent.first { $0.scope == scope }?.slots.filter { $0.value < capacity } ?? [:]
        let identities = hints.prefix(HintLabels.limit).map(\.identity)
        if identities.isEmpty { return [] }
        let present = Set(identities)
        let reserved = Set(previous.values)
        // A preview must leave room for known controls that haven't arrived yet.
        // Only the final pass may recycle a departed control's slot.
        var available = (0..<capacity).filter { !reserved.contains($0) }
        if !preview {
            available += previous.filter { !present.contains($0.key) }.values.sorted()
        }
        var free = available.makeIterator()
        var next = preview ? previous : [:]
        var codes = [String]()
        for id in identities {
            guard let slot = previous[id] ?? free.next() else { return nil }
            next[id] = slot
            codes.append(HintLabels.code(slot,total:capacity))
        }
        recent.removeAll { $0.scope == scope }
        recent.insert(Snapshot(scope:scope,slots:next),at:0)
        if recent.count > 8 { recent.removeLast() }
        return codes
    }
}
