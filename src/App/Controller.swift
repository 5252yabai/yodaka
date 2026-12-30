import AppKit
import Carbon
import Interaction

@MainActor final class Controller: NSObject, NSApplicationDelegate {
    let icons = IconSettings()
    var item: NSStatusItem?
    var statusMenu: StatusMenu?
    var settingsWindow: NSWindow?
    private var scrollHotKeyDown: UInt32?
    let shortcuts = Shortcuts()
    lazy var interaction = InteractionSession(shortcut:shortcuts.label, openSettings:{ [weak self] in
        self?.showSettings()
    }, requestPermission:{ [weak self] in
        self?.permission()
    })

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--check") { checkInstallation(); return }
        if CommandLine.arguments.contains("--permissions") {
            print("Accessibility=\(AXIsProcessTrusted()) PostEvent=\(CGPreflightPostEventAccess()) ScreenCapture=\(CGPreflightScreenCaptureAccess())")
            NSApp.terminate(nil)
            return
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(applicationSwitched(_:)),
            name:NSWorkspace.didActivateApplicationNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(applicationSwitched(_:)),
            name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        NSEvent.addLocalMonitorForEvents(matching:.scrollWheel) { [weak self] event in
            self?.interaction.interrupt(.input(event))
            return event
        }
        NSEvent.addGlobalMonitorForEvents(matching:[.flagsChanged,.scrollWheel,.magnify,.smartMagnify,.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] event in
            guard let self else { return }
            if event.type == .flagsChanged {
                if self.shortcuts.shouldPreload(event.modifierFlags) { self.interaction.preload() }
            } else {
                if event.type == .leftMouseDown || event.type == .rightMouseDown { self.statusMenu?.orderOut(nil) }
                self.interaction.interrupt(.input(event))
            }
        }
        var specs = [kEventHotKeyPressed,kEventHotKeyReleased].map {
            EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _,event,context in
            var hotKeyID = EventHotKeyID()
            guard let context, let event,
                  GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&hotKeyID) == noErr,
                  hotKeyID.signature == Shortcut.signature else { return OSStatus(eventNotHandledErr) }
            let controller = Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue()
            if GetEventKind(event) == kEventHotKeyReleased {
                if controller.scrollHotKeyDown == hotKeyID.id { controller.scrollHotKeyDown = nil }
            } else {
                controller.handleShortcut(hotKeyID.id)
            }
            return noErr
        },2,&specs,Unmanaged.passUnretained(self).toOpaque(),nil)
        if status == noErr { shortcuts.start() }
        else { shortcuts.start(register:{ _ in nil }) }
        configureMenus()
        print("yodaka \(shortcuts.label(.grid))  \(shortcuts.label(.hints))  \(shortcuts.label(.scroll))")
        fflush(stdout)
    }

    func handleShortcut(_ id: UInt32) {
        guard let action = shortcuts.action(for:id) else { return }
        // Carbon delivers our own registered combinations before the local key monitor.
        if shortcuts.recording != nil && settingsWindow?.isKeyWindow == true {
            if let key = shortcuts[action] { shortcuts.receive(key) }
            return
        }
        if action == .scroll {
            guard scrollHotKeyDown != id else { return }
            scrollHotKeyDown = id
        }
        perform(action)
    }

    func perform(_ action: InteractionMode) {
        statusMenu?.orderOut(nil)
        interaction.toggle(action)
    }

    @objc func permission() {
        if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func applicationSwitched(_ notification: Notification) {
        statusMenu?.orderOut(nil)
        interaction.interrupt(.application)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        interaction.interrupt(.displays)
    }

    private func checkInstallation() {
        precondition(NSImage(named:"YodakaTemplate")?.size == NSSize(width:18,height:18))
        interaction.toggle(.grid)
        precondition(NSApp.keyWindow?.isVisible == true)
        interaction.dismiss()
        print("Signed app resources and panel OK")
        NSApp.terminate(nil)
    }
}
