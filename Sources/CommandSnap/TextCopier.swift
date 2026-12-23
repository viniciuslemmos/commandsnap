import AppKit
import CommandSnapCore

/// Reads the text in an image and copies it. Everything runs on this Mac.
final class TextCopier {
    static let shared = TextCopier()
    private let notices = NoticePresenter.shared
    private var current: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var isReady = false

    /// macOS compiles its recognition model the first time each app uses it, which can take minutes.
    /// Doing it at launch keeps the first capture from waiting. Later launches reuse the result.
    func prepare() {
        guard preparation == nil else { return }
        preparation = Task(priority: .utility) {
            await TextRecognizer.prepare()
            isReady = true
        }
    }

    func copyText(from image: CGImage) {
        current?.cancel()
        prepare()
        current = Task {
            let progress = Task {
                try? await Task.sleep(for: .seconds(0.4))
                if !Task.isCancelled { showProgress() }
            }
            defer { progress.cancel() }
            do {
                await preparation?.value
                guard !Task.isCancelled else { return }
                let text = try await TextRecognizer.text(in: image, languages: Locale.preferredLanguages)
                guard !Task.isCancelled else { return }
                progress.cancel()
                finish(text)
            } catch {
                guard !Task.isCancelled else { return }
                progress.cancel()
                notices.hide()
                Alerts.show(title: String(localized: "Couldn’t read the text"), message: error.localizedDescription)
            }
        }
    }

    private func showProgress() {
        notices.show(.init(
            title: String(localized: "Reading text…"),
            detail: isReady ? nil : String(localized: """
                macOS is preparing text recognition. This only happens the first time and can take a few minutes.
                """)
        ), for: nil)
    }

    private func finish(_ text: String) {
        guard !text.isEmpty else {
            return notices.show(.init(title: String(localized: "No text found"), symbol: "text.magnifyingglass"))
        }
        guard Clipboard.copy(text: text) else {
            notices.hide()
            return Alerts.show(title: String(localized: "Couldn’t copy"), message: String(localized: "Try again."))
        }
        notices.show(.init(title: String(localized: "Text copied"), detail: text, symbol: "checkmark.circle.fill"))
    }
}
