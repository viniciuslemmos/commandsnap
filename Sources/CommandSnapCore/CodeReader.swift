import CoreGraphics
import Foundation
import Vision

/// Reads QR Codes and similar ones with Apple's on-device recognition.
public enum CodeReader {
    /// - Returns: the content of each code, without repeating any.
    @concurrent
    public static func codes(in image: CGImage) async throws -> [String] {
        let request = VNDetectBarcodesRequest()
        // Without the ones made only of bars, which are easily mistaken for other things on a screen.
        request.symbologies = [.qr, .microQR, .aztec, .dataMatrix]
        try VNImageRequestHandler(cgImage: image).perform([request])
        var result: [String] = []
        for code in (request.results ?? []).compactMap(\.payloadStringValue) where !code.isEmpty && !result.contains(code) {
            result.append(code)
        }
        return result
    }

    /// The address in a code, if it is a web page. Other kinds of links could make apps do things.
    public static func webPage(in code: String) -> URL? {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host()?.isEmpty == false
        else { return nil }
        return url
    }
}
