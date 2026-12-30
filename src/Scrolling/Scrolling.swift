import AppKit
import DisplayClock
import WindowAccess

extension ScrollSession {
    private func checkedState(_ delta: Int32, in region: ScrollTarget,
                              jumping: Bool) async -> ScrollTarget.State {
        guard !Task.isCancelled else { return .invalid }
        let started = ContinuousClock.now
        let state = await region.state(for:delta,jumping:jumping)
        guard !Task.isCancelled, activeScreen() != nil else { return .invalid }
        guard NSEvent.modifierFlags.intersection([.command,.control,.option]).isEmpty else {
            stop()
            return .invalid
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == region.scope.pid else {
            update(.close)
            return .invalid
        }
        return applyScrollState(state,elapsed:ContinuousClock.now - started)
    }

    func applyScrollState(_ state: ScrollTarget.State, elapsed: Duration) -> ScrollTarget.State {
        switch state {
        case .invalid: update(.close)
        case .ready where elapsed < .milliseconds(200): break
        case .paused, .ready:
            stop()
            return .paused
        }
        return state
    }

    func sendScroll(_ delta: Int32, to region: ScrollTarget) async -> Bool {
        guard case .ready = await checkedState(delta,in:region,jumping:false) else { return false }
        return postWheel(delta,to:region)
    }

    @discardableResult
    private func postWheel(_ delta: Int32, to region: ScrollTarget) -> Bool {
        guard let wheel = ScrollSession.wheel(delta,at:region.point) else { return false }
        wheel.post(tap:.cgSessionEventTap)
        update(.moved(wheel:NSEvent(cgEvent:wheel)))
        return true
    }

    func jump(_ direction: Int32, in region: ScrollTarget) async {
        guard case .ready(let bar) = await checkedState(direction,in:region,jumping:true),
              let screen = activeScreen() else { return }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func animate(_ duration: TimeInterval, _ update: (Double) async -> Bool) async -> Bool {
            if reduced { return await update(1) }
            let frames = DisplayFrames(screen:screen)
            defer { frames.stop() }
            let began = CACurrentMediaTime()
            for await now in frames.ticks {
                guard !Task.isCancelled else { return false }
                let fraction = min(1,max(0,(now-began)/duration))
                guard await update(ScrollMotion.jumpProgress(fraction,web:region.web)) else { return false }
                if fraction == 1 { return true }
            }
            return false
        }

        if !region.web, let bar {
            // A terminal scrollbar may control unrelated scrollback. Probe it first.
            guard postWheel(direction * 60,to:region) else { return }
            try? await Task.sleep(for:.milliseconds(75))
            guard case .ready(let current) = await checkedState(direction,in:region,jumping:true),
                  let current, current.element == bar.element else { return }
            if direction > 0 ? current.value < bar.value : current.value > bar.value {
                if current.value == current.end(for:direction) { return }
                var writable = true
                _ = await animate(0.28) { progress in
                    guard case .ready(let next) = await checkedState(direction,in:region,jumping:true),
                          next?.element == current.element else { return false }
                    writable = current.move(direction,progress:progress)
                    if writable { update(.moved(wheel:nil)) }
                    return writable
                }
                if writable { return }
            }
        }

        let deadline = ContinuousClock.now + .seconds(1)
        func travel(_ points: Int32, over duration: TimeInterval, limit: Int32 = .max) async -> Bool {
            var sent: Int32 = 0
            return await animate(duration) { progress in
                let next = Int32((Double(points)*progress).rounded())
                // Keep terminal events bounded on slow frames and with Reduce Motion.
                while sent < next {
                    let delta = min(limit,next-sent)
                    guard ContinuousClock.now < deadline,
                          await sendScroll(direction * delta,to:region) else { return false }
                    sent += delta
                    if sent < next { try? await Task.sleep(for:.milliseconds(35)) }
                }
                return true
            }
        }
        if region.web {
            _ = await travel(300_000,over:0.46)
            return
        }
        // Only extend the bounded terminal jump after scrollback has refreshed.
        let initial = await region.textLength()
        guard await travel(6_000,over:0.22,limit:1_500), let initial else { return }
        try? await Task.sleep(for:.milliseconds(320))
        guard let length = await region.textLength(), length != initial else { return }
        _ = await travel(21_000,over:0.3,limit:3_000)
    }
}
