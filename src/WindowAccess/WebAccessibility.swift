import AppKit

extension AX {
    // Require both a web URL handler and Chromium resources. Other macOS apps
    // can expose the same accessibility attribute, including desktop editors.
    static func isChromiumBrowser(_ bundle: Bundle) -> Bool {
        guard let types = bundle.object(forInfoDictionaryKey:"CFBundleURLTypes") as? [[String:Any]],
              types.contains(where:{ ($0["CFBundleURLSchemes"] as? [String])?.contains("https") == true }),
              let folder = bundle.privateFrameworksURL,
              let frameworks = try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
        else { return false }
        return frameworks.contains {
            $0.pathExtension == "framework" &&
                FileManager.default.fileExists(atPath:$0.appendingPathComponent("Resources/chrome_100_percent.pak").path)
        }
    }

    // Chromium may return .notImplemented after accepting the request. Check the flag.
    static func requestWebAccessibility(_ pid: pid_t) async -> Bool {
        guard !Task.isCancelled, isChromiumBrowser(pid:pid) else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        let key = "AXEnhancedUserInterface"
        guard attribute(app,key) as? Bool == false, !Task.isCancelled,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        _ = AXUIElementSetAttributeValue(app,key as CFString,kCFBooleanTrue)
        return attribute(app,key) as? Bool == true
    }

    // Chromium delays renderer accessibility by about two seconds. Keep that wait
    // separate from the scan budget and stop early when the document is ready.
    static func waitForWeb(_ scope: WindowScope, since start: ContinuousClock.Instant) async {
        let clock = ContinuousClock()
        let deadline = start + .milliseconds(2600)
        while !Task.isCancelled, clock.now < deadline {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid,
                  let window = focusedWindow(scope.pid), CFEqual(window,scope.window) else { return }
            var stack = [window]
            for _ in 0..<128 {
                guard !Task.isCancelled, clock.now < deadline, let element = stack.popLast() else { break }
                let (role,children) = node(element)
                if role == "AXWebArea" && !children.isEmpty { return }
                stack.append(contentsOf:children)
            }
            try? await clock.sleep(until:min(clock.now + .milliseconds(200),deadline))
        }
    }
}
