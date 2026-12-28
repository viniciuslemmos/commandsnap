import AppKit
import CommandSnapCore
@preconcurrency import ScreenCaptureKit

struct CapturedImage {
    let image: CGImage
    let scale: Double
    /// Region in global Core Graphics coordinates.
    let region: CGRect

    /// Part of a display that was already captured. `region` uses global Core Graphics coordinates.
    func cropped(to region: CGRect) throws -> CapturedImage {
        let target = Geometry.alignToPixels(region.intersection(self.region), scale: scale)
        let pixels = CGRect(
            x: (target.minX - self.region.minX) * scale, y: (target.minY - self.region.minY) * scale,
            width: target.width * scale, height: target.height * scale
        ).integral
        guard !target.isNull, let part = image.cropping(to: pixels) else { throw CaptureError.emptyRegion }
        return CapturedImage(image: part, scale: scale, region: target)
    }
}

enum CaptureError: LocalizedError {
    case displayNotFound, windowNotFound, emptyRegion

    var errorDescription: String? {
        switch self {
        case .displayNotFound: String(localized: "The display wasn’t found. It may have been disconnected.")
        case .windowNotFound: String(localized: "The window is no longer available.")
        case .emptyRegion: String(localized: "The selected area is empty.")
        }
    }
}

enum ScreenCapturer {
    /// Part of a display, ready to be captured as many times as needed.
    struct Area {
        fileprivate let filter: SCContentFilter
        fileprivate let configuration: SCStreamConfiguration
        let scale: CGFloat
        /// In global Core Graphics coordinates.
        let region: CGRect

        func capture() async throws -> CGImage {
            try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        }
    }

    /// Captures a whole display or part of it. `region` uses global Core Graphics coordinates.
    static func captureDisplay(_ displayID: CGDirectDisplayID, region: CGRect? = nil) async throws -> CapturedImage {
        let area = try await prepare(displayID, region: region)
        return CapturedImage(image: try await area.capture(), scale: Double(area.scale), region: area.region)
    }

    /// - Parameter panels: panels just shown, which must be left out of the captures.
    static func prepare(
        _ displayID: CGDirectDisplayID, region: CGRect? = nil, leavingOut panels: [NSPanel] = []
    ) async throws -> Area {
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        // Only listed windows can be left out, and new ones take a moment to be listed.
        let numbers = Set(panels.map { CGWindowID($0.windowNumber) })
        for _ in 0..<40 where !numbers.isSubset(of: content.windows.map(\.windowID)) {
            try await Task.sleep(for: .milliseconds(25))
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }
        // Thumbnails and the selection overlay never show up in captures. The editor and pinned captures do.
        let ownPanels = content.windows.filter {
            $0.owningApplication?.processID == getpid() && !showsInCaptures($0)
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownPanels)
        let scale = CGFloat(filter.pointPixelScale)

        let bounds = display.frame
        let target = Geometry.alignToPixels((region ?? bounds).intersection(bounds), scale: scale)
        guard !target.isNull, target.width >= 1, target.height >= 1 else { throw CaptureError.emptyRegion }

        let configuration = makeConfiguration(size: target.size, scale: scale)
        configuration.sourceRect = target.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        return Area(filter: filter, configuration: configuration, scale: scale, region: target)
    }

    /// Whether one of CommandSnap's own windows is for the user, such as the editor, and not one of its controls.
    /// The window itself knows: macOS lists a panel that was just shown as a regular window at first.
    static func showsInCaptures(_ window: SCWindow) -> Bool {
        guard let own = NSApp.window(withWindowNumber: Int(window.windowID)) else { return window.windowLayer == 0 }
        return own.level == .normal || own is PinPanel
    }

    /// Every display at this moment. Skips the ones that can't be captured.
    static func captureAllDisplays() async -> [CGDirectDisplayID: CapturedImage] {
        let displays = NSScreen.screens.compactMap(\.displayID)
        return await withTaskGroup(of: (CGDirectDisplayID, CapturedImage?).self) { group in
            for id in displays { group.addTask { (id, try? await captureDisplay(id)) } }
            var result: [CGDirectDisplayID: CapturedImage] = [:]
            for await (id, image) in group { result[id] = image }
            return result
        }
    }

    /// Captures only the window, even if another one covers it, with transparent corners and no shadow.
    static func captureWindow(_ windowID: CGWindowID) async throws -> CapturedImage {
        let filter = try await filter(for: windowID)
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = makeConfiguration(size: filter.contentRect.size, scale: scale)
        configuration.ignoreShadowsSingleWindow = true
        configuration.backgroundColor = .clear
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return CapturedImage(image: image, scale: Double(scale), region: filter.contentRect)
    }

    private static func makeConfiguration(size: CGSize, scale: CGFloat) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = Int((size.width * scale).rounded())
        configuration.height = Int((size.height * scale).rounded())
        configuration.captureResolution = .best
        configuration.showsCursor = false
        return configuration
    }
}

// MARK: - Recording

extension ScreenCapturer {
    /// Notifications, and also widgets, which are below every regular window.
    private static let notificationCenter = "com.apple.notificationcenterui"
    private static let finder = "com.apple.finder"

    /// A whole display, without CommandSnap's own panels and, if wanted, without notifications or
    /// what is on the desktop. The wallpaper stays.
    /// Apps are left out, instead of windows, so it also applies to what shows up later.
    /// - Parameter panels: panels just shown, which must be left out.
    static func recordingFilter(
        for displayID: CGDirectDisplayID, hidingNotifications: Bool, hidingDesktop: Bool, leavingOut panels: [NSPanel] = []
    ) async throws -> SCContentFilter {
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let numbers = Set(panels.map { CGWindowID($0.windowNumber) })
        for _ in 0..<40 where !numbers.isSubset(of: content.windows.map(\.windowID)) {
            try await Task.sleep(for: .milliseconds(25))
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }
        // Also through the windows: the list of apps can leave out the one asking for it.
        let apps = content.applications + content.windows.compactMap(\.owningApplication)
        var seen: Set<pid_t> = []
        let excluded = apps.filter {
            ($0.processID == getpid() || hidingNotifications && $0.bundleIdentifier == notificationCenter)
                && seen.insert($0.processID).inserted
        }
        // Exceptions work both ways: they show windows of the apps left out, and hide windows of the others.
        let exceptions = content.windows.filter { window in
            guard let app = window.owningApplication else { return false }
            let isOnDesktop = window.windowLayer < 0
            if app.processID == getpid() {
                return showsInCaptures(window)
            }
            switch app.bundleIdentifier {
            case notificationCenter: return isOnDesktop && hidingDesktop != hidingNotifications
            // The icons are all in one window, apart from those of its folders.
            case finder: return isOnDesktop && hidingDesktop
            default: return false
            }
        }
        return SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: exceptions)
    }

    /// Only the window, wherever it goes.
    static func filter(for windowID: CGWindowID) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureError.windowNotFound
        }
        return SCContentFilter(desktopIndependentWindow: window)
    }
}
