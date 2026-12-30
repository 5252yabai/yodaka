import AppKit
import WindowAccess

// Frames and points stay in global Quartz coordinates until the overlay draws them.
struct ScrollTarget {
    let scope: WindowScope
    let focus: AXUIElement?
    let element: AXUIElement?
    let frame: CGRect
    let point: CGPoint
    let windowBounds: CGRect
    var nested = false
    var web = false
    var textArea: AXUIElement?

    // Only sample the length for a jump. Do not read or retain terminal text.
    func textLength() async -> Int? {
        guard !Task.isCancelled, let textArea else { return nil }
        return AX.attribute(textArea,kAXNumberOfCharactersAttribute) as? Int
    }

    var manual: Bool { element == nil }

    private static func focused(_ pid: pid_t) -> AXUIElement? {
        AX.related(AXUIElementCreateApplication(pid),kAXFocusedUIElementAttribute)
    }

    private static func hit(_ point: CGPoint, in scope: WindowScope) -> AXUIElement? {
        var hit: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.12)
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success,
              let hit, hit == scope.window || AX.related(hit,kAXWindowAttribute) == scope.window else { return nil }
        return hit
    }

    private static func ancestors(of start: AXUIElement, in window: AXUIElement) -> [AXUIElement] {
        var list = [AXUIElement]()
        var current: AXUIElement? = start
        while let node = current, node != window, list.count < 48, !Task.isCancelled {
            list.append(node)
            current = AX.related(node,kAXParentAttribute)
        }
        return list
    }

    static func overflows(_ child: CGRect, in frame: CGRect, viewport: CGRect? = nil) -> Bool {
        guard !child.isNull else { return false }
        if child.minY < frame.minY-1 || child.maxY > frame.maxY+1 { return true }
        func atEdge(of rect: CGRect) -> Bool {
            abs(child.minY-rect.minY) < 1 || abs(child.minY-rect.maxY) < 1
        }
        guard atEdge(of:frame) else { return false }
        // Chromium preserves the row width when the page clips it. An inner
        // scroller collapses offscreen children to 0×0 or 0×1 at its edge.
        if child.width == 0 { return child.height <= 1 }
        return child.height == 0 && viewport.map(atEdge) != true
    }

    private static func overflowPane(_ group: AXUIElement, inside clip: CGRect, outline: Bool) -> CGRect? {
        guard let box = AX.bounds(group), box.width >= 90, box.height >= 120,
              box.width < clip.width*0.95 || box.height < clip.height*0.90 else { return nil }
        var count = 0
        // AXChildren only contains root folders. AXRows includes their files.
        let key = (outline ? kAXRowsAttribute : kAXChildrenAttribute) as CFString
        guard AXUIElementGetAttributeValueCount(group,key,&count) == .success, count > 0 else { return nil }
        // An expanded root can span the whole viewport even at the bottom.
        let indices = count == 1 ? [0] : (outline && count > 2 ? [count-1,0,1] : [count-1,0])
        for index in indices {
            var children: CFArray?
            if AXUIElementCopyAttributeValues(group,key,index,1,&children) == .success,
               let child = (children as? [AXUIElement])?.first, let rect = AX.bounds(child),
               overflows(rect,in:box,viewport:outline ? nil : clip) { return box.intersection(clip) }
        }
        return nil
    }

    static func webPane(in path: ArraySlice<AXUIElement>, at point: CGPoint,
                        outline: AXUIElement? = nil, slack: Bool,
                        classes: (AXUIElement) -> [String], bounds: (AXUIElement) -> CGRect?,
                        overflow: (AXUIElement) -> CGRect?) -> (element: AXUIElement, frame: CGRect, replacesWebRoot: Bool)? {
        // Slack cards can overflow by a few pixels while the virtual list
        // clips all its children. Prefer the viewport, even at either end.
        if slack {
            var list: (AXUIElement,CGRect)?
            for node in path {
                let names = classes(node)
                let viewport = names.contains("c-scrollbar__hider")
                guard viewport || names.contains("c-virtual_list__scroll_container"),
                      let frame = bounds(node), frame.contains(point),
                      frame.width >= 70, frame.height >= 70 else { continue }
                if viewport { return (node,frame,true) }
                if list == nil { list = (node,frame) }
            }
            if let list { return (list.0,list.1,true) }
        }
        if let outline, let index = path.firstIndex(of:outline),
           let tree = overflow(outline), tree.contains(point) {
            // Use the enclosing viewport including its scrollbar, not a moving folder.
            if let parent = path[path.index(after:index)...].first,
               let frame = bounds(parent), frame.contains(tree),
               frame.height == tree.height, frame.width <= tree.width + 32 {
                return (parent,frame,false)
            }
            return (outline,tree,false)
        }
        for node in path {
            if let frame = overflow(node), frame.contains(point) { return (node,frame,false) }
        }
        return nil
    }

    static func webEdgeProbes(in page: CGRect, window: CGRect) -> [CGPoint] {
        var points = [CGPoint]()
        if page.minX > window.minX + window.width * 0.04 {
            points.append(CGPoint(x:page.minX + page.width * 0.10,y:page.midY))
        }
        if page.maxX < window.maxX - window.width * 0.04 {
            points.append(CGPoint(x:page.maxX - page.width * 0.10,y:page.midY))
        }
        return points
    }

    static func find(in scope: WindowScope, at manual: CGPoint?) async -> [ScrollTarget] {
        guard let bounds = AX.bounds(scope.window) else { return [] }
        let visible = bounds.intersection(scope.screen)
        guard !visible.isEmpty else { return [] }
        let focus = focused(scope.pid)
        if let manual {
            guard visible.contains(manual), hit(manual,in:scope) != nil else { return [] }
            return [ScrollTarget(scope:scope,focus:focus,element:nil,frame:visible,point:manual,windowBounds:bounds)]
        }

        // Probe visible content rather than enumerating thousands of offscreen rows.
        // Keep a point that actually hit the pane, even when its centre is covered.
        let focusedPath = focus.map { ancestors(of:$0,in:scope.window) } ?? []
        var targets = [ScrollTarget]()
        var roles = [AXUIElement:String]()
        var webGroups = [AXUIElement:CGRect]()
        let slack = NSRunningApplication(processIdentifier:scope.pid)?.bundleIdentifier == "com.tinyspeck.slackmacgap"
        var classes = [AXUIElement:[String]]()
        var paneRoots = Set<AXUIElement>()
        var probes = [CGPoint]()
        if let focus, let box = AX.bounds(focus)?.intersection(visible), !box.isEmpty {
            probes.append(CGPoint(x:box.midX,y:box.midY))
        }
        for y: CGFloat in [0.5,0.78,0.28] {
            for x: CGFloat in [0.5,0.12,0.88,0.32,0.68] {
                probes.append(CGPoint(x:visible.minX+visible.width*x,y:visible.minY+visible.height*y))
            }
        }
        let deadline = ContinuousClock.now + .milliseconds(350)
        var sampledWeb = Set<AXUIElement>()
        while !probes.isEmpty {
            let point = probes.removeFirst()
            if Task.isCancelled || ContinuousClock.now >= deadline { break }
            guard let leaf = hit(point,in:scope) else { continue }
            let path = ancestors(of:leaf,in:scope.window)
            var fallback: AXUIElement?
            var area: AXUIElement?
            var clip = visible
            var scrollDepth = 0
            for node in path {
                let role = roles[node] ?? (AX.attribute(node,kAXRoleAttribute) as? String ?? "")
                roles[node] = role
                if role == kAXScrollAreaRole || role == "AXWebArea" {
                    guard let rect = AX.bounds(node), rect.contains(point) else { continue }
                    scrollDepth += 1
                    clip = clip.intersection(rect)
                    if area == nil { area = node }
                } else if fallback == nil && [kAXTextAreaRole,kAXListRole,kAXTableRole,kAXOutlineRole].contains(role) {
                    fallback = node
                }
            }
            let isWeb = area.map { roles[$0] == "AXWebArea" } ?? false
            if isWeb, let web = area {
                // Vertical browser tabs can put a window-edge probe outside the page.
                if sampledWeb.insert(web).inserted {
                    probes.append(contentsOf:webEdgeProbes(in:clip,window:visible))
                }
                let path = path.prefix(while:{ $0 != web })
                let outline = path.first { roles[$0] == kAXOutlineRole }
                let pane = webPane(in:path,at:point,outline:outline,slack:slack,classes:{ node in
                    if let names = classes[node] { return names }
                    let names = AX.attribute(node,kAXDOMClassListAttribute) as? [String] ?? []
                    classes[node] = names
                    return names
                },bounds:{ AX.bounds($0)?.intersection(clip) }) { group in
                    guard roles[group] == kAXGroupRole || group == outline else { return nil }
                    let box = webGroups[group] ?? overflowPane(group,inside:clip,outline:group == outline) ?? .null
                    webGroups[group] = box
                    return box
                }
                if let pane {
                    scrollDepth += 1
                    area = pane.element
                    clip = pane.frame
                    if pane.replacesWebRoot { paneRoots.insert(web) }
                }
            }
            guard let node = area ?? fallback else { continue }
            if area == nil, let rect = AX.bounds(node) { clip = clip.intersection(rect) }
            guard clip.width >= 70, clip.height >= 70, clip.contains(point) else { continue }
            let textArea = fallback.flatMap { roles[$0] == kAXTextAreaRole ? $0 : nil }
            let candidate = ScrollTarget(scope:scope,focus:focus,element:node,frame:clip,point:point,
                                         windowBounds:bounds,nested:scrollDepth > 1,web:isWeb,textArea:textArea)
            if let i = targets.firstIndex(where:{ $0.element == node || $0.frame == clip }) {
                if candidate.distance < targets[i].distance { targets[i] = candidate }
            } else {
                targets.append(candidate)
            }
        }
        targets.removeAll { target in target.element.map(paneRoots.contains) == true }
        return ordered(targets,focusedPath:focusedPath)
    }

    private var distance: CGFloat { hypot(point.x-frame.midX,point.y-frame.midY) }

    static func ordered(_ targets: [ScrollTarget], focusedPath: [AXUIElement]) -> [ScrollTarget] {
        var list = targets.sorted {
            if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
            return $0.frame.minY < $1.frame.minY
        }
        // Prefer the nearest focused pane, except for small message composers.
        let focused = focusedPath.lazy.compactMap { node in
            targets.first { $0.element == node && $0.frame.height >= 140 }
        }.first
        let largest = targets.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        if let first = focused ?? largest, let i = list.firstIndex(where:{ $0.element == first.element }) {
            list = Array(list[i...]) + Array(list[..<i])
        }
        return list
    }

    struct Bar {
        let element: AXUIElement
        let value: Double
        let low: Double
        let high: Double

        func end(for delta: Int32) -> Double { delta > 0 ? low : high }

        func move(_ delta: Int32, progress: Double) -> Bool {
            let end = end(for:delta)
            let next = progress == 1 ? end : value + (end-value)*progress
            let key = kAXValueAttribute as CFString
            return AXUIElementSetAttributeValue(element,key,NSNumber(value:next)) == .success
        }
    }

    enum State { case ready(Bar?), paused, invalid }

    func state(for delta: Int32, bar: Bar?) -> State {
        // Only stop scroll chaining to an enclosing pane. At the outermost
        // level a terminal can route the wheel to a TUI while its bar stays put.
        if nested, let bar, bar.value == bar.end(for:delta) { return .paused }
        return .ready(bar)
    }

    func state(for delta: Int32, jumping: Bool, retryWebHit: Bool = true) async -> State {
        guard !Task.isCancelled else { return .paused }
        switch scope.status(expectedFrame:windowBounds) {
        case .unavailable: return .paused
        case .changed: return .invalid
        case .current: break
        }
        let focused = Self.focused(scope.pid)
        if focused == nil && focus != nil { return .paused }
        guard focused == focus else { return .invalid }
        // Rows can disappear between hit testing and walking their parents.
        guard let leaf = Self.hit(point,in:scope) else { return .paused }
        guard let element else { return .ready(nil) }
        guard let rect = AX.bounds(element), rect.contains(point) else { return .paused }
        guard Self.ancestors(of:leaf,in:scope.window).contains(element) else {
            // Chromium can return the page on the first hit after switching panes.
            // Revalidate the window and focus before sending the first wheel event.
            guard web, retryWebHit else { return .paused }
            try? await Task.sleep(for:.milliseconds(10))
            return await state(for:delta,jumping:jumping,retryWebHit:false)
        }
        guard nested || jumping, let bar = AX.related(element,kAXVerticalScrollBarAttribute),
              let value = AX.attribute(bar,kAXValueAttribute) as? Double else { return .ready(nil) }
        // AppKit scroll bars expose a normalized value without min/max.
        let low = AX.attribute(bar,kAXMinValueAttribute) as? Double ?? 0
        let high = AX.attribute(bar,kAXMaxValueAttribute) as? Double ?? 1
        guard low < high, (low...high).contains(value) else { return .ready(nil) }
        return state(for:delta,bar:Bar(element:bar,value:value,low:low,high:high))
    }
}
