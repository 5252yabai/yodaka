import AppKit
import WindowAccess

extension Hint {
    var usesPress: Bool { isLocal || isTab || isPressGroup || tabBar != nil || proof?.icon == true }
    var isIconCandidate: Bool {
        guard !title.isEmpty else { return false }
        switch webRole {
        case "AXLink", "AXButton", "AXPopUpButton", "AXMenuButton": return true
        default: return false
        }
    }
    var retriesHit: Bool { webRole != nil || isPressGroup }

    private static func pressAction(_ e: AXUIElement) -> Bool? {
        var names: CFArray?
        guard AXUIElementCopyActionNames(e,&names) == .success else { return nil }
        return (names as? [String])?.contains(kAXPressAction)
    }

    static func supportsPress(_ e: AXUIElement) -> Bool {
        pressAction(e) == true
    }

    enum NativeControl: Equatable {
        case cell(String), textArea, toggle
    }

    private static func isSettable(_ element: AXUIElement, _ key: String) -> Bool {
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element,key as CFString,&writable) == .success && writable.boolValue
    }

    // AppKit sidebars and some SwiftUI controls accept clicks without AXPress.
    static func nativeControl(_ element: AXUIElement, role: String,
                              read: (AXUIElement,String) -> CFTypeRef? = AX.attribute,
                              settable: (AXUIElement,String) -> Bool = isSettable) -> NativeControl? {
        switch role {
        case kAXCellRole:
            guard let name = read(element,kAXDescriptionAttribute) as? String, !name.isEmpty,
                  let parent = read(element,kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            let row = parent as! AXUIElement
            guard read(row,kAXSubroleAttribute) as? String == "AXTableRow",
                  read(row,kAXChildrenAttribute) as? [AXUIElement] == [element],
                  settable(row,kAXSelectedAttribute) else { return nil }
            return .cell(name)
        case kAXTextAreaRole:
            return settable(element,kAXValueAttribute) ? .textArea : nil
        case kAXCheckBoxRole:
            return read(element,kAXSubroleAttribute) as? String == "AXToggle" ? .toggle : nil
        default: return nil
        }
    }

    // Chromium exposes these controls even when its action list omits AXPress.
    static func webControl(_ role: String, subrole: String? = nil) -> Bool {
        switch role {
        case "AXLink", "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
             "AXComboBox", "AXTextField", "AXTextArea", "AXMenuButton", "AXMenuItem",
             "AXSwitch", "AXDisclosureTriangle", "AXTab": return true
        case "AXRow": return subrole == "AXOutlineRow"
        default: return false
        }
    }

    private static func webControl(_ element: AXUIElement, role: String) -> Bool {
        webControl(role,subrole:role == "AXRow" ? AX.attribute(element,kAXSubroleAttribute) as? String : nil)
    }

    // Sibling buttons share the same tab strip. Only cache definitive answers
    // for this scan; a failed AX read may succeed for the next button.
    struct TabBarLookup {
        private enum Result { case ordinary, tabBar(AXUIElement) }
        private var results = [AXUIElement:Result]()

        mutating func container(for buttons: AXUIElement,
                                parent: (AXUIElement) -> AXUIElement? = { AX.related($0,kAXParentAttribute) },
                                children: (AXUIElement) -> [AXUIElement]? = { AX.attribute($0,kAXChildrenAttribute) as? [AXUIElement] },
                                role: (AXUIElement) -> String? = { AX.attribute($0,kAXRoleAttribute) as? String }) -> AXUIElement? {
            if let cached = results[buttons] {
                if case let .tabBar(bar) = cached { return bar }
                return nil
            }
            guard let strip = parent(buttons), let parts = children(strip) else { return nil }
            // A vertical tab strip can group its new-tab button after the tab list.
            if parts.count == 2, parts[1] == buttons {
                guard let kind = role(parts[0]) else { return nil }
                if kind == kAXTabGroupRole {
                    guard let bar = parent(strip) else { return nil }
                    results[buttons] = .tabBar(bar)
                    return bar
                }
            }
            results[buttons] = .ordinary
            return nil
        }
    }

    static func rangeBounds(_ element: AXUIElement, _ range: CFRange) -> CGRect? {
        var range = range, value: CFTypeRef?, rect = CGRect.zero
        guard let param = AXValueCreate(.cfRange,&range),
              AXUIElementCopyParameterizedAttributeValue(element,kAXBoundsForRangeParameterizedAttribute as CFString,
                                                          param,&value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue,.cgRect,&rect), !rect.isEmpty else { return nil }
        return rect
    }

    // An icon can belong to a button, but a nested button owns its own click.
    private func hitTest(at point: CGPoint, using system: AXUIElement) -> Hit {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success else { return .miss }
        // A non-interactive sibling overlay may span the whole tab bar.
        if let tabBar, let hit, let parent = AX.related(hit,kAXParentAttribute), CFEqual(parent,tabBar),
           AX.attribute(hit,kAXRoleAttribute) as? String == kAXGroupRole, !Self.supportsPress(hit),
           let bar = AX.bounds(tabBar), AX.bounds(hit) == bar { return .match }
        return classifyHit(hit,tabWindow:isTab ? AX.related(element,kAXWindowAttribute) : nil,
                           role:{ AX.attribute($0,kAXRoleAttribute) as? String },
                           parent:{ AX.related($0,kAXParentAttribute) },press:Self.pressAction)
    }

    func classifyHit(_ hit: AXUIElement?, tabWindow: AXUIElement? = nil,
                     role: (AXUIElement) -> String?, parent: (AXUIElement) -> AXUIElement?,
                     press: (AXUIElement) -> Bool?) -> Hit {
        var hit = hit
        var onlyGroups = isTab
        for _ in 0..<10 {
            guard let node = hit else { return .miss }
            if CFEqual(node,element) { return .match }
            if native != nil {
                guard case .cell = native, let kind = role(node),
                      kind == kAXStaticTextRole || kind == kAXImageRole,
                      press(node) == false, parent(node) == element else { return .miss }
                return .match
            }
            if onlyGroups, let tabWindow, CFEqual(node,tabWindow) { return .match }
            let kind = onlyGroups || retriesHit ? role(node) : nil
            onlyGroups = onlyGroups && kind == kAXGroupRole
            if isPressGroup && (kind == nil || kind == kAXOutlineRole || kind == kAXRowRole) {
                return .miss
            }
            if retriesHit, let kind, Self.webControl(node,role:kind) { return .miss }
            let action = press(node)
            if isPressGroup && action == nil { return .miss }
            if action == true {
                if webRole == "AXRow" || isPressGroup, let owner = parent(node),
                   CFEqual(owner,element) { return .child }
                return .miss
            }
            hit = parent(node)
        }
        return .miss
    }

    struct WebRetry {
        static let delay = 10_000
        private let final: ContinuousClock.Instant
        private var middle: ContinuousClock.Instant?
        private(set) var due: ContinuousClock.Instant

        init(start: ContinuousClock.Instant) {
            due = start + .milliseconds(2)
            middle = start + .milliseconds(4)
            final = start + .microseconds(Self.delay)
        }

        init(groupStart: ContinuousClock.Instant) {
            due = groupStart + .milliseconds(2)
            middle = groupStart + .milliseconds(7)
            final = groupStart + .milliseconds(20)
        }

        // Keep the last check anchored to the start, even if an earlier probe was slow.
        mutating func retryAfterMiss() -> Bool {
            guard due < final else { return false }
            due = middle ?? final
            middle = nil
            return true
        }
    }

    func reachable(probe: () -> Hit) -> Bool {
        let hit = probe()
        guard hit == .miss, retriesHit else { return hit == .match }
        // Chromium may initially return the content behind a sticky header.
        usleep(useconds_t(WebRetry.delay))
        let retry = probe()
        // Slack sometimes still reports AXOutline after 10 ms. Only wait again for a chosen group.
        guard retry == .miss, isPressGroup else { return retry == .match }
        usleep(20_000)
        return probe() == .match
    }

    func ownsText(_ text: AXUIElement) -> Bool {
        var node = text
        for _ in 0..<10 {
            guard let parent = AX.related(node,kAXParentAttribute) else { return false }
            if CFEqual(parent,element) { return true }
            guard let role = AX.attribute(parent,kAXRoleAttribute) as? String,
                  role != "AXWebArea", !Self.webControl(parent,role:role), !Self.supportsPress(parent) else { return false }
            node = parent
        }
        return false
    }

    static func webArea(at point: CGPoint, pid: pid_t) async -> AXUIElement? {
        guard AX.isChromiumBrowser(pid:pid),
              let window = AX.focusedWindow(pid) else { return nil }
        var stack = [window]
        for _ in 0..<160 {
            guard !Task.isCancelled, let element = stack.popLast() else { break }
            let (role,children) = AX.node(element)
            if role == "AXWebArea" {
                if let parent = AX.related(element,kAXParentAttribute), AX.bounds(parent)?.contains(point) == true {
                    return element
                }
                continue
            }
            stack.append(contentsOf:children)
        }
        return nil
    }

    private static func zoomPage(_ area: AXUIElement, pinched: Bool = false) -> ZoomPage? {
        guard let parent = AX.related(area,kAXParentAttribute),
              AX.attribute(parent,kAXRoleAttribute) as? String == kAXScrollAreaRole,
              let viewport = AX.bounds(parent), let content = AX.bounds(area),
              let page = ZoomPage(content:content,viewport:viewport,pinched:pinched) else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(area,&pid) == .success,
              AX.isChromiumBrowser(pid:pid) else { return nil }
        return page
    }

    func matchesGroup(at point: CGPoint, bounds: CGRect?, enabled: Bool?, role: String?, press: Bool) -> Bool {
        guard let bounds else { return false }
        return enabled == true && role == kAXGroupRole && press &&
            bounds.size == frame.size && bounds.midX == point.x && bounds.midY == point.y
    }

    func stillValid(at point: CGPoint) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.1)
        if isPressGroup && proof == nil {
            // A group can move or become disabled while the hit test catches up.
            guard reachable(probe:{ hitTest(at:point,using:system) }),
                  webArea.flatMap({ Self.zoomPage($0,pinched:false) }) == nil else { return false }
            return matchesGroup(at:point,bounds:AX.bounds(element),
                                enabled:AX.attribute(element,kAXEnabledAttribute) as? Bool,
                                role:AX.attribute(element,kAXRoleAttribute) as? String,press:Self.supportsPress(element))
        }
        guard AX.attribute(element,kAXEnabledAttribute) as? Bool == true else { return false }
        if let webRole {
            guard AX.attribute(element,kAXRoleAttribute) as? String == webRole,
                  Self.webControl(element,role:webRole) else { return false }
        } else if let native {
            guard let role = AX.attribute(element,kAXRoleAttribute) as? String,
                  Self.nativeControl(element,role:role) == native,
                  AX.bounds(element)?.contains(point) == true else { return false }
        } else if !Self.supportsPress(element) { return false }
        // An uncorrected hint can also become stale if the page was pinched after opening.
        let page = webArea.flatMap { Self.zoomPage($0,pinched:proof != nil) }
        if let proof {
            guard let page,
                  page.content == proof.content, page.viewport == proof.viewport,
                  AX.bounds(element) == proof.original, proof.target.contains(point) else { return false }
            let currentName = [kAXTitleAttribute,kAXDescriptionAttribute]
                .compactMap { AX.attribute(element,$0) as? String }.first(where:{ !$0.isEmpty }) ?? ""
            // During pinch the renderer hit test ignores pan too. Only use it for window ownership.
            var hit: AXUIElement?
            guard currentName == title, !proof.icon || Self.supportsPress(element),
                  AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success,
                  let hit, let window = AX.related(hit,kAXWindowAttribute),
                  let owner = AX.related(element,kAXWindowAttribute) else { return false }
            return CFEqual(window,owner)
        }
        guard page == nil else { return false }
        if usesPress {
            if isTab, AX.attribute(element,kAXSubroleAttribute) as? String != "AXTabButton" { return false }
            if let tabBar {
                var fresh = TabBarLookup()
                guard AX.attribute(element,kAXRoleAttribute) as? String == kAXButtonRole,
                      let buttons = AX.related(element,kAXParentAttribute),
                      fresh.container(for:buttons) == tabBar else { return false }
            }
            guard AX.bounds(element)?.contains(point) == true else { return false }
        }
        return reachable { hitTest(at:point,using:system) }
    }

    enum Selection { case invalid, pressed, failed, pointer }

    func select(moveOnly: Bool, right: Bool, double: Bool, current: () -> Bool, valid: () -> Bool,
                press: (AXUIElement) -> Bool) -> Selection {
        guard current(), valid(), !isPressGroup || current() else { return .invalid }
        guard usesPress && !moveOnly && !right && !double else { return .pointer }
        return press(element) ? .pressed : .failed
    }

    static func press(_ element: AXUIElement) -> Bool {
        // A press can finish after the hit-test timeout. Never repeat it on failure.
        AXUIElementSetMessagingTimeout(element,0.5)
        defer { AXUIElementSetMessagingTimeout(element,0) }
        return AXUIElementPerformAction(element,kAXPressAction as CFString) == .success
    }

    static func isCandidate(role: String, semantic: Bool, press: @autoclosure () -> Bool) -> Bool {
        ![kAXToolbarRole,kAXStaticTextRole,kAXScrollAreaRole,kAXWindowRole].contains(role) && (semantic || press())
    }

    // Ask Chromium for a short list of visible controls without walking the window first.
    private static func webPreview(_ scope: WindowScope, frame: CGRect?, pinched: Set<CFHashCode>) -> WebPreview? {
        guard let rect = frame?.intersection(scope.screen), !rect.isEmpty else { return nil }
        let app = AXUIElementCreateApplication(scope.pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        var cursor: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app,Float(rect.midX),Float(rect.midY),&cursor) == .success else { return nil }
        let keys = [kAXRoleAttribute,kAXParentAttribute] as CFArray
        for _ in 0..<24 {
            var values: CFArray?
            guard !Task.isCancelled, let element = cursor,
                  AXUIElementCopyMultipleAttributeValues(element,keys,[],&values) == .success,
                  let fields = values as? [AnyObject], fields.count == 2,
                  CFGetTypeID(fields[1]) == AXUIElementGetTypeID() else { return nil }
            cursor = (fields[1] as! AXUIElement)
            guard fields[0] as? String == "AXWebArea" else { continue }
            guard let parent = cursor, AX.attribute(parent,kAXRoleAttribute) as? String == kAXScrollAreaRole,
                  AX.related(element,kAXWindowAttribute) == scope.window,
                  !pinched.contains(CFHash(element)) else { return nil }
            let viewport = AX.bounds(parent)
            if let viewport, let content = AX.bounds(element),
               ZoomPage(content:content,viewport:viewport) != nil { return nil }
            let keys = ["AXLinkSearchKey","AXControlSearchKey","AXButtonSearchKey"]
            guard let controls = visibleElements(element,keys:keys,limit:16) else { return nil }
            return WebPreview(area:element,controls:controls,viewport:viewport)
        }
        return nil
    }

    private static func visibleElements(_ area: AXUIElement, keys: [String], limit: Int) -> [AXUIElement]? {
        let query: [String:Any] = ["AXSearchKey":keys,"AXVisibleOnly":true,
                                    "AXResultsLimit":limit,"AXDirection":"AXDirectionNext"]
        var result: CFTypeRef?
        guard !Task.isCancelled,
              AXUIElementCopyParameterizedAttributeValue(area,"AXUIElementsForSearchPredicate" as CFString,
                  query as CFDictionary,&result) == .success,
              let elements = result as? [AXUIElement], !elements.isEmpty else { return nil }
        return elements
    }

    // Chromium can report the viewport height for the entire document. Sample
    // the inner quartiles so a clipped header or footer alone won't trigger a search.
    private static let sampleThreshold = 32

    static func hasClippedRows(count: Int, viewport: CGRect, frame: (Int) -> CGRect?) -> Bool {
        guard count >= sampleThreshold, !viewport.isEmpty else { return false }
        for index in [count * 3 / 4, count / 4] {
            guard let rect = frame(index), rect.width > 0, rect.height <= 1 else { continue }
            if rect.minY >= viewport.maxY - 1 || rect.maxY <= viewport.minY + 1 { return true }
        }
        return false
    }

    private static func enabledFrame(_ fields: [AnyObject]) -> CGRect? {
        guard fields.count >= 3, fields[0] as? Bool == true,
              CFGetTypeID(fields[1]) == AXValueGetTypeID(), CFGetTypeID(fields[2]) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(fields[1] as! AXValue,.cgPoint,&origin),
              AXValueGetValue(fields[2] as! AXValue,.cgSize,&size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin:origin,size:size)
    }

    // Follow the elements already on screen without walking the tree on every wheel event.
    static func reposition(_ hints: [Hint], in scope: WindowScope, at point: CGPoint?, isolation: isolated (any Actor)?) -> [Hint]? {
        guard !Task.isCancelled, scope.isCurrent() else { return nil }
        let screen = scope.screen
        // A hit test asks Chromium's renderer for fresh geometry. AXPosition
        // alone can keep returning the same snapshot for half a second.
        if let point {
            let app = AXUIElementCreateApplication(scope.pid)
            AXUIElementSetMessagingTimeout(app,0.1)
            var hit: AXUIElement?
            _ = AXUIElementCopyElementAtPosition(app,Float(point.x+screen.minX),Float(point.y+screen.minY),&hit)
        }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.1)
        let keys = [kAXEnabledAttribute,kAXPositionAttribute,kAXSizeAttribute] as CFArray
        var visible = [Hint]()
        for var hint in hints {
            guard !Task.isCancelled else { return nil }
            // Pixel-verified positions need a fresh capture after motion stops.
            guard hint.proof == nil else { continue }
            if let link = hint.textLink {
                guard link.signature == nil, let clip = AX.bounds(hint.element),
                      let item = TextLinks.resolve([link],clip:clip.intersection(screen),screen:screen,
                          bounds:{ rangeBounds(hint.element,$0) }).first, let frame = item.frame else { continue }
                hint.frame = frame
                hint.textLink = item
            } else {
                var values: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(hint.element,keys,[],&values) == .success,
                      let fields = values as? [AnyObject], var frame = enabledFrame(fields) else { continue }
                if hint.webRole == "AXRow" { frame.size.height = min(frame.height,hint.frame.height) }
                if hint.webArea != nil && (frame.width < 2 || frame.height < 2) { continue }
                let point = CGPoint(x:frame.midX,y:frame.midY)
                guard screen.contains(point) else { continue }
                // Native scroll views can report full frames for clipped children.
                if hint.webArea == nil && hint.hitTest(at:point,using:system) != .match { continue }
                hint.frame = frame.offsetBy(dx:-screen.minX,dy:-screen.minY)
            }
            visible.append(hint)
        }
        return visible
    }

    // Chromium's first hit can be the button behind a sticky header. Keep the
    // probe at the same point until the renderer has had a chance to answer.
    static func checkOverlaps(_ hints: [Hint], in scope: WindowScope, isolation: isolated (any Actor)?) async -> [Hint] {
        let web = hints.filter { $0.webRole != nil }
        guard web.count > 1 else { return hints }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.1)
        var visible = [Hint]()
        for hint in hints {
            guard !Task.isCancelled else { return [] }
            if hint.webRole != nil, web.contains(where:{ other in
                !hint.frame.intersection(other.frame).isEmpty && hint.element != other.element &&
                (hint.frame == other.frame || (!hint.frame.contains(other.frame) && !other.frame.contains(hint.frame)))
            }) {
                let point = CGPoint(x:hint.center.x+scope.screen.minX,y:hint.center.y+scope.screen.minY)
                _ = hint.hitTest(at:point,using:system)
                do { try await Task.sleep(for:.milliseconds(3)) } catch { return [] }
                guard hint.hitTest(at:point,using:system) == .match else { continue }
            }
            visible.append(hint)
        }
        return visible
    }

    static func scan(_ scope: WindowScope, firstBatchSize: Int, pinched: Set<CFHashCode> = [], preview: @MainActor ([Hint]) -> Void) async -> HintScan? {
        await scan(scope,firstBatchSize:firstBatchSize,pinched:pinched,isolation:scope.axIsolation,preview:preview)
    }

    private static func scan(_ scope: WindowScope, firstBatchSize: Int, pinched: Set<CFHashCode>, isolation: isolated (any Actor)?,
                             preview: @MainActor ([Hint]) -> Void) async -> HintScan? {
        var zoomed = [AXUIElement:ZoomPage]()
        let window = scope.window, screen = scope.screen
        let initialFrame = AX.bounds(window)
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.12)
        let keys = [kAXEnabledAttribute,kAXPositionAttribute,kAXSizeAttribute,
                    kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute,kAXIdentifierAttribute]
        let attributes = keys as CFArray
        let buttonAttributes = (keys + [kAXParentAttribute]) as CFArray
        var tabBars = TabBarLookup()
        let chromium = AX.isChromiumBrowser(pid:scope.pid)
        let priority = chromium ? webPreview(scope,frame:initialFrame,pinched:pinched) : nil
        var viewports = [AXUIElement:CGRect]()
        if let priority, let rect = priority.viewport {
            viewports[priority.area] = rect.offsetBy(dx:-screen.minX,dy:-screen.minY)
        }
        var viewportToSample: CGRect?
        let found = await collect(scope,firstBatchSize:firstBatchSize,priority:priority,isolation:isolation,inspect:{ e, webArea, tree in
            let (role,children) = AX.node(e)
            let inWeb = webArea != nil
            if let webArea, role == kAXStaticTextRole {
                if zoomed[webArea] != nil, let frame = AX.bounds(e), frame.height >= 8,
                   let text = AX.attribute(e,kAXValueAttribute) as? String {
                    zoomed[webArea]?.addText(text,frame,element:e)
                }
                return nil
            }
            let enteringPage = !inWeb && role == "AXWebArea"
            if enteringPage {
                zoomed[e] = zoomPage(e,pinched:pinched.contains(CFHash(e)))
                if priority?.area == e, zoomed[e] == nil { viewportToSample = priority?.viewport }
                if chromium, viewports[e] == nil, zoomed[e] == nil, let rect = AX.bounds(e) {
                    viewports[e] = rect.offsetBy(dx:-screen.minX,dy:-screen.minY)
                }
            }
            let area = enteringPage ? e : webArea
            if let rect = viewportToSample, children.count >= sampleThreshold, let area, priority?.area == area {
                // At most one extra search per scan, including failures and capped lists.
                viewportToSample = nil
                let limit = 4096
                if hasClippedRows(count:children.count,viewport:rect,frame:{ AX.bounds(children[$0]) }),
                   let visible = visibleElements(area,keys:["AXAnyTypeSearchKey"],limit:limit),
                   visible.count < limit {
                    tree.prioritize(visible,in:area)
                }
            }
            let semantic = inWeb && webControl(e,role:role)
            tree.append(children,in:area,row:semantic && role == "AXRow" ? e : nil)
            if enteringPage { return nil }
            var native: NativeControl?
            if !isCandidate(role:role,semantic:semantic,press:supportsPress(e)) {
                guard !inWeb, scope.pid != getpid(), let control = nativeControl(e,role:role) else { return nil }
                native = control
            }
            let button = !inWeb && role == kAXButtonRole
            var values: CFArray?
            if !button || AXUIElementCopyMultipleAttributeValues(e,buttonAttributes,[],&values) != .success {
                guard AXUIElementCopyMultipleAttributeValues(e,attributes,[],&values) == .success else { return nil }
            }
            guard let fields = values as? [AnyObject], fields.count >= 7,
                  var frame = enabledFrame(fields) else { return nil }
            var size = CGSize.zero
            // Expanded tree items include every descendant. Aim only at the header.
            if semantic && role == "AXRow", let header = children.first,
               let value = AX.attribute(header,kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
               AXValueGetValue(value as! AXValue,.cgSize,&size), size.height > 0 {
                frame.size.height = min(frame.height,size.height)
            }
            if inWeb && (frame.height < 2 || frame.width < 2) { return nil }
            let point = CGPoint(x:frame.midX,y:frame.midY)
            // A pinch scales AX frames, but the visual viewport can pan independently.
            if let webArea, zoomed[webArea] != nil {
                guard semantic || role == kAXGroupRole, role != "AXRow", frame.height >= 8, frame.width >= 8 else { return nil }
                let name = fields[3...4].compactMap { $0 as? String }.first(where:{ !$0.isEmpty }) ?? ""
                let hint = Hint(element:e,frame:frame,title:name,webRole:semantic ? role : nil,
                                isPressGroup:role == kAXGroupRole,webArea:webArea,identifier:fields[6] as? String)
                zoomed[webArea]?.controls.append(hint)
                if role == kAXButtonRole { zoomed[webArea]?.addText(name,frame) }
                return nil
            }
            guard screen.contains(point) else { return nil }
            let title = fields[3...5].compactMap { $0 as? String }.joined(separator:" ")
            let tab = !inWeb && role == kAXRadioButtonRole &&
                AX.attribute(e,kAXSubroleAttribute) as? String == "AXTabButton"
            var tabBar: AXUIElement?
            if button {
                let parent = fields.count > 7 && CFGetTypeID(fields[7]) == AXUIElementGetTypeID()
                    ? (fields[7] as! AXUIElement) : AX.related(e,kAXParentAttribute)
                if let parent { tabBar = tabBars.container(for:parent) }
            }
            return Hint(element:e,frame:frame.offsetBy(dx:-screen.minX,dy:-screen.minY),title:title,
                        webRole:semantic ? role : nil,native:native,isTab:tab,isPressGroup:role == kAXGroupRole,isLocal:scope.pid == getpid(),
                        tabBar:tabBar,
                        webArea:webArea,webViewport:webArea.flatMap { viewports[$0] },identifier:fields[6] as? String)
        },probe:{ hint in
            let point = CGPoint(x:hint.center.x+screen.minX,y:hint.center.y+screen.minY)
            return hint.hitTest(at:point,using:system)
        },isCurrent:{
            scope.status(expectedFrame:initialFrame) == .current
        },preview:preview)
        guard let found else { return nil }
        return HintScan(hints:found,pages:zoomed)
    }

    private var positionKey: [Int] { [Int(center.x),Int(center.y)] }

    static func unique(_ found: [Hint], keeping first: [Hint] = []) -> [Hint] {
        let links = found.filter { $0.webRole == "AXLink" }
        var seen = Set(first.map(\.positionKey))
        return first + found.sorted { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            .filter { hint in
                if hint.webRole == "AXRow", links.contains(where:{ hint.frame.contains($0.center) }) { return false }
                return seen.insert(hint.positionKey).inserted
            }
            .sorted { ($0.frame.midY,$0.frame.midX) < ($1.frame.midY,$1.frame.midX) }
    }
}
