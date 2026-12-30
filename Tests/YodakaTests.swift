import AppKit
import XCTest
@testable import Interaction
@testable import Yodaka

final class YodakaTests: XCTestCase {
    @MainActor func testShortcuts() { checkShortcuts() }
    @MainActor func testNativeControls() { checkNativeControls() }
    @MainActor func testScrolling() { checkScrolling() }
    @MainActor func testTextLinks() { checkTextLinks() }
    @MainActor func testScan() async { await checkScan() }
    @MainActor func testBadges() { checkBadges() }
    @MainActor func testRows() async { await checkRows() }
    @MainActor func testLabels() { checkHintLabels() }
    @MainActor func testZoom() { checkZoomPage() }

    @MainActor
    func testAppKit() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["YODAKA_UI_CHECKS"] == "1")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let app = Controller()
        app.checkSettings()
        app.interaction.check()
        await app.checkSettingsSelection()
        try await checkSelectionAfterDisablingControl()
        try await checkHintScroll()
        await app.checkTextAreaLinks()
    }
}
