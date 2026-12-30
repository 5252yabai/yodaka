package import AppKit
import Carbon
import WindowAccess

@MainActor
package final class ScrollSession {
    package enum Event {
        case region(frame: CGRect?, point: CGPoint?, index: Int, count: Int, subpanes: [CGRect] = [])
        case noWindow, unavailable
        case moved(wheel: NSEvent?)
        case close
    }

    let activeScreen: () -> NSScreen?
    let update: (Event) -> Void

    static let marker = Int64.random(in:1...Int64.max)
    var targets = [ScrollTarget]()
    var index = 0
    var selected: ScrollTarget? { targets.isEmpty ? nil : targets[index] }
    var motion = ScrollMotion()
    var movement: Task<Void,Never>?
    var firstG: TimeInterval?

    package init(activeScreen: @escaping () -> NSScreen?, update: @escaping (Event) -> Void) {
        self.activeScreen = activeScreen
        self.update = update
    }

    package static func owns(_ event: NSEvent) -> Bool {
        event.type == .scrollWheel && event.cgEvent?.getIntegerValueField(.eventSourceUserData) == marker
    }

    package func start(pid: pid_t, bounds: CGRect, at manual: CGPoint?) async {
        guard !Task.isCancelled else { return }
        guard let scope = await WindowScope.current(pid:pid,screen:bounds) else {
            if !Task.isCancelled { update(.noWindow) }
            return
        }
        guard !Task.isCancelled else { return }
        _ = await AX.prepareWeb(in:scope,wait:manual == nil)
        guard !Task.isCancelled else { return }
        let regions = await ScrollTarget.find(in:scope,at:manual)
        guard !Task.isCancelled, activeScreen() != nil else { return }
        guard scope.isCurrent() else { update(.close); return }
        targets = regions
        displayRegion()
    }

    private func displayRegion() {
        guard let region = selected else { update(.unavailable); return }
        let origin = region.scope.screen.origin
        let subpanes = targets.compactMap { other -> CGRect? in
            guard other.frame != region.frame, region.frame.contains(other.frame) else { return nil }
            return other.frame.offsetBy(dx:-origin.x,dy:-origin.y)
        }
        update(.region(frame:region.manual ? nil : region.frame.offsetBy(dx:-origin.x,dy:-origin.y),
                       point:region.manual ? CGPoint(x:region.point.x-origin.x,y:region.point.y-origin.y) : nil,
                       index:index,count:targets.count,subpanes:subpanes))
    }

    package func release(_ code: UInt16) {
        guard motion.held == code else { return }
        if motion.cruising { stop() } else { motion.release(code) }
    }

    package func handle(_ event: NSEvent) {
        let code = event.keyCode
        if code == kVK_Escape { update(.close); return }
        let flags = event.modifierFlags
        guard flags.intersection([.command,.control,.option]).isEmpty else { stop(); return }
        guard let region = selected else { return }
        if code == kVK_Tab {
            if !event.isARepeat {
                cycle(backwards:flags.contains(.shift))
                displayRegion()
            }
            return
        }
        if !event.isARepeat { move(event,in:region) }
    }

    package func stop() {
        firstG = nil
        motion = ScrollMotion()
        movement?.cancel()
        movement = nil
    }
}
