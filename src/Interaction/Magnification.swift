import AppKit
import ScreenCaptureKit

extension InteractionSession {
    func resetZoom() {
        capture?.cancel()
        capture = nil
        canvas.snapshot = nil
        canvas.notice = ""
    }
    func zoom(_ screen: NSScreen) {
        if capture != nil || canvas.snapshot != nil { resetZoom(); return }
        guard #available(macOS 14, *) else { canvas.notice = "확대는 macOS 14 이상에서 지원합니다"; return }
        guard CGPreflightScreenCaptureAccess() else {
            canvas.notice = "시스템 설정에서 yodaka 화면 기록 허용 후 다시 시도하세요"
            _ = CGRequestScreenCaptureAccess()
            return
        }
        canvas.notice = "확대 준비 중…"
        capture = Task { @MainActor in
            defer { if !Task.isCancelled { self.capture = nil } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
                guard !Task.isCancelled else { return }
                let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
                guard let display = content.displays.first(where: { $0.displayID == id }) else {
                    self.canvas.notice = "화면을 찾을 수 없습니다"; return
                }
                let own = content.applications.filter { $0.processID == getpid() }
                let filter = SCContentFilter(display:display,excludingApplications:own,exceptingWindows:[])
                let config = SCStreamConfiguration()
                config.showsCursor = false
                config.width = Int(screen.frame.width * screen.backingScaleFactor)
                config.height = Int(screen.frame.height * screen.backingScaleFactor)
                let image = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                guard !Task.isCancelled else { return }
                self.canvas.snapshot = NSImage(cgImage:image,size:screen.frame.size)
                self.canvas.notice = ""
            } catch {
                if !Task.isCancelled { self.canvas.notice = "확대 실패 · 화면 기록 권한 확인 후 0으로 재시도" }
            }
        }
    }
}
