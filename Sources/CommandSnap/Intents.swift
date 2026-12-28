import AppIntents
import Foundation

// Actions for the Shortcuts app.
//
// `scripts/build-app.sh` also compiles this file on its own, to describe the actions to macOS as Xcode would.
// That is why it depends on nothing else in the app, and why the names of the cases match `CaptureCommand`.

enum CaptureAction: String, AppEnum {
    case screen, area, window, lastArea, scrolling, options, text, record

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Capture"
    static let caseDisplayRepresentations: [CaptureAction: DisplayRepresentation] = [
        .screen: "Entire Screen",
        .area: "Area",
        .window: "Window",
        .lastArea: "Previous Area",
        .scrolling: "Scrolling",
        .options: "With Options",
        .text: "Text or QR Code",
        .record: "Screen Recording",
    ]
}

struct CaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture"
    static let description: IntentDescription? = IntentDescription("Starts a capture, as its shortcut would.")

    @Parameter(title: "Capture", default: .area)
    var action: CaptureAction

    static var parameterSummary: some ParameterSummary { Summary("Capture \(\.$action)") }

    func perform() async throws -> some IntentResult {
        try await IntentHandler.run { $0.capture(action) }
        return .result()
    }
}

struct EditImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Edit Image"
    static let description: IntentDescription? = IntentDescription("Opens an image in the CommandSnap editor.")

    @Parameter(title: "Image", supportedTypeIdentifiers: ["public.image"])
    var image: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("Edit \(\.$image)") }

    func perform() async throws -> some IntentResult {
        let data = image.data, name = image.filename
        try await IntentHandler.run { $0.edit(data, name) }
        return .result()
    }
}

/// What the app does for each action, set once it launches.
@MainActor
struct IntentHandler {
    var capture: @MainActor (CaptureAction) -> Void
    var edit: @MainActor (_ image: Data, _ fileName: String) -> Void

    static var current: IntentHandler?

    /// Shortcuts may have just launched the app.
    static func run(_ action: @MainActor @Sendable (IntentHandler) -> Void) async throws {
        for _ in 0..<50 {
            if let current { return action(current) }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CancellationError()
    }
}
