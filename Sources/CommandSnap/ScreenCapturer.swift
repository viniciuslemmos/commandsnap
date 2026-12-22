import AppKit
import CommandSnapCore
@preconcurrency import ScreenCaptureKit

struct CapturedImage {
    let image: CGImage
    let scale: Double
    /// Região em coordenadas globais do Core Graphics.
    let region: CGRect
}

enum CaptureError: LocalizedError {
    case displayNotFound, windowNotFound, emptyRegion

    var errorDescription: String? {
        switch self {
        case .displayNotFound: "A tela não foi encontrada. Ela pode ter sido desconectada."
        case .windowNotFound: "A janela não está mais disponível."
        case .emptyRegion: "A área selecionada está vazia."
        }
    }
}

enum ScreenCapturer {
    /// Captura uma tela inteira ou parte dela. `region` usa coordenadas globais do Core Graphics.
    static func captureDisplay(_ displayID: CGDirectDisplayID, region: CGRect? = nil) async throws -> CapturedImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }
        // Miniaturas e seleção nunca aparecem no print; o editor é uma janela comum e aparece.
        let ownPanels = content.windows.filter {
            $0.owningApplication?.processID == getpid() && $0.windowLayer != 0
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownPanels)
        let scale = CGFloat(filter.pointPixelScale)

        let bounds = display.frame
        let target = Geometry.alignToPixels((region ?? bounds).intersection(bounds), scale: scale)
        guard !target.isNull, target.width >= 1, target.height >= 1 else { throw CaptureError.emptyRegion }

        let configuration = makeConfiguration(size: target.size, scale: scale)
        configuration.sourceRect = target.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return CapturedImage(image: image, scale: Double(scale), region: target)
    }

    /// Captura só a janela, mesmo que outra esteja na frente, com cantos transparentes e sem sombra.
    static func captureWindow(_ windowID: CGWindowID) async throws -> CapturedImage {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureError.windowNotFound
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = makeConfiguration(size: filter.contentRect.size, scale: scale)
        configuration.ignoreShadowsSingleWindow = true
        configuration.backgroundColor = .clear
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return CapturedImage(image: image, scale: Double(scale), region: window.frame)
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
