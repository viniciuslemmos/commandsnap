import AppKit
import CommandSnapCore

struct WindowInfo: Equatable {
    let id: CGWindowID
    let processID: pid_t
    let appName: String
    let title: String?
    /// Global Core Graphics coordinates (top-left origin).
    let frame: CGRect
}

enum WindowFinder {
    /// Visible regular windows, front to back. Thumbnails and the selection overlay are on another layer.
    static func visibleWindows() -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let processID = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width >= 40, frame.height >= 40
            else { return nil }
            return WindowInfo(
                id: id,
                processID: processID,
                appName: info[kCGWindowOwnerName as String] as? String ?? "",
                title: info[kCGWindowName as String] as? String,
                frame: frame
            )
        }
    }

    static func source(for window: WindowInfo) -> CaptureSource {
        let app = NSRunningApplication(processIdentifier: window.processID)
        let title = window.title.flatMap { $0.isEmpty ? nil : $0 }
        return CaptureSource(
            appName: app?.localizedName ?? window.appName,
            bundleIdentifier: app?.bundleIdentifier,
            appVersion: app?.bundleURL.flatMap(Bundle.init(url:))?
                .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            windowTitle: title,
            windowFrame: Rect(window.frame)
        )
    }
}
