import AppKit

struct RexLinks {
    private let cli: URL
    private let content: String

    private struct Output: Decodable { let content: String; let eof: Bool }
    private struct ProcessInfo: Decodable {
        struct Program: Decodable { let name: String; let pid: pid_t }
        let foreground: Program?
    }

    // Rex exposes the visible text and its geometry via AX, but only its terminal
    // output preserves OSC 8 destinations. Never use the caller's pane or host.
    static func capture(pid: pid_t) -> RexLinks? {
        guard let app = NSRunningApplication(processIdentifier: pid),
              app.bundleIdentifier == "com.superlogical.rex", app.isActive,
              let bundle = app.bundleURL, bundle.path == "/Applications/Rex.app",
              !Task.isCancelled else { return nil }

        let cli = bundle.appendingPathComponent("Contents/Helpers/Rex Server.rex/Contents/MacOS/rex")
        guard let output: Output = call(cli, ["format", #"{"format":"vt","max_bytes":524288}"#]),
              output.eof else { return nil }
        return RexLinks(cli: cli, content: output.content)
    }

    func targets(in text: String, offset: Int) -> [TextLink] {
        Self.extract(content, in: text, offset: offset, codexPID: foregroundCodex)
    }

    private var foregroundCodex: pid_t? {
        guard !Task.isCancelled, let process: ProcessInfo = Self.call(cli, ["process"]),
              let app = process.foreground, app.name == "codex" else { return nil }
        return app.pid
    }

    private static func call<T: Decodable>(_ cli: URL, _ arguments: [String]) -> T? {
        let rex = Process()
        rex.executableURL = cli
        rex.arguments = ["--autostart=false", "--timeout", "400ms", "block", "call"] + arguments
        rex.environment = ["HOME": NSHomeDirectory()]
        rex.standardInput = FileHandle.nullDevice
        rex.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        rex.standardOutput = pipe
        do {
            try rex.run()
            let data = try pipe.fileHandleForReading.readToEnd()
            rex.waitUntilExit()
            guard !Task.isCancelled, rex.terminationStatus == 0, let data else { return nil }
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            return nil
        }
    }

    // Rex emits OSC 8 links, SGR styles and cursor-forward runs for blank cells.
    private static let token = try! NSRegularExpression(
        pattern: #"\x1b\]8;[^;\x07\x1b]*;([^\x07\x1b]*)(?:\x07|\x1b\\)|\x1b\[[0-9;:]*m|\x1b\[([0-9]*)C|([^\r\n\x1b ]+)| +|\r?\n"#)

    static func extract(_ terminal: String, in text: String, offset: Int = 0,
                        codexPID: @autoclosure () -> pid_t? = nil) -> [TextLink] {
        let strip = CodexTabStrip(screen: text)
        guard strip != nil || terminal.contains("\u{1b}]8;") else { return [] }
        let source = terminal as NSString
        let plain = NSMutableString(string: "\n")
        var links = [TextLink]()
        var address: URL?
        var start: Int?
        var spaces = 0
        var cursor = 0

        func finishRun() {
            if let address, let start {
                links.append(TextLink(target: .url(address), range: NSRange(location: start, length: plain.length - start)))
            }
            start = nil
        }

        for part in token.matches(in: terminal, range: NSRange(location: 0, length: source.length)) {
            guard !Task.isCancelled, part.range.location == cursor else { return [] }
            cursor = part.range.upperBound
            if part.range(at: 1).location != NSNotFound {
                finishRun()
                address = TextLink.terminalURL(source.substring(with: part.range(at: 1)))
            } else if part.range(at: 2).location != NSNotFound {
                let count = source.substring(with: part.range(at: 2))
                guard let n = Int(count.isEmpty ? "1" : count), n <= 4096 else { return [] }
                spaces += max(1, n)
            } else if part.range(at: 3).location != NSNotFound {
                // AX omits trailing blanks but preserves the gaps between words.
                guard spaces <= 4096, plain.length < 1_048_576 else { return [] }
                if spaces > 0 { plain.append(String(repeating: " ", count: spaces)); spaces = 0 }
                if start == nil { start = plain.length }
                plain.append(source.substring(with: part.range))
            } else if source.character(at: part.range.location) == 32 {
                spaces += part.range.length
            } else if source.character(at: part.range.location) != 0x1b {
                finishRun()
                plain.append("\n")
                spaces = 0
            }
        }
        finishRun()
        guard cursor == source.length, strip != nil || !links.isEmpty else { return [] }

        // Match the whole visible AX viewport once, including row boundaries.
        // The CLI may also return scrollback or the contents of a different pane.
        let viewport = "\n" + text + "\n"
        plain.append("\n")
        let match = plain.range(of: viewport, options: .literal)
        guard match.location != NSNotFound,
              match == plain.range(of: viewport, options: [.literal, .backwards]) else { return [] }
        var targets = [TextLink]()
        if let strip, match.location == 0, terminal.contains("\u{1b}["), let pid = codexPID() {
            targets = strip.targets(pid: pid, offset: offset)
        }
        for link in links {
            guard link.range.location > match.location, link.range.upperBound < match.upperBound else { continue }
            let location = link.range.location - match.location - 1 + offset
            targets.append(TextLink(target: link.target, range: NSRange(location: location, length: link.range.length)))
        }
        return targets
    }
}
