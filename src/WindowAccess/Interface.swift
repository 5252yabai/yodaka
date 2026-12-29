package import AppKit

package struct WindowScope: Equatable {
    package let pid: pid_t
    package let screen: CGRect
    package let window: AXUIElement
    private let document: String?

    init(pid: pid_t, screen: CGRect, window: AXUIElement, document: String? = nil) {
        self.pid = pid
        self.screen = screen
        self.window = window
        self.document = document
    }

    // Local AX calls can synchronously invoke AppKit and SwiftUI on the caller's thread.
    package var axIsolation: (any Actor)? { pid == getpid() ? MainActor.shared : nil }

    package static func current(pid: pid_t, screen: CGRect) async -> WindowScope? {
        await read(pid:pid,screen:screen,isolation:pid == getpid() ? MainActor.shared : nil)
    }

    private static func read(pid: pid_t, screen: CGRect, isolation: isolated (any Actor)?) -> WindowScope? {
        guard let window = AX.focusedWindow(pid) else { return nil }
        return WindowScope(pid:pid,screen:screen,window:window,document:AX.document(window))
    }

    package func isCurrent() -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let focused = AX.focusedWindow(pid), CFEqual(focused,window) else { return false }
        return AX.document(focused) == document
    }

    package enum Status { case current, changed, unavailable }

    /// A missing AX value can be transient. Never act on it or treat it as a new document.
    package func status(expectedFrame: CGRect?) -> Status {
        guard let focused = AX.focusedWindow(pid) else { return .unavailable }
        guard CFEqual(focused,window) else { return .changed }
        let frame = AX.bounds(focused)
        if frame == nil && expectedFrame != nil { return .unavailable }
        guard frame == expectedFrame else { return .changed }
        let value = AX.document(focused)
        if value == nil && document != nil { return .unavailable }
        return value == document ? .current : .changed
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pid == rhs.pid && lhs.screen == rhs.screen && lhs.document == rhs.document && CFEqual(lhs.window,rhs.window)
    }
}

package enum AX {
    package static func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e,name as CFString,&value) == .success ? value : nil
    }

    package static func related(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = attribute(e,name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    package static func bounds(_ element: AXUIElement) -> CGRect? {
        guard let v = attribute(element,kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID(),
              let z = attribute(element,kAXSizeAttribute), CFGetTypeID(z) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(v as! AXValue,.cgPoint,&origin),
              AXValueGetValue(z as! AXValue,.cgSize,&size) else { return nil }
        return CGRect(origin:origin,size:size)
    }

    static func document(_ window: AXUIElement) -> String? {
        attribute(window,kAXDocumentAttribute) as? String
    }

    package static func focusedWindow(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        // The nonactivating overlay takes key focus but never becomes the main window.
        return related(app,pid == getpid() ? kAXMainWindowAttribute : kAXFocusedWindowAttribute)
    }

    private static let treeKeys = [kAXRoleAttribute,kAXChildrenAttribute] as CFArray

    package static func node(_ element: AXUIElement) -> (String,[AXUIElement]) {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element,treeKeys,[],&values) == .success,
              let fields = values as? [AnyObject], fields.count == 2, let role = fields[0] as? String else {
            return (attribute(element,kAXRoleAttribute) as? String ?? "",
                    attribute(element,kAXChildrenAttribute) as? [AXUIElement] ?? [])
        }
        let children = fields[1] as? [AXUIElement] ?? []
        if children.count > 20, [kAXListRole,kAXTableRole,kAXOutlineRole,kAXScrollAreaRole].contains(role),
           let visible = attribute(element,kAXVisibleChildrenAttribute) as? [AXUIElement], !visible.isEmpty {
            return (role,visible)
        }
        return (role,children)
    }

    package static func isChromiumBrowser(pid: pid_t) -> Bool {
        guard let url = NSRunningApplication(processIdentifier:pid)?.bundleURL,
              let bundle = Bundle(url:url) else { return false }
        return isChromiumBrowser(bundle)
    }

    // The browser can still be starting when the user switches between scrolling and hints.
    @MainActor private static var starting: (pid: pid_t, time: ContinuousClock.Instant)?

    @MainActor
    package static func prepareWeb(in scope: WindowScope, wait: Bool = true) async -> Bool {
        if await requestWebAccessibility(scope.pid) { starting = (scope.pid,.now) }
        guard !Task.isCancelled, wait, let start = starting, start.pid == scope.pid else { return false }
        await waitForWeb(scope,since:start.time)
        guard !Task.isCancelled else { return false }
        if starting?.time == start.time { starting = nil }
        return true
    }
}
