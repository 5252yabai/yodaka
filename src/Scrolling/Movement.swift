import AppKit
import Carbon
import DisplayClock

extension ScrollSession {
    func move(_ event: NSEvent, in region: ScrollTarget) {
        let code = event.keyCode
        let flags = event.modifierFlags
        if let direction = jumpDirection(for:code,shifted:flags.contains(.shift),at:event.timestamp) {
            movement = Task { @MainActor [self] in
                defer { if !Task.isCancelled { movement = nil } }
                await jump(direction,in:region)
            }
            return
        }
        guard let sign = ScrollMotion.direction(for:code), let screen = activeScreen() else { return }
        if sign != motion.direction { stop() }
        let delay = NSEvent.keyRepeatDelay
        motion.press(code,height:region.manual ? nil : region.frame.height,
                     animated:!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                     continuous:delay > 0 && delay < 2)
        guard motion.moving, movement == nil else { return }
        movement = Task { @MainActor [self] in
            guard !Task.isCancelled else { return }
            let frames = DisplayFrames(screen:screen)
            defer {
                frames.stop()
                if !Task.isCancelled { movement = nil }
            }
            var previous: TimeInterval?
            for await now in frames.ticks {
                guard !Task.isCancelled, activeScreen() != nil else { return }
                let flags = NSEvent.modifierFlags
                guard flags.intersection([.command,.control,.option]).isEmpty else { stop(); return }
                if let key = motion.held, !CGEventSource.keyState(.combinedSessionState,key:key) {
                    motion.release(key)
                }
                let elapsed = previous.map { now-$0 } ?? 1.0/Double(max(60,screen.maximumFramesPerSecond))
                let delta = motion.tick(elapsed:elapsed)
                previous = now
                if delta != 0 {
                    guard await sendScroll(delta,to:region) else { return }
                }
                if !motion.moving { return }
            }
        }
    }

    func jumpDirection(for key: UInt16, shifted: Bool, at time: TimeInterval) -> Int32? {
        let previous = firstG
        firstG = nil
        guard key == kVK_ANSI_G else { return nil }
        stop()
        if shifted { return -1 }
        if let previous, (0...0.8).contains(time-previous) { return 1 }
        firstG = time
        return nil
    }

    func cycle(backwards: Bool) {
        stop()
        guard !targets.isEmpty else { return }
        index = (index + (backwards ? -1 : 1) + targets.count) % targets.count
    }

    static func wheel(_ delta: Int32, at point: CGPoint) -> CGEvent? {
        guard let wheel = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,
                                  wheel1:delta,wheel2:0,wheel3:0) else { return nil }
        wheel.location = point
        wheel.flags = []
        wheel.setIntegerValueField(.eventSourceUserData,value:marker)
        return wheel
    }
}
