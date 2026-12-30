package import AppKit
import Scrolling
import Targeting

package enum InteractionMode: String, CaseIterable {
    case hints, grid, scroll
}

@MainActor
package final class InteractionSession {
    package enum Interruption { case input(NSEvent), application, displays }

    let panel: Overlay
    let canvas = Canvas()
    var target: NSScreen?
    var scrolling: ScrollSession?
    var scrollSearch: Task<Void,Never>?
    var pendingScrollKeys = [NSEvent]()
    var lastScroll: ContinuousClock.Instant?
    var lastHintScroll: (time: ContinuousClock.Instant, pane: CGRect?)?
    let finder = TargetFinder(firstBatchSize:HintLabels.alphabet.count + 1)
    var scan: Task<Void,Never>?
    var hintScope: HintScope?
    var selecting = false
    var switchedAt: ContinuousClock.Instant?
    var capture: Task<Void,Never>?
    var previewSelection: ((CGPoint) -> Void)?

    let shortcut: (InteractionMode) -> String
    let requestPermission: () -> Void

    package init(shortcut: @escaping (InteractionMode) -> String,
                 openSettings: @escaping () -> Void, requestPermission: @escaping () -> Void) {
        self.shortcut = shortcut
        self.requestPermission = requestPermission
        panel = Overlay(canvas:canvas)
        panel.onHide = { [weak self] in self?.clearSelection() }
        panel.openSettings = openSettings
        panel.handle = { [weak self] in self?.key($0) }
        panel.releaseKey = { [weak self] in self?.scrolling?.release($0) }
    }

    package func toggle(_ mode: InteractionMode) {
        let active: InteractionMode = canvas.hintMode ? .hints : (scrolling == nil ? .grid : .scroll)
        if panel.isVisible && active == mode { dismiss(); return }
        guard let screen = panel.isVisible ? target : NSScreen.main else { return }
        if mode == .scroll { showScroll(on:screen) }
        else { show(screen,hints:mode == .hints) }
    }

    package func dismiss() {
        if panel.isVisible { panel.orderOut(nil) }
    }

    package func preload() {
        if let lastScroll, ContinuousClock.now - lastScroll < .milliseconds(180) { return }
        guard !panel.isVisible, AXIsProcessTrusted(), let screen = NSScreen.main,
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { return }
        finder.preload(pid:pid,screen:screenBounds(screen))
    }

    package func interrupt(_ change: Interruption) {
        switch change {
        case .displays:
            finder.invalidate()
            dismiss()
            return
        case .application:
            switchedAt = .now
        case .input(let event):
            if ScrollSession.owns(event) { return }
            if event.type == .scrollWheel, panel.isVisible, canvas.hintMode, !selecting,
               canvas.grid.history.isEmpty, let target {
                if scrolling != nil { endScrolling() }
                followScroll(event,on:target)
                return
            }
            if event.type == .smartMagnify || event.type == .magnify,
               let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
               let point = CGEvent(source:nil)?.location {
                finder.magnified(at:point,pid:pid)
            }
        }
        finder.invalidate()
        if scrolling != nil { dismiss(); return }
        guard panel.isVisible, canvas.loading || scan != nil || canvas.hints.contains(where:\.isTextTarget) else { return }
        if canvas.hintMode { dismiss(); return }
        cancelSelection()
    }
}
