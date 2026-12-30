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

    // Expanding a single key into 29 pairs makes room for 28 more controls.
    private static func prefixCount(_ total: Int, initials: Int) -> Int {
        let extra = alphabet.count - 1
        return (max(0,total - initials) + extra - 1) / extra
    }

    static func code(_ index: Int, total: Int, inGrid: Bool = false) -> String {
        let first = inGrid ? alphabet : initials
        if index < first.count {
            let singles = first.count - prefixCount(total,initials:first.count)
            return index < singles ? String(first[index]) : String([first[index],alphabet[0]])
        }
        // Expand from the end, keeping the first suffix for the original target.
        let extra = alphabet.count - 1
        let offset = index - first.count
        return String([first[first.count - 1 - offset / extra],alphabet[1 + offset % extra]])
    }

    private struct Snapshot {
        let scope: HintScope
        let slots: [Int:Hint.Identity]
    }
    private var recent = [Snapshot]()

    mutating func assign(_ hints: [Hint], in scope: HintScope, preview: Bool) -> [Hint.Identity:String] {
        let identities = hints.prefix(Self.limit).map(\.identity)
        guard !identities.isEmpty else { return [:] }
        let prefixes = Self.prefixCount(identities.count,initials:Self.initials.count)
        let singles = Self.initials.count - prefixes
        let capacity = singles + prefixes * Self.alphabet.count
        let previous = recent.first { $0.scope == scope }?.slots ?? [:]
        var unassigned = Set(identities)
        var next = [Int:Hint.Identity]()
        var free = [Int]()
        // Keep existing pairs only if every available single key can still be used.
        for range in [0..<singles,singles..<capacity] {
            var remaining = identities.count - range.lowerBound
            var reusable = [Int]()
            for slot in range {
                guard let id = previous[slot] else { free.append(slot); continue }
                if remaining > 0, unassigned.remove(id) != nil {
                    next[slot] = id
                    remaining -= 1
                } else {
                    reusable.append(slot)
                }
            }
            free += reusable
        }
        for (slot,id) in zip(free,identities.filter(unassigned.contains)) {
            next[slot] = id
        }
        var codes = [Hint.Identity:String]()
        for (slot,id) in next {
            codes[id] = Self.code(slot,total:identities.count)
        }
        if preview {
            // An unseen control can still arrive in a later batch.
            for (slot,id) in previous where next[slot] == nil && codes[id] == nil {
                next[slot] = id
            }
        }
        recent.removeAll { $0.scope == scope }
        recent.insert(Snapshot(scope:scope,slots:next),at:0)
        if recent.count > 8 { recent.removeLast() }
        return codes
    }
}
