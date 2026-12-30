@testable import WindowAccess
import AppKit
import XCTest
@testable import Interaction
@testable import Scrolling
@testable import Targeting

@MainActor
func checkHintScroll() async throws {
    let window = NSWindow(contentRect:CGRect(x:0,y:0,width:440,height:300),
                          styleMask:[.titled],backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    let scroll = NSScrollView(frame:CGRect(x:20,y:20,width:400,height:180))
    let document = NSView(frame:CGRect(x:0,y:0,width:400,height:600))
    scroll.documentView = document
    window.contentView?.addSubview(scroll)
    func button(_ name: String, _ y: CGFloat, in view: NSView) {
        let control = NSButton(title:name,target:nil,action:nil)
        control.frame = CGRect(x:80,y:y,width:160,height:30)
        view.addSubview(control)
    }
    button("Fixed",240,in:try XCTUnwrap(window.contentView))
    button("Leaving",20,in:document)
    button("Moving",100,in:document)
    button("Entering",200,in:document)
    window.center()
    window.makeKeyAndOrderFront(nil)
    scroll.contentView.scroll(to:.zero)
    window.displayIfNeeded()
    await Task.yield()
    let session = InteractionSession(shortcut:{ _ in "" },openSettings:{},requestPermission:{})
    defer { session.dismiss(); window.close() }
    let screen = try XCTUnwrap(window.screen)
    session.show(screen,hints:true)
    await session.scan?.value
    func choice(_ title: String) -> (String,Hint)? {
        session.canvas.choices.first { $0.1.title.contains(title) }
    }
    let fixed = try XCTUnwrap(choice("Fixed"))
    let moving = try XCTUnwrap(choice("Moving"))
    XCTAssertNotNil(choice("Leaving"))
    XCTAssertNil(choice("Entering"))
    let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,
                                      wheel1:60,wheel2:0,wheel3:0))
    let input = InteractionSession.Interruption.input(try XCTUnwrap(NSEvent(cgEvent:wheel)))
    session.canvas.hover = true
    func move(to y: CGFloat) {
        session.interrupt(input)
        scroll.contentView.scroll(to:CGPoint(x:0,y:y))
        scroll.reflectScrolledClipView(scroll.contentView)
        window.displayIfNeeded()
    }
    move(to:60)
    for _ in 0..<30 {
        if choice("Moving")?.1.center.y == moving.1.center.y+60 { break }
        try await Task.sleep(for:.milliseconds(4))
    }
    XCTAssertEqual(choice("Moving")?.1.center.y,moving.1.center.y+60)
    XCTAssertEqual(choice("Moving")?.0,moving.0)
    XCTAssertEqual(choice("Fixed")?.1.frame,fixed.1.frame)
    XCTAssertNil(choice("Leaving"))
    move(to:80)
    await session.scan?.value
    XCTAssertTrue(session.panel.isVisible && session.canvas.hintMode && session.canvas.hover)
    XCTAssertNotNil(choice("Entering"))
    XCTAssertNil(choice("Leaving"))
    XCTAssertEqual(choice("Fixed")?.0,fixed.0)
    let current = try XCTUnwrap(choice("Moving"))
    XCTAssertEqual(current.0,moving.0)
    XCTAssertEqual(current.1.center.y,moving.1.center.y+80)
    let result = await session.hintScope?.select(current.1,action:.move)
    XCTAssertEqual(result,.pointer)
    move(to:0)
    let pending = session.scan
    session.dismiss()
    await pending?.value
    XCTAssertTrue(session.canvas.choices.isEmpty && !session.panel.isVisible)
}

final class HintScrollTests: XCTestCase {
    @MainActor
    func testAppKitScrollPaneChangesKeepLabelsVisibleAndSelectable() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["YODAKA_UI_CHECKS"] == "1")
        _ = NSApplication.shared
        let screen = NSScreen.screens[0]
        let bounds = screenBounds(screen)
        let app = AXUIElementCreateApplication(getpid())
        let scope = WindowScope(pid:getpid(),screen:bounds,window:app)
        let session = InteractionSession(shortcut:{ _ in "" },openSettings:{},requestPermission:{})
        defer { session.dismiss() }
        var selection: CGPoint?
        session.previewSelection = { selection = $0 }
        session.panel.alphaValue = 0
        session.show(screen,hints:true)
        let canvas = session.canvas
        let items = (0..<40).map { i in
            Hint(element:app,frame:CGRect(x:80+i%8*54,y:110+i/8*42,width:38,height:26),title:"Item \(i)")
        }
        canvas.present(items,in:HintScope(scope))
        let choice = try XCTUnwrap(canvas.choices.first { $0.0 == "5J" })
        let scroll = session.makeScrollSession(manual:false)
        scroll.targets = [0,1].map { i in
            let pane = CGRect(x:i*360,y:50,width:360,height:420)
            return ScrollTarget(scope:scope,focus:nil,element:app,frame:pane,
                                point:CGPoint(x:pane.midX,y:pane.midY),windowBounds:bounds)
        }
        session.scrolling = scroll
        func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
            let key = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:0,windowNumber:session.panel.windowNumber,context:nil,characters:"",
                charactersIgnoringModifiers:"",isARepeat:false,keyCode:code))
            session.panel.keyDown(with:key)
        }
        try press(38)
        try press(48)
        XCTAssertEqual(canvas.scroll?.index,1)
        canvas.layoutSubtreeIfNeeded()
        let patch = CGRect(x:choice.1.frame.minX+4,y:choice.1.frame.minY+4,width:4,height:4)
        let image = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in:patch))
        canvas.cacheDisplay(in:patch,to:image)
        XCTAssertGreaterThan(try XCTUnwrap(image.colorAt(x:1,y:1)).alphaComponent,0.8)
        try press(48,.shift)
        XCTAssertEqual(canvas.scroll?.index,0)
        if NSScreen.screens.count == 1 {
            try press(48,.option)
            XCTAssertEqual(canvas.scroll?.index,0)
            XCTAssertEqual(canvas.choices.count,items.count)
        }
        try press(49)
        XCTAssertTrue(canvas.hover)
        try press(23)
        XCTAssertEqual(canvas.prefix,"5")
        try press(38)
        XCTAssertEqual(selection,quartzPoint(choice.1.center,screen:screen))
        XCTAssertFalse(session.panel.isVisible)

        session.show(screen,hints:true)
        canvas.present(Array(items.prefix(29)),in:HintScope(scope))
        let digit = try XCTUnwrap(canvas.choices.first { $0.0 == "1" })
        try press(18)
        XCTAssertEqual(selection,quartzPoint(digit.1.center,screen:screen))
        XCTAssertFalse(session.panel.isVisible)

        session.toggle(.hints)
        session.scrolling = scroll
        session.toggle(.hints)
        XCTAssertFalse(session.panel.isVisible)
        XCTAssertNil(session.scrolling)
    }

    @MainActor
    func testScrollKeysCanFinishALabelButNeverStartOne() {
        let bounds = CGRect(x:0,y:0,width:1400,height:900)
        let app = AXUIElementCreateApplication(getpid())
        let scope = HintScope(WindowScope(pid:getpid(),screen:bounds,window:app))
        let canvas = Canvas(frame:bounds)
        canvas.grid = Grid(bounds:bounds)
        canvas.hintMode = true
        let buttons = (0..<841).map { i in
            Hint(element:app,frame:CGRect(x:i%30*44,y:i/30*30,width:40,height:22),title:"Item \(i)")
        }
        for count in [29,841] {
            canvas.present(Array(buttons.prefix(count)),in:scope)
            let labels = Set(canvas.choices.map { $0.0 })
            XCTAssertEqual(labels.count,count)
            XCTAssertTrue(labels.allSatisfy { $0.count == (count == 29 ? 1 : 2) })
            XCTAssertTrue(Set(labels.compactMap(\.first)).isDisjoint(with:"JKDUG"))
        }
        canvas.prefix = "A"
        XCTAssertTrue(Set(canvas.choices.map { $0.0 }).isSuperset(of:["AJ","AK","AD","AU","AG"]))
    }

    func testVerticalScrollIgnoresSidewaysInputUntilThePageMovesSideways() throws {
        let app = AXUIElementCreateApplication(getpid())
        let pane = CGRect(x:0,y:0,width:800,height:800)
        let frame = CGRect(x:200,y:300,width:40,height:30)
        var link = Hint(element:app,frame:frame,title:"Link",webRole:"AXLink",webArea:app,webViewport:pane)
        var motion = try XCTUnwrap(WebHintScroll(hints:[link],badges:[frame],at:link.center))
        func wheel(x: Int32, y: Int32) throws {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,wheel1:y,wheel2:x,wheel3:0))
            motion.scroll(try XCTUnwrap(NSEvent(cgEvent:event)))
        }
        try wheel(x:4,y:8)
        XCTAssertEqual(motion.badge(for:link,default:frame),frame.offsetBy(dx:0,dy:8))
        link.frame.origin.y += 8
        motion.observe([link])
        XCTAssertFalse(motion.isPending(link))
        try wheel(x:6,y:18)
        XCTAssertEqual(motion.badge(for:link,default:frame),frame.offsetBy(dx:0,dy:26))
        link.frame = frame.offsetBy(dx:10,dy:26)
        motion.observe([link])
        try wheel(x:3,y:8)
        XCTAssertEqual(motion.badge(for:link,default:frame),frame.offsetBy(dx:13,dy:34))

        // A genuinely horizontal scroller must still follow its controls.
        link.frame = frame
        motion = try XCTUnwrap(WebHintScroll(hints:[link],badges:[frame],at:link.center))
        try wheel(x:20,y:2)
        XCTAssertEqual(motion.badge(for:link,default:frame),frame.offsetBy(dx:20,dy:0))
        link.frame.origin.x += 20
        motion.observe([link])
        XCTAssertEqual(motion.badge(for:link,default:frame),link.frame)
        try wheel(x:12,y:0)
        XCTAssertEqual(motion.badge(for:link,default:frame),frame.offsetBy(dx:32,dy:0))
    }

    @MainActor
    func testAppKitGuideStaysPutAsWideControlsScrollPastIt() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["YODAKA_UI_CHECKS"] == "1")
        _ = NSApplication.shared
        let app = AXUIElementCreateApplication(getpid())
        let bounds = CGRect(x:0,y:0,width:1200,height:800)
        let scope = HintScope(WindowScope(pid:getpid(),screen:bounds,window:app))
        let canvas = Canvas(frame:bounds)
        let panel = Overlay(canvas:canvas)
        panel.setFrame(bounds,display:false)
        defer { panel.orderOut(nil) }
        canvas.grid = Grid(bounds:bounds)
        canvas.hintMode = true
        var field = Hint(element:app,frame:CGRect(x:500,y:680,width:300,height:34),title:"Answer",
                         webRole:"AXTextField",webArea:app,webViewport:bounds)
        canvas.present([field],in:scope)
        canvas.layoutSubtreeIfNeeded()
        let guide = try XCTUnwrap(canvas.subviews.compactMap { $0 as? ShortcutGuideView }.first)
        let start = guide.destination
        XCTAssertEqual(start.midX,bounds.midX,accuracy:0.5)
        canvas.beginWebScroll(at:field.center)
        field.frame.origin.y = start.minY
        canvas.reposition([field],in:scope)
        canvas.layoutSubtreeIfNeeded()
        XCTAssertEqual(guide.destination,start)
        canvas.webScroll = nil
        canvas.present([field],in:scope)
        canvas.layoutSubtreeIfNeeded()
        XCTAssertEqual(guide.destination,start)
        canvas.hintMode = false
        canvas.hintMode = true
        canvas.present([field],in:scope)
        canvas.layoutSubtreeIfNeeded()
        XCTAssertFalse(guide.destination.intersects(field.frame))

        panel.setFrame(CGRect(x:0,y:0,width:800,height:600),display:false)
        canvas.toggleHelp()
        XCTAssertTrue(canvas.bounds.contains(guide.destination))
        XCTAssertGreaterThan(guide.destination.width,start.width)
        canvas.scroll = ScrollDisplay(frame:canvas.bounds,index:1,count:2)
        canvas.layoutSubtreeIfNeeded()
        XCTAssertTrue(canvas.bounds.contains(guide.destination))
    }

    @MainActor
    func testKeyboardScrollKeepsTheLabelOnTheDisplayedWebFrame() throws {
        let app = AXUIElementCreateApplication(getpid())
        let pane = CGRect(x:0,y:0,width:800,height:600)
        let frame = CGRect(x:140,y:260,width:90,height:30)
        var link = Hint(element:app,frame:frame,title:"Link",webRole:"AXLink",webArea:app,webViewport:pane)
        var motion = try XCTUnwrap(WebHintScroll(hints:[link],badges:[frame],at:link.center,in:ScrollDisplay(frame:pane)))
        func step(_ delta: Int32, at time: UInt64) throws {
            let wheel = try XCTUnwrap(ScrollSession.wheel(delta,at:link.center))
            wheel.timestamp = time
            motion.scroll(try XCTUnwrap(NSEvent(cgEvent:wheel)))
        }
        try step(-2,at:1_000_000_000)
        XCTAssertEqual(motion.badge(for:link,default:frame),frame.offsetBy(dx:0,dy:-2))
        try step(-5,at:1_008_333_333)
        try step(-8,at:1_016_666_666)
        XCTAssertEqual(motion.badge(for:link,default:frame),frame.offsetBy(dx:0,dy:-7))
        XCTAssertTrue(motion.isPending(link))
        link.frame.origin.y -= 15
        motion.observe([link])
        XCTAssertEqual(motion.badge(for:link,default:frame),link.frame)
        XCTAssertFalse(motion.isPending(link))
        try step(60,at:1_100_000_000)
        XCTAssertEqual(motion.badge(for:link,default:frame),link.frame.offsetBy(dx:0,dy:60))
    }

    func testTrackpadGestureEndsAtTheTargetAndIgnoresOtherPanes() throws {
        let app = AXUIElementCreateApplication(getpid())
        let pane = CGRect(x:50,y:100,width:500,height:500)
        let frame = CGRect(x:140,y:260,width:90,height:30)
        let link = Hint(element:app,frame:frame,title:"Link",webRole:"AXLink",webArea:app,webViewport:pane)
        let side = pane.offsetBy(dx:500,dy:0)
        let other = Hint(element:app,frame:frame.offsetBy(dx:500,dy:0),title:"Other",webRole:"AXLink",webArea:app,webViewport:side)
        let badges = [frame,other.frame]
        XCTAssertNil(WebHintScroll(hints:[link,other],badges:badges,at:.zero))
        var motion = try XCTUnwrap(WebHintScroll(hints:[link,other],badges:badges,at:link.center))
        func wheel(_ sample: UInt64, _ phase: Int64, _ y: Int32, momentum: Int64 = 0) throws {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:y,wheel2:0,wheel3:0))
            event.timestamp = 1_000_000_000 + sample * 8_333_333
            event.setIntegerValueField(.scrollWheelEventScrollPhase,value:phase)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase,value:momentum)
            motion.scroll(try XCTUnwrap(NSEvent(cgEvent:event)))
        }
        try wheel(0,1,-6)
        XCTAssertEqual(motion.badge(for:link,default:frame),frame.offsetBy(dx:0,dy:-6))
        try wheel(1,2,-6)
        try wheel(2,2,-6)
        let before = try XCTUnwrap(motion.badge(for:link,default:frame))
        // macOS can combine two ticks into one event mid-gesture.
        try wheel(4,2,-12)
        let combined = try XCTUnwrap(motion.badge(for:link,default:frame))
        try wheel(5,2,-6)
        let after = try XCTUnwrap(motion.badge(for:link,default:frame))
        XCTAssertEqual(before.minY-combined.minY,12,accuracy:1)
        XCTAssertEqual(combined.minY-after.minY,6,accuracy:1)
        try wheel(6,4,0)
        XCTAssertEqual(motion.badge(for:link,default:frame),frame.offsetBy(dx:0,dy:-36))
        // Lift and the first momentum event can arrive in the same frame.
        try wheel(6,0,-6,momentum:1)
        let lift = try XCTUnwrap(motion.badge(for:link,default:frame))
        try wheel(7,0,-6,momentum:2)
        let coast = try XCTUnwrap(motion.badge(for:link,default:frame))
        XCTAssertEqual(after.minY-lift.minY,6,accuracy:1)
        XCTAssertEqual(lift.minY-coast.minY,6,accuracy:1)
        try wheel(8,0,0,momentum:3)
        let destination = frame.offsetBy(dx:0,dy:-48)
        XCTAssertEqual(motion.badge(for:link,default:frame),destination)
        XCTAssertEqual(motion.badge(for:other,default:other.frame),other.frame)
        XCTAssertTrue(motion.isPending(link))
        var arrived = link
        arrived.frame = destination
        motion.observe([arrived,other])
        XCTAssertFalse(motion.isPending(arrived))
        XCTAssertEqual(motion.badge(for:arrived,default:frame),destination)
        try wheel(9,1,-200)
        XCTAssertFalse(motion.isVisible(arrived))
        XCTAssertTrue(motion.isVisible(other))
    }

    @MainActor
    func testAppKitTracksScrollBeforeTheBrowserUpdatesAccessibility() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["YODAKA_UI_CHECKS"] == "1")
        _ = NSApplication.shared
        let app = AXUIElementCreateApplication(getpid())
        let screen = NSScreen.screens[0]
        let bounds = screenBounds(screen)
        let scope = HintScope(WindowScope(pid:getpid(),screen:bounds,window:app))
        let session = InteractionSession(shortcut:{ _ in "" },openSettings:{},requestPermission:{})
        session.target = screen
        session.panel.alphaValue = 0
        session.panel.setFrame(screen.frame,display:false)
        session.panel.orderFront(nil)
        session.canvas.grid = Grid(bounds:bounds)
        session.canvas.hintMode = true
        defer { session.dismiss() }
        session.hintScope = scope
        let canvas = session.canvas
        let viewport = CGRect(x:50,y:100,width:500,height:500)
        let link = Hint(element:app,frame:CGRect(x:160,y:330,width:100,height:32),title:"Link",
                        webRole:"AXLink",webArea:app,webViewport:viewport)
        let toolbar = Hint(element:app,frame:CGRect(x:160,y:40,width:80,height:32),title:"Back")
        let fixed = Hint(element:app,frame:CGRect(x:160,y:110,width:80,height:32),title:"Header",
                         webRole:"AXButton",webArea:app,webViewport:viewport)
        var sibling = link
        sibling.identifier = "sibling"
        sibling.frame.origin.x += 160
        canvas.present([link,toolbar,fixed,sibling],in:scope)
        func drawn(at point: CGPoint) -> Bool {
            canvas.layoutSubtreeIfNeeded()
            let rect = CGRect(x:point.x+4,y:point.y+4,width:4,height:4)
            let image = canvas.bitmapImageRepForCachingDisplay(in:rect)!
            canvas.cacheDisplay(in:rect,to:image)
            return (image.colorAt(x:1,y:1)?.alphaComponent ?? 0) > 0.8
        }
        func wheel(_ delta: Int32) throws {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,
                                             wheel1:delta,wheel2:0,wheel3:0))
            event.location = quartzPoint(link.center,screen:screen)
            session.interrupt(.input(try XCTUnwrap(NSEvent(cgEvent:event))))
        }
        XCTAssertTrue(drawn(at:link.frame.origin))
        try wheel(-24)
        XCTAssertTrue(drawn(at:link.frame.offsetBy(dx:0,dy:-24).origin))
        XCTAssertFalse(drawn(at:link.frame.origin))
        try wheel(-25)
        var late = link
        late.frame = link.frame.offsetBy(dx:0,dy:-24)
        canvas.reposition([late,toolbar,fixed,sibling],in:scope)
        XCTAssertTrue(drawn(at:link.frame.offsetBy(dx:0,dy:-49).origin))
        XCTAssertTrue(drawn(at:sibling.frame.offsetBy(dx:0,dy:-49).origin))
        XCTAssertTrue(drawn(at:toolbar.frame.origin))
        XCTAssertTrue(drawn(at:fixed.frame.origin))
        XCTAssertEqual(canvas.choices.first?.1.center,late.center)
        try wheel(26)
        XCTAssertTrue(drawn(at:link.frame.offsetBy(dx:0,dy:-23).origin))

        // A scroll limit can consume the rest of the gesture.
        try wheel(-90)
        for _ in 0..<3 { canvas.reposition([late,toolbar,fixed],in:scope) }
        XCTAssertTrue(drawn(at:late.frame.origin))
        XCTAssertFalse(drawn(at:link.frame.offsetBy(dx:0,dy:-113).origin))

        // A page control may line up with the header while scrolling under it.
        var covered = link
        covered.frame = fixed.frame.offsetBy(dx:0,dy:-1)
        canvas.reposition([covered,toolbar,fixed],in:scope)
        XCTAssertTrue(drawn(at:fixed.frame.origin))
        XCTAssertFalse(canvas.choices.contains { $0.1.identity == link.identity })

        session.cancelSelection()
        session.hintScope = scope
        canvas.present([link,sibling],in:scope)
        let scroll = session.makeScrollSession(manual:false)
        session.scrolling = scroll
        let left = CGRect(x:50,y:100,width:250,height:500)
        scroll.update(.region(frame:left,point:nil,index:0,count:2))
        let own = try XCTUnwrap(ScrollSession.wheel(-30,at:quartzPoint(link.center,screen:screen)))
        let event = try XCTUnwrap(NSEvent(cgEvent:own))
        scroll.update(.moved(wheel:event))
        session.interrupt(.input(event))
        XCTAssertTrue(drawn(at:link.frame.offsetBy(dx:0,dy:-30).origin))
        XCTAssertTrue(drawn(at:sibling.frame.origin))
        XCTAssertFalse(drawn(at:link.frame.origin))

        // The page and a pinned side pane can share the same web viewport.
        scroll.targets = [left,viewport].map { pane in
            ScrollTarget(scope:scope.window,focus:nil,element:app,frame:pane,
                         point:CGPoint(x:pane.midX,y:pane.midY),windowBounds:bounds,web:true)
        }
        let tab = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
            timestamp:0,windowNumber:session.panel.windowNumber,context:nil,characters:"\t",
            charactersIgnoringModifiers:"\t",isARepeat:false,keyCode:48))
        session.panel.keyDown(with:tab)
        let right = try XCTUnwrap(ScrollSession.wheel(-26,at:quartzPoint(sibling.center,screen:screen)))
        scroll.update(.moved(wheel:try XCTUnwrap(NSEvent(cgEvent:right))))
        XCTAssertTrue(drawn(at:sibling.frame.offsetBy(dx:0,dy:-26).origin))
        XCTAssertTrue(drawn(at:link.frame.origin))
    }
}
