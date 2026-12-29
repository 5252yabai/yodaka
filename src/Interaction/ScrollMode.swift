import AppKit
import Scrolling
import Targeting

extension InteractionSession {
    func toggleScroll() {
        if scrolling != nil { panel.orderOut(nil); return }
        guard let screen = panel.isVisible ? target : NSScreen.main,
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let manual = panel.isVisible && !canvas.hintMode && !canvas.grid.history.isEmpty
            ? quartzPoint(canvas.snap?.center ?? canvas.grid.center,screen:screen) : nil
        finder.invalidate()
        clearSelection()
        target = screen
        let session = makeScrollSession(manual:manual != nil)
        scrolling = session
        panel.setFrame(screen.frame,display:false,animate:false)
        canvas.scroll = ScrollDisplay()
        panel.makeKeyAndOrderFront(nil)
        guard pid != getpid() else { canvas.notice = "스크롤할 창을 먼저 선택하세요"; return }
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
            canvas.notice = "스크롤하려면 손쉬운 사용 권한을 허용하세요"
            return
        }
        let bounds = screenBounds(screen)
        scan = Task { await session.start(pid:pid,bounds:bounds,at:manual) }
    }

    func makeScrollSession(manual: Bool) -> ScrollSession {
        ScrollSession(activeScreen:{ [weak self] in
            guard let self, self.panel.isKeyWindow else { return nil }
            return self.target
        }) { [weak self] event in
            guard let self else { return }
            switch event {
            case .region(let frame, let point, let index, let count):
                self.canvas.notice = ""
                self.canvas.scroll = ScrollDisplay(frame:frame,point:point,index:index,count:count)
            case .moved:
                self.lastScroll = .now
            case .close:
                self.dismiss()
            case .noWindow:
                self.canvas.notice = "스크롤할 창을 찾지 못했습니다"
            case .unavailable:
                self.canvas.notice = manual ? "현재 창 안의 지점을 선택하세요" : "영역을 찾지 못했습니다 · \(self.shortcut(.grid))로 지점 지정"
            }
        }
    }
}
