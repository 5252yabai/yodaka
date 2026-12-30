import AppKit
import DisplayClock
import Keyboard
import Scrolling
import Targeting

func quartzPoint(_ p: CGPoint, screen: NSScreen) -> CGPoint {
    CGPoint(x:screen.frame.minX+p.x, y:NSScreen.screens[0].frame.maxY-screen.frame.maxY+p.y)
}

@MainActor
func screenBounds(_ screen: NSScreen) -> CGRect {
    CGRect(origin:quartzPoint(.zero,screen:screen),size:screen.frame.size)
}

extension InteractionSession {
    func cancelSelection() {
        selecting = false
        lastHintScroll = nil
        canvas.webScroll = nil
        scan?.cancel()
        scan = nil
        hintScope = nil
        canvas.loading = false
        canvas.hints = []
    }

    func clearSelection() {
        endScrolling()
        cancelSelection()
        canvas.hintMode = false
        resetHintInput()
        resetZoom()
    }
    func show(_ screen: NSScreen, hints: Bool = false) {
        clearSelection()
        target = screen
        panel.setFrame(screen.frame,display:false,animate:false)
        canvas.grid = Grid(bounds:CGRect(origin:.zero,size:screen.frame.size))
        canvas.hintMode = hints
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        panel.makeKeyAndOrderFront(nil)
        let local = pid == getpid() && NSApp.mainWindow != nil
        guard previewSelection == nil else { return }
        guard let pid, pid != getpid() || local else {
            if hints { fallback("클릭할 창을 먼저 선택하세요") }
            return
        }
        if !local && !AXIsProcessTrusted() {
            if hints { fallback("손쉬운 사용 권한을 허용하세요") }
            return
        }
        let frame = screenBounds(screen)
        canvas.loading = true
        scan = Task { @MainActor [self] in
            defer { if !Task.isCancelled { scan = nil } }
            // A browser can settle on a snap point after the final wheel event.
            if let lastScroll, ContinuousClock.now < lastScroll + .milliseconds(180) {
                try? await ContinuousClock().sleep(until:lastScroll + .milliseconds(180))
                guard !Task.isCancelled else { return }
            }
            await search(pid:pid,frame:frame,hints:hints)
        }
    }

    func followScroll(_ event: NSEvent?, on screen: NSScreen) {
        let tracking = lastHintScroll != nil
        let pane = canvas.scroll?.frame
        if !tracking || lastHintScroll?.pane != pane, let point = event?.cgEvent?.location {
            let frame = screenBounds(screen)
            canvas.beginWebScroll(at:CGPoint(x:point.x-frame.minX,y:point.y-frame.minY))
        }
        if let event { canvas.webScroll?.scroll(event) }
        lastHintScroll = (.now,pane)
        guard !tracking else { return }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { dismiss(); return }
        scan?.cancel()
        finder.invalidate()
        canvas.loading = true
        let original = Array(canvas.hints.prefix(HintLabels.limit))
        scan = Task { @MainActor [self] in
            defer { if !Task.isCancelled { scan = nil } }
            await trackPositions(original,on:screen)
            guard !Task.isCancelled else { return }
            lastHintScroll = nil
            await search(pid:pid,frame:screenBounds(screen),hints:true)
        }
    }

    private func trackPositions(_ original: [Hint], on screen: NSScreen) async {
        let frames = DisplayFrames(screen:screen)
        defer { frames.stop() }
        var nextCheck = ContinuousClock.now
        for await _ in frames.ticks {
            guard !Task.isCancelled else { return }
            guard ContinuousClock.now >= nextCheck else { continue }
            if let hintScope, !original.isEmpty {
                let moved = await hintScope.reposition(original,at:canvas.webScroll?.point)
                guard !Task.isCancelled else { return }
                guard let moved else { dismiss(); return }
                canvas.reposition(moved,in:hintScope)
            }
            guard let lastHintScroll, ContinuousClock.now - lastHintScroll.time < .milliseconds(180) else { return }
            if canvas.webScroll != nil { nextCheck = .now + .milliseconds(16) }
        }
    }

    private func search(pid: pid_t, frame: CGRect, hints: Bool) async {
        let previous = hintScope
        await finder.search(pid:pid,screen:frame,mode:hints ? .hints : .grid,switchedAt:switchedAt,refreshing:previous) { [weak self] update in
            guard let self, !Task.isCancelled, self.panel.isVisible else { return }
            self.receive(update,hints:hints,refreshing:previous != nil)
        }
    }

    private func receive(_ update: TargetFinder.Update, hints: Bool, refreshing: Bool) {
        switch update {
        case .changed:
            dismiss()
        case .unavailable:
            canvas.loading = false
            if canvas.hintMode { fallback("격자로 선택하세요") }
        case .preview(let batch, let scope):
            guard canvas.loading, canvas.hintMode, canvas.grid.history.isEmpty else { return }
            hintScope = scope
            canvas.present(batch,in:scope,preview:true)
        case .ready(let batch, let scope, let notice):
            canvas.webScroll = nil
            canvas.loading = false
            hintScope = scope
            switch notice {
            case .zoomUnsupported: canvas.notice = "확대된 본문은 macOS 14 이상에서 지원합니다"
            case .captureRequired: canvas.notice = "확대된 본문은 yodaka 화면 기록 허용 필요"
            case .zoomUnverified: canvas.notice = "확대 위치 확인 불가 · 격자 \(shortcut(.grid))"
            case nil: if refreshing { canvas.notice = "" }
            }
            if hints {
                canvas.present(batch,in:scope)
            } else {
                canvas.hints = batch
            }
            if canvas.hintMode && canvas.choices.isEmpty && !refreshing {
                fallback(canvas.notice.isEmpty ? "격자로 선택하세요" : canvas.notice)
            }
        }
    }

    func fallback(_ reason: String) {
        endScrolling()
        canvas.webScroll = nil
        scan?.cancel()
        scan = nil
        canvas.hints.removeAll { $0.isTextTarget }
        canvas.hintMode = false
        resetHintInput()
        canvas.notice = reason
    }
    func resetHintInput() {
        canvas.prefix = ""
        canvas.hover = false
    }
    func hintKey(_ event: NSEvent, screen: NSScreen) {
        guard !selecting else { return }
        // Never interpret a copy shortcut as an ordinary C label.
        if event.keyCode == 8 && event.modifierFlags.contains(.command) { return }
        switch event.keyCode {
        case 29,82: // 0 or keypad 0. Recheck the current page if the pinch was missed.
            guard let scope = hintScope, finder.recheckZoom(in:scope,hints:canvas.hints) else { return }
            show(screen,hints:true)
        case 44: return
        case 49: canvas.hover.toggle()
        default:
            guard !canvas.hints.isEmpty, let key = HintLabels.character(for:event.keyCode) else { return }
            let typed = canvas.prefix + String(key)
            let choices = canvas.choices
            if let match = choices.first(where:{ $0.0 == typed }) {
                let right = event.modifierFlags.contains(.shift)
                finish(screen,moveOnly:canvas.hover,right:right,hint:match.1)
            } else if choices.contains(where:{ $0.0.hasPrefix(typed) }) {
                canvas.prefix = typed
            } else {
                NSSound.beep()
            }
        }
    }
    func key(_ event: NSEvent) {
        guard let screen = target, !selecting || event.keyCode == 53 else { return }
        // The slash key is outside the hint alphabet. Leave grid subdivision intact.
        if event.keyCode == 44, canvas.hintMode || scrolling != nil,
           event.modifierFlags.intersection([.control,.option,.command]).isEmpty {
            guard !event.isARepeat, canvas.notice.isEmpty else { return }
            stopScrollInput()
            canvas.toggleHelp()
            return
        }
        if let scrolling, !canvas.hintMode { scrolling.handle(event); return }
        let code = event.keyCode
        if event.isARepeat && !(123...126).contains(code) { return }
        if canvas.hintMode, let key = HintLabels.character(for:code), canvas.consumeCancelledSuffix(key) { return }
        if canvas.hintMode, canvas.grid.history.isEmpty {
            let command = canvas.prefix.isEmpty && KeyLayout.character(for:code).map(HintLabels.scrollKeys.contains) == true
            let modifiers = event.modifierFlags.intersection([.control,.command,.option])
            if code == 48 && modifiers == .option {
                guard NSScreen.screens.count > 1 else { return }
            } else if command || code == 48 || code == 125 || code == 126 {
                guard modifiers.isEmpty else {
                    stopScrollInput()
                    return
                }
                canvas.prefix = ""
                scrollFromHints(event,on:screen)
                return
            }
            stopScrollInput()
        }
        if canvas.hintMode && code != 53 && code != 48 { hintKey(event,screen:screen); return }
        if capture == nil { canvas.notice = "" }
        let shift = event.modifierFlags.contains(.shift)
        let step: CGFloat = shift ? 10 : 1
        switch code {
        case 53: panel.orderOut(nil)
        case 48:
            let screens = NSScreen.screens
            if let i = screens.firstIndex(of:screen) { show(screens[(i+1)%screens.count],hints:canvas.hintMode) }
        case 44 where !canvas.grid.history.isEmpty:
            if canvas.loading || !canvas.choices.isEmpty {
                resetZoom()
                canvas.hintMode = true
            } else {
                canvas.notice = "이 영역에 대상이 없어요"
            }
        case 51: _ = canvas.grid.history.popLast()
        case 123: canvas.grid.move(-step,0)
        case 124: canvas.grid.move(step,0)
        case 125: canvas.grid.move(0,step)
        case 126: canvas.grid.move(0,-step)
        case 29: zoom(screen)
        case 46 where !canvas.grid.history.isEmpty: zoom(screen)
        case 36,76,49:
            finish(screen,moveOnly:code == 49,right:shift,double:event.modifierFlags.contains(.option),hint:canvas.snap)
        default:
            if canvas.grid.select(code), event.modifierFlags.contains(.control) { finish(screen) }
        }
    }
    func finish(_ screen: NSScreen, moveOnly: Bool = false, right: Bool = false, double: Bool = false, hint: Hint? = nil) {
        guard !selecting else { return }
        let point = quartzPoint(hint?.center ?? canvas.grid.center,screen:screen)
        finder.invalidate()
        lastHintScroll = nil
        scan?.cancel()
        canvas.loading = false
        if let previewSelection {
            dismiss()
            previewSelection(point)
            return
        }
        guard let hint else {
            sendPointer(point,moveOnly:moveOnly,right:right,double:double)
            return
        }
        guard let scope = hintScope else { return }
        selecting = true
        let action: HintScope.Action = moveOnly ? .move : right ? .rightClick : double ? .doubleClick : .click
        scan = Task { @MainActor [self] in
            let confirmed: Hint?
            if let motion = canvas.webScroll, motion.isPending(hint) {
                confirmed = await motion.confirm(hint,in:scope)
            } else {
                confirmed = hint
            }
            guard !Task.isCancelled else { return }
            let result = if let confirmed { await scope.select(confirmed,action:action) } else { HintScope.Result.changed }
            guard !Task.isCancelled else { return }
            selecting = false
            scan = nil
            switch result {
            case .handled: dismiss()
            case .pointer:
                if let confirmed { sendPointer(quartzPoint(confirmed.center,screen:screen),moveOnly:moveOnly,right:right,double:double) }
            case .changed:
                canvas.hints = []
                let reason = hint.isTextTarget ? "화면 내용이 변경됐습니다" : "대상이 변경되어 중단했습니다"
                fallback("\(reason) · \(shortcut(.hints)) 다시 탐색")
            case .failed:
                canvas.hints = []
                fallback(hint.isTextTarget ? "링크를 열 수 없습니다" : "대상을 선택할 수 없습니다 · \(shortcut(.hints)) 다시 탐색")
            }
        }
    }

    private func sendPointer(_ point: CGPoint, moveOnly: Bool, right: Bool, double: Bool) {
        dismiss()
        if !moveOnly && !CGPreflightPostEventAccess() { requestPermission(); return }
        CGWarpMouseCursorPosition(point)
        if moveOnly { return }
        let count = !right && double ? 2 : 1
        for i in 1...count {
            for type: CGEventType in [right ? .rightMouseDown : .leftMouseDown,right ? .rightMouseUp : .leftMouseUp] {
                let click = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:right ? .right : .left)
                click?.flags = []
                click?.setIntegerValueField(.mouseEventClickState,value:Int64(i))
                click?.post(tap:.cghidEventTap)
            }
        }
    }
}
