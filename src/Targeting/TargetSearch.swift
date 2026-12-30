import AppKit
import WindowAccess

extension TargetFinder {
    func collect(_ scope: WindowScope, mode: Mode, switchedAt: ContinuousClock.Instant?, refreshing: Bool,
                 update: @escaping (Update) -> Void) async {
        let context = HintScope(scope)
        async let links = findLinks(scope,mode:mode,switchedAt:switchedAt)
        let work = cache.load(scope,preload:false) { batch in
            guard mode == .hints, !refreshing,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid else { return }
            update(.preview(batch,context))
        }
        let scanned = await withTaskCancellationHandler(operation:{ await work.value },onCancel:{ work.cancel() })
        guard !Task.isCancelled else { return }
        guard let scanned, !work.isCancelled else { update(.changed); return }
        var hints = refreshing ? await Hint.checkOverlaps(scanned.hints,in:scope,isolation:scope.axIsolation) : scanned.hints
        var notice: Notice?
        if mode == .hints, !scanned.pages.isEmpty {
            guard let zoom = await resolve(scanned.pages,in:scope) else {
                if !Task.isCancelled { update(.changed) }
                return
            }
            notice = zoom.notice
            hints += zoom.hints
        }
        guard !Task.isCancelled else { return }
        guard await WindowScope.current(pid:scope.pid,screen:scope.screen) == scope,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid else {
            if !Task.isCancelled { update(.changed) }
            return
        }
        guard !Task.isCancelled else { return }
        if mode == .grid || !hints.isEmpty { update(.ready(hints,context,notice:notice)) }
        guard mode == .hints else { return }
        let extra = await links
        guard !Task.isCancelled, hints.isEmpty || !extra.isEmpty else { return }
        guard scope.isCurrent() else { update(.changed); return }
        update(.ready(hints + extra,context,notice:notice))
    }

    private func findLinks(_ scope: WindowScope, mode: Mode, switchedAt: ContinuousClock.Instant?) async -> [Hint] {
        guard mode == .hints, scope.pid != getpid(), !Task.isCancelled else { return [] }
        return await TextLinks.scan(scope,switchedAt:switchedAt)?.hints ?? []
    }

    private func resolve(_ pages: [AXUIElement:ZoomPage], in scope: WindowScope) async -> (hints: [Hint], notice: Notice?)? {
        guard #available(macOS 14, *) else { return ([],.zoomUnsupported) }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            return ([],.captureRequired)
        }
        var result = [Hint]()
        var normal = [AXUIElement]()
        for (area,page) in pages {
            let resolution = await page.resolve(scope)
            guard !Task.isCancelled else { return nil }
            switch resolution {
            case .normal:
                cache.resetZoom(area)
                normal.append(area)
            case .verified(let verified):
                cache.remember(area)
                result += verified
            case .unknown: break
            }
        }
        if !normal.isEmpty {
            guard let fresh = await Hint.scan(scope,firstBatchSize:cache.firstBatchSize,preview:{ _ in }) else { return nil }
            result += fresh.hints.filter { $0.webArea.map(normal.contains) == true }
        }
        return (result,result.isEmpty ? .zoomUnverified : nil)
    }
}

extension Hint {
    @MainActor
    func perform(_ action: HintScope.Action, in scope: WindowScope) async -> HintScope.Result {
        if let link = textLink {
            let source = TextLinks(element:element,items:[link])
            guard await source.contains(link,in:scope), !Task.isCancelled, scope.isCurrent() else { return .changed }
            return link.select(action) { NSWorkspace.shared.open($0) }
        }
        if let proof, !(await proof.unchanged(scope)) { return .changed }
        guard !Task.isCancelled else { return .changed }
        let point = CGPoint(x:center.x + scope.screen.minX,y:center.y + scope.screen.minY)
        switch select(moveOnly:action == .move,right:action == .rightClick,double:action == .doubleClick,
                      current:scope.isCurrent,valid:{ stillValid(at:point) },press:Hint.press) {
        case .invalid: return .changed
        case .failed: return .failed
        case .pressed: return .handled
        case .pointer: return .pointer
        }
    }
}
