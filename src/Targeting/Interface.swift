import AppKit
package import Foundation
import WindowAccess

package struct Hint {
    let element: AXUIElement
    package internal(set) var frame: CGRect
    let title: String
    var webRole: String? = nil
    var native: NativeControl?
    var isTab = false
    var isPressGroup = false
    var isLocal = false
    var tabBar: AXUIElement?
    var webArea: AXUIElement?
    package internal(set) var webViewport: CGRect?
    var identifier: String?
    var proof: ZoomProof?
    var textLink: TextLink?

    package struct Identity: Hashable {
        let element: AXUIElement
        let webArea: AXUIElement?
        let identifier: String?
        let role: String?
        let title: String
    }
    package var identity: Identity {
        Identity(element:element,webArea:webArea,identifier:identifier,role:webRole,title:title)
    }

    package var center: CGPoint { CGPoint(x:frame.midX,y:frame.midY) }
    package var isTextTarget: Bool { textLink != nil }
}

/// A window identity for label continuity and validating the user's selection.
package struct HintScope: Equatable {
    let window: WindowScope
    init(_ window: WindowScope) { self.window = window }

    package enum Action { case click, move, rightClick, doubleClick }
    package enum Result { case handled, pointer, changed, failed }

    package func reposition(_ hints: [Hint], at point: CGPoint? = nil) async -> [Hint]? {
        await Hint.reposition(hints,in:window,at:point,isolation:window.axIsolation)
    }

    @MainActor
    package func select(_ hint: Hint, action: Action) async -> Result {
        await hint.perform(action, in: window)
    }
}

@MainActor
package final class TargetFinder {
    let cache: HintCache
    private var preload: Task<Void, Never>?

    package init(firstBatchSize: Int) {
        cache = HintCache(firstBatchSize: firstBatchSize)
    }

    package func preload(pid: pid_t, screen: CGRect) {
        preload?.cancel()
        preload = Task {
            guard !Task.isCancelled, let scope = await WindowScope.current(pid:pid,screen:screen),
                  !Task.isCancelled else { return }
            _ = cache.load(scope,preload:true)
        }
    }

    package func invalidate() {
        preload?.cancel()
        cache.invalidate()
    }

    package func magnified(at point: CGPoint, pid: pid_t) {
        cache.magnified(at:point,pid:pid)
    }

    package func recheckZoom(in scope: HintScope, hints: [Hint]) -> Bool {
        let areas = Set(hints.compactMap(\.webArea))
        guard areas.count == 1, let area = areas.first,
              AX.isChromiumBrowser(pid:scope.window.pid) else { return false }
        invalidate()
        cache.remember(area)
        return true
    }

    package enum Mode { case hints, grid }
    package enum Notice { case zoomUnsupported, captureRequired, zoomUnverified }
    package enum Update {
        case preview([Hint], HintScope)
        case ready([Hint], HintScope, notice: Notice?)
        case unavailable
        case changed
    }

    /// Grid searches never read text links or capture the screen.
    package func search(pid: pid_t, screen: CGRect, mode: Mode, switchedAt: ContinuousClock.Instant?,
                        refreshing previous: HintScope? = nil, update: @escaping (Update) -> Void) async {
        guard !Task.isCancelled else { return }
        preload?.cancel()
        guard let scope = await WindowScope.current(pid:pid,screen:screen) else {
            if !Task.isCancelled {
                update(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid ? .unavailable : .changed)
            }
            return
        }
        guard !Task.isCancelled else { return }
        if let previous, previous.window != scope { update(.changed); return }
        if pid == getpid() { invalidate() }
        if mode == .hints, await AX.prepareWeb(in:scope) {
            guard !Task.isCancelled else { return }
            guard scope.isCurrent() else { update(.changed); return }
            invalidate()
        }
        guard !Task.isCancelled else { return }
        await collect(scope,mode:mode,switchedAt:switchedAt,refreshing:previous != nil,update:update)
    }
}
