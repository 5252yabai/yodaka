import AppKit
import Targeting

// Chromium can leave AX positions unchanged for half a second during a gesture.
// Draw from the original badge anchors so an AX update can't apply a delta twice.
struct WebHintScroll {
    let point: CGPoint
    private let viewport: CGRect
    private let keyboard: Bool
    private let anchors: [Hint.Identity:(frame: CGRect, badge: CGRect)]
    private var moved = Set<Hint.Identity>()
    private var fixed = [CGRect]()
    private var translation = CGSize.zero
    private var travel = CGSize.zero
    private var displayed = CGSize.zero
    private var lastInput: TimeInterval?
    private var presentationDelay: TimeInterval?
    private var earlier = CGSize.zero
    private var previous = CGSize.zero
    private var latest = CGSize.zero

    init?(hints: [Hint], badges: [CGRect], at point: CGPoint, in pane: ScrollDisplay? = nil) {
        guard let page = hints.compactMap(\.webViewport).first(where:{ $0.contains(point) }) else { return nil }
        self.point = point
        keyboard = pane != nil
        viewport = pane?.frame.map { page.intersection($0) } ?? page
        var anchors = [Hint.Identity:(CGRect,CGRect)]()
        for (hint,badge) in zip(hints,badges) where hint.webViewport == page {
            if let pane, pane.frame?.contains(hint.center) == false || pane.subpanes.contains(where:{ $0.contains(hint.center) }) { continue }
            anchors[hint.identity] = (hint.frame,badge)
        }
        guard !anchors.isEmpty else { return nil }
        self.anchors = anchors
    }

    mutating func scroll(_ event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else { return }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        if event.phase == .began { travel = .zero }
        travel.width += abs(dx)
        travel.height += abs(dy)
        translation.width += dx
        translation.height += dy
        // Lift can share a frame with the start of momentum. Flush the
        // gesture without counting the lift as a new movement sample.
        if event.phase == .ended {
            displayed = translation
            return
        }
        // Our wheel event can still have a zero timestamp when we post it.
        let time = keyboard && event.timestamp == 0 ? ProcessInfo.processInfo.systemUptime : event.timestamp
        let interval = time - (lastInput ?? time)
        lastInput = time
        let coasting = event.momentumPhase == .began || event.momentumPhase == .changed
        let continuous = keyboard ? interval < 1.0/30 : event.phase == .changed || coasting
        guard interval > 0, continuous else {
            presentationDelay = nil
            displayed = translation
            return
        }
        // Keyboard events reach the overlay before the browser processes them.
        // Account for one pending step and interpolate coalesced trackpad input.
        let delay = keyboard ? 1.0/60 : presentationDelay ?? (interval < 1.0/90 ? 1.0/120 : 0)
        presentationDelay = delay
        let fraction = min(1,delay/interval)
        displayed = CGSize(width:translation.width-dx*fraction,height:translation.height-dy*fraction)
    }

    mutating func observe(_ hints: [Hint]) {
        (earlier,previous,latest) = (previous,latest,translation)
        fixed.removeAll(keepingCapacity:true)
        for hint in hints {
            guard let anchor = anchors[hint.identity] else { continue }
            if hint.frame.origin != anchor.frame.origin { moved.insert(hint.identity) }
            if !moved.contains(hint.identity), !isPending(hint) { fixed.append(hint.frame) }
        }
    }

    private func offset(for hint: Hint, to distance: CGSize) -> CGSize {
        guard let origin = anchors[hint.identity]?.frame else { return .zero }
        if !moved.contains(hint.identity) {
            // Keep edge toolbars in place until the browser reports motion.
            let edge = min(origin.height,44)
            if origin.minY < viewport.minY+edge || origin.maxY > viewport.maxY-edge { return .zero }
        }
        // The hit test requests an asynchronous update, so the current
        // snapshot can still predate the previous request. Ignore older
        // deltas that a scroll limit or a locked axis may have consumed.
        func pending(_ actual: CGFloat, _ axis: KeyPath<CGSize,CGFloat>) -> CGFloat {
            // Ignore cross-axis trackpad noise unless the target moves on that axis.
            if actual == 0 && travel[keyPath:axis] < max(travel.width,travel.height) { return 0 }
            let a = earlier[keyPath:axis], b = previous[keyPath:axis]
            let c = latest[keyPath:axis], d = translation[keyPath:axis]
            guard min(a,b,c,d)-1 <= actual, actual <= max(a,b,c,d)+1 else { return 0 }
            let projected = distance[keyPath:axis]
            guard abs(d-actual) > abs(d-projected) else { return 0 }
            return projected-actual
        }
        return CGSize(width:pending(hint.frame.minX-origin.minX,\.width),
                      height:pending(hint.frame.minY-origin.minY,\.height))
    }

    private func visibleFrame(_ hint: Hint) -> CGRect? {
        guard anchors[hint.identity] != nil else { return hint.frame }
        let delta = offset(for:hint,to:displayed)
        let frame = hint.frame.offsetBy(dx:delta.width,dy:delta.height)
        let center = CGPoint(x:frame.midX,y:frame.midY)
        guard viewport.contains(center) else { return nil }
        if moved.contains(hint.identity), fixed.contains(where:{ $0.contains(center) }) { return nil }
        return frame
    }

    func isVisible(_ hint: Hint) -> Bool { visibleFrame(hint) != nil }

    func badge(for hint: Hint, default rect: CGRect) -> CGRect? {
        guard let anchor = anchors[hint.identity] else { return rect }
        guard let frame = visibleFrame(hint) else { return nil }
        return anchor.badge.offsetBy(dx:(frame.minX-anchor.frame.minX).rounded(),
                                     dy:(frame.minY-anchor.frame.minY).rounded())
    }

    func isPending(_ hint: Hint) -> Bool {
        let delta = offset(for:hint,to:translation)
        return abs(delta.width) > 1 || abs(delta.height) > 1
    }

    // Never send a pointer to a predicted location.
    func confirm(_ hint: Hint, in scope: HintScope) async -> Hint? {
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(550)
        while !Task.isCancelled {
            guard let current = await scope.reposition([hint],at:point)?.first else { return nil }
            if !isPending(current) { return current }
            guard clock.now < deadline else { return nil }
            try? await clock.sleep(for:.milliseconds(16))
        }
        return nil
    }
}
