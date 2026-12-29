import AppKit
import Keyboard
import Scrolling
import Targeting
import XCTest

final class ModuleTests: XCTestCase {
    func testLabelsAndGridUseTheSamePhysicalKeys() {
        let codes = (0...127).compactMap { code -> UInt16? in
            let key = UInt16(code)
            guard let position = KeyLayout.position(of:key) else {
                XCTAssertNil(KeyLayout.character(for:key))
                return nil
            }
            XCTAssertEqual(KeyLayout.character(for:key),
                           KeyLayout.character(row:position.row,column:position.column))
            return key
        }
        XCTAssertEqual(codes.count,KeyLayout.rowCount * KeyLayout.columnCount)
        XCTAssertEqual(KeyLayout.character(for:0),"A")
    }

    @MainActor
    func testCancelledSearchDoesNotPublishTargets() async {
        let finder = TargetFinder(firstBatchSize:30)
        let search = Task { @MainActor in
            await finder.search(pid:getpid(),screen:.zero,mode:.hints,switchedAt:nil) { _ in
                XCTFail("A closed panel must not receive a late batch")
            }
        }
        search.cancel()
        await search.value
    }

    @MainActor
    func testEscapeClosesScrollingBeforeRegionsArrive() throws {
        var closed = false
        let session = ScrollSession(activeScreen:{ nil }) { event in
            if case .close = event { closed = true }
        }
        let escape = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:0,context:nil,characters:"\u{1B}",charactersIgnoringModifiers:"\u{1B}",isARepeat:false,keyCode:53))
        session.handle(escape)
        XCTAssertTrue(closed)
    }
}

@MainActor
func checkSelectionAfterDisablingControl() async throws {
    let window = NSWindow(contentRect:CGRect(x:0,y:0,width:400,height:180),
                          styleMask:[.titled],backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    let button = NSButton(title:"Select",target:nil,action:nil)
    button.frame = CGRect(x:100,y:60,width:200,height:60)
    window.contentView?.addSubview(button)
    window.center()
    window.makeKeyAndOrderFront(nil)
    window.displayIfNeeded()
    defer { window.close() }
    await Task.yield()
    let screen = try XCTUnwrap(window.screen)
    let number = try XCTUnwrap(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32)
    let bounds = CGDisplayBounds(number)
    let center = CGPoint(x:window.frame.midX-screen.frame.minX,y:screen.frame.maxY-window.frame.midY)
    let finder = TargetFinder(firstBatchSize:30)
    defer { finder.invalidate() }
    var match: (Hint,HintScope)?
    await finder.search(pid:getpid(),screen:bounds,mode:.hints,switchedAt:nil) { change in
        if case let .ready(hints,scope,_) = change, let target = hints.first(where:{ $0.frame.contains(center) }) {
            match = (target,scope)
        }
    }
    let (target,scope) = try XCTUnwrap(match)
    let before = await scope.select(target,action:.move)
    XCTAssertEqual(before,.pointer)
    button.isEnabled = false
    let after = await scope.select(target,action:.move)
    XCTAssertEqual(after,.changed)
}
