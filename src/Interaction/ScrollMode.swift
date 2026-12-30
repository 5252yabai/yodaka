import AppKit
import Scrolling
import Targeting

extension InteractionSession {
    func showScroll(on screen: NSScreen) {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let manual = panel.isVisible && !canvas.hintMode && !canvas.grid.history.isEmpty
            ? quartzPoint(canvas.snap?.center ?? canvas.grid.center,screen:screen) : nil
        finder.invalidate()
        clearSelection()
        target = screen
        panel.setFrame(screen.frame,display:false,animate:false)
        canvas.scroll = ScrollDisplay()
        panel.makeKeyAndOrderFront(nil)
        startScrolling(pid:pid,on:screen,at:manual)
    }

    func scrollFromHints(_ event: NSEvent, on screen: NSScreen) {
        guard !event.isARepeat else { return }
        if scrolling == nil, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            startScrolling(pid:pid,on:screen,at:nil)
        }
        if scrollSearch != nil {
            pendingScrollKeys.append(event)
        } else {
            scrolling?.handle(event)
        }
    }

    func stopScrollInput() {
        pendingScrollKeys.removeAll()
        scrolling?.stop()
    }

    func endScrolling() {
        scrollSearch?.cancel()
        scrollSearch = nil
        stopScrollInput()
        scrolling = nil
        canvas.scroll = nil
    }

    private func startScrolling(pid: pid_t, on screen: NSScreen, at manual: CGPoint?) {
        let session = makeScrollSession(manual:manual != nil)
        scrolling = session
        guard pid != getpid() else { canvas.notice = "스크롤할 창을 먼저 선택하세요"; return }
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
            canvas.notice = "스크롤하려면 손쉬운 사용 권한을 허용하세요"
            return
        }
        let bounds = screenBounds(screen)
        scrollSearch = Task { [weak self] in
            await session.start(pid:pid,bounds:bounds,at:manual)
            guard let self, !Task.isCancelled else { return }
            self.scrollSearch = nil
            for key in self.pendingScrollKeys { session.handle(key) }
            self.pendingScrollKeys.removeAll()
        }
    }

    func makeScrollSession(manual: Bool) -> ScrollSession {
        ScrollSession(activeScreen:{ [weak self] in
            guard let self, self.panel.isKeyWindow else { return nil }
            return self.target
        }) { [weak self] event in
            guard let self else { return }
            switch event {
            case .region(let frame, let point, let index, let count, let subpanes):
                self.canvas.notice = ""
                self.canvas.scroll = ScrollDisplay(frame:frame,point:point,index:index,count:count,subpanes:subpanes)
            case .moved(let wheel):
                self.lastScroll = .now
                if self.canvas.hintMode, !self.selecting, let screen = self.target {
                    self.followScroll(wheel,on:screen)
                }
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
