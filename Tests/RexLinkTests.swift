import XCTest
@testable import Targeting

final class RexLinkTests: XCTestCase {
    private let url = "https://example.invalid/releases/v1.4.2"
    private let title = "v1.4.2 배포 완료"

    private func link(_ title: String, to url: String) -> String {
        "\u{1b}]8;;\(url)\u{1b}\\\(title)\u{1b}]8;;\u{1b}\\"
    }

    func testOnlyLinkedTitleGetsALabel() throws {
        let text = "\n\n   \(title)\n\n   Plain text\n"
        let terminal = "\r\n\r\n   \u{1b}[0m\u{1b}[4m\u{1b}[38;5;12m\u{1b}]8;;\(url)\u{1b}\\"
            + "\(title)\u{1b}[0m\r\n\r\n\u{1b}]8;;\u{1b}\\   \u{1b}[4mPlain text\u{1b}[0m\r\n"
        let links = RexLinks.extract(terminal, in: text)
        XCTAssertEqual(links.count, 1)
        let result = try XCTUnwrap(links.first)
        XCTAssertEqual(result.url?.absoluteString, url)
        XCTAssertEqual(result.range, (text as NSString).range(of: title))
    }

    func testDuplicateTitlesKeepTheirOwnAddressesAndUTF16Positions() {
        let text = "🐦  \(title) · \(title)"
        let first = link("v1.4.2\u{1b}[1C배포\u{1b}[1C완료", to: url)
        let terminal = "old\r\n🐦\u{1b}[2C\(first) · \(link(title, to: url + "?a=1;b=2"))      \r\nmore"
        let links = RexLinks.extract(terminal, in: text, offset: 25)
        XCTAssertEqual(links.map({ $0.url?.absoluteString }), [url, url + "?a=1;b=2"])
        XCTAssertEqual(links.map(\.range.location), [25 + "🐦  ".utf16.count, 25 + "🐦  \(title) · ".utf16.count])
        XCTAssertEqual(links.map(\.range.length), [title.utf16.count, title.utf16.count])
    }

    func testStylesDoNotSplitTheTitleOrIncludeOffscreenLinks() {
        let formatted = "\u{1b}]8;id=1;\(url)\u{7}v1.4.2 \u{1b}[4m배포\u{1b}[0m 완료\u{1b}]8;;\u{7}"
        let terminal = link("old", to: url + "/old") + "\n" + formatted + "\n" + link("next", to: url + "/next")
        let expected = TextLink(target: .url(URL(string: url)!), range: NSRange(location: 0, length: title.utf16.count))
        XCTAssertEqual(RexLinks.extract(terminal, in: title), [expected])
    }

    func testCodexFileLinkGetsOneLabelBesideAnIdenticalCodeSpan() throws {
        let name = "check-module.swift"
        let path = "file:///project/scripts/\(name)"
        let prefix = "📝 커스텀 룰은 "
        let text = prefix + name + " · " + name
        let terminal = prefix + "\u{1b}[4m" + link(name + "\u{1b}[0m", to: path) + " · " + name
        let links = RexLinks.extract(terminal, in: text)
        XCTAssertEqual(links.count, 1)
        let file = try XCTUnwrap(links.first)
        XCTAssertEqual(file.url?.absoluteString, path)
        XCTAssertEqual(file.range, (text as NSString).range(of: name))
        let moved = terminal.replacingOccurrences(of: "/scripts/", with: "/other/")
        XCTAssertFalse(RexLinks.extract(moved, in: text).contains(file))
        XCTAssertNil(TextLink.webURL(path))
        XCTAssertTrue(TextLink.extract(path).isEmpty)
    }

    func testFileSelectionClicksInTheTerminalAndWebSelectionOpensTheBrowser() throws {
        let file = try XCTUnwrap(RexLinks.extract(link(title, to: "file:///project/main.swift"), in: title).first)
        let web = try XCTUnwrap(RexLinks.extract(link(title, to: url), in: title).first)
        var opened = [URL]()
        func open(_ address: URL) -> Bool { opened.append(address); return true }
        for action in [HintScope.Action.click, .doubleClick, .move, .rightClick] {
            XCTAssertEqual(file.select(action, open: open), .pointer)
        }
        XCTAssertEqual(web.select(.move, open: open), .pointer)
        XCTAssertEqual(web.select(.rightClick, open: open), .pointer)
        XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(web.select(.click, open: open), .handled)
        XCTAssertEqual(opened, [try XCTUnwrap(web.url)])
    }

    func testDifferentOrAmbiguousViewportProducesNoLinks() {
        let row = link(title, to: url)
        XCTAssertTrue(RexLinks.extract("old\n\(row)", in: "new\n\(title)").isEmpty)
        XCTAssertTrue(RexLinks.extract("\(row)\n\(row)", in: title).isEmpty)
        XCTAssertTrue(RexLinks.extract("\(row)!", in: title).isEmpty)
        XCTAssertTrue(RexLinks.extract("  \(row)", in: title).isEmpty)
        XCTAssertTrue(RexLinks.extract("\u{1b}[2J\(row)", in: title).isEmpty)
        XCTAssertTrue(RexLinks.extract("\u{1b}[999999999C\(row)", in: title).isEmpty)
        for unsupported in ["file://server/tmp/x", "file:relative", "https://user:pass@example.invalid", "javascript:alert(1)"] {
            XCTAssertTrue(RexLinks.extract(link(title, to: unsupported), in: title).isEmpty)
        }
    }

    func testChangedDestinationInvalidatesEarlierLink() throws {
        let original = try XCTUnwrap(RexLinks.extract(link(title, to: url), in: title).first)
        let updated = RexLinks.extract(link(title, to: url + "/new"), in: title)
        XCTAssertEqual(updated.count, 1)
        XCTAssertFalse(updated.contains(original))
    }

    func testCodexTabStripWithoutAnyLinks() throws {
        let screen = "🐦 2 × 3 │ check-module.swift ×                 +  ›\n계산  │ 1 let math = \"4 × 3\"\n      │ esc close · o open"
        let terminal = screen.replacingOccurrences(of: " check-module.swift × ", with:
            "\u{1b}[1m\u{1b}[48;2;99;168;248m check-module.swift × \u{1b}[0m")
        let buttons = RexLinks.extract(terminal, in: screen, offset: 17, codexPID: 12)
        XCTAssertEqual(buttons.map { (screen as NSString).substring(with: NSRange(location: $0.range.location - 17, length: $0.range.length)) },
                       ["check-module.swift", "×", "+", "›"])
        for button in buttons {
            XCTAssertEqual(button.select(.click) { _ in XCTFail("Must send a click to the terminal"); return false }, .pointer)
        }
    }

    func testCodexTabsAndFileLinkKeepSeparateLabels() throws {
        let left = "› 앞쪽 ×  🐦 "
        let tab1 = " 한글 예제.swift   × "
        let tab2 = " check-mo…le.swift × "
        let rest = "     +  ›\ncheck-module.swift │ 1 let size = 2 × 3"
        let screen = left + "│" + tab1 + " " + tab2 + rest
        let terminal = left + "│\u{1b}[48;2;60;62;78m" + tab1 + "\u{1b}[0m \u{1b}[1m\u{1b}[48;2;99;168;248m"
            + tab2 + "\u{1b}[0m" + rest.replacingOccurrences(of: "check-module.swift",
                with: link("check-module.swift", to: "file:///project/check-module.swift"))
        let matches = RexLinks.extract(terminal, in: screen, codexPID: 12)
        XCTAssertEqual(matches.map { (screen as NSString).substring(with: $0.range) },
                       ["한글 예제.swift", "×", "check-mo…le.swift", "×", "+", "›", "check-module.swift"])
        XCTAssertEqual(matches.dropFirst().first?.range.location, (left + "│" + tab1).utf16.count - 2)
        let file = try XCTUnwrap(matches.last)
        XCTAssertEqual(file.url?.lastPathComponent, "check-module.swift")
        XCTAssertEqual(RexLinks.extract(terminal, in: screen), [file])
    }

    func testReplacingATabOrRestartingCodexInvalidatesAllTabStripActions() throws {
        func buttons(_ file: String, pid: Int32) -> [TextLink] {
            let screen = "  │ \(file) ×    +  ›\n  │ 1 hello"
            let vt = "  │\u{1b}[48;2;99;168;248m \(file) × \u{1b}[0m   +  ›\n  │ 1 hello"
            return RexLinks.extract(vt, in: screen, codexPID: pid)
        }
        let original = buttons("a.swift", pid: 2)
        XCTAssertEqual(original.count, 4)
        XCTAssertTrue(original.allSatisfy { !buttons("b.swift", pid: 2).contains($0) })
        XCTAssertTrue(original.allSatisfy { !buttons("a.swift", pid: 3).contains($0) })
    }

    func testOrdinaryCrossesAndUnverifiedTabBarsHaveNoCloseButton() {
        for screen in ["│ file.swift ×\n│ esc close", "│ file ×    +  ›\nbody",
                       "example\n│ file.swift ×    +  ›\n│ esc close", "│ file ×   +  ›\n│ example"] {
            XCTAssertTrue(RexLinks.extract(screen, in: screen, codexPID: 2).isEmpty)
        }
        let plain = "│ file ×    +  ›\n│ 1 hello"
        let vt = "│\u{1b}[48;2;99;168;248m file × \u{1b}[0m   +  ›\n│ 1 hello"
        XCTAssertTrue(RexLinks.extract(vt, in: plain + "!", codexPID: 2).isEmpty)
        XCTAssertTrue(RexLinks.extract("scrollback\n" + vt, in: plain, codexPID: 2).isEmpty)
        XCTAssertTrue(RexLinks.extract(vt, in: plain).isEmpty)
    }

    func testCrossInTheFileNameDoesNotCloseTheTab() {
        let name = " size ×  3.txt "
        let screen = "│\(name)×    +  ›\n│ 1 hello"
        let vt = "│\u{1b}[48;2;60;62;78m\(name)\u{1b}[0m\u{1b}[48;2;83;85;99m× \u{1b}[0m   +  ›\n│ 1 hello"
        let matches = RexLinks.extract(vt, in: screen, codexPID: 2)
        XCTAssertEqual(matches.map { (screen as NSString).substring(with: $0.range) }, ["size ×  3.txt", "×", "+", "›"])
    }

    func testNarrowCodexSidebarWithoutPaneDivider() {
        let screen = " check-module.swift ×                                                     +  ›\n 1 import Foundation"
        let terminal = "\u{1b}[0m\u{1b}[1m\u{1b}[7m check-module.swift × \u{1b}[52C\u{1b}[0m+\u{1b}[2C›\r\n 1 import Foundation"
        XCTAssertEqual(RexLinks.extract(terminal, in: screen, codexPID: 12).map { (screen as NSString).substring(with: $0.range) },
                       ["check-module.swift", "×", "+", "›"])
    }

    func testCodexNavigationAndToolbarItemsWithoutAnIconList() {
        for (bar, labels) in [
            ("‹  sam….swift ×     › +  ›", ["‹", "sam….swift", "×", "›", "+", "›"]),
            ("   src.swift ×   lib.swift ×   ◇  +  ›", ["src.swift", "×", "lib.swift", "×", "◇", "+", "›"]),
            ("   src.swift ×   +  …  ›", ["src.swift", "×", "+", "…", "›"]),
            ("              +  ›", ["+", "›"]),
            ("                    ‹", ["‹"])
        ] {
            let screen = bar + "\n\n Open in sidebar"
            let terminal = "\u{1b}[0m" + screen
            XCTAssertEqual(RexLinks.extract(terminal, in: screen, codexPID: 12).map { (screen as NSString).substring(with: $0.range) }, labels)
        }
    }

    func testOrdinaryTerminalContentDoesNotRequestCodexOrCreateButtons() {
        var lookups = 0
        func foreground() -> Int32? { lookups += 1; return 10 }
        for text in ["   +  ›\n│ fake", "  │ sentence ending in +  ›\n  │ 2", "➜ open   +  ›\n hello",
                     "body\n│ bar ×   +  ›", "│ source ×   +  ›\nno divider here",
                     "   ‹ file.swift\nsecond", "value = 2 × 3 +  ›\n code"] {
            let result = RexLinks.extract("\u{1b}[0m" + text, in: text, codexPID: foreground())
            XCTAssertTrue(result.isEmpty, text)
        }
        XCTAssertEqual(lookups, 0)
    }
}
