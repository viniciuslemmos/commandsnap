import AppKit
import Observation
import Sparkle

/// Automatic updates with Sparkle. Only release builds know where to look for them.
@Observable
final class Updater: NSObject, SPUStandardUserDriverDelegate {
    static let shared = Updater()

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    var checksAutomatically = false {
        didSet { controller?.updater.automaticallyChecksForUpdates = checksAutomatically }
    }

    var isAvailable: Bool { controller != nil }

    /// On the second launch, Sparkle asks whether to check for updates automatically.
    func start() {
        let info = Bundle.main.infoDictionary
        guard controller == nil, info?["SUFeedURL"] != nil, info?["SUPublicEDKey"] != nil else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self
        )
        refresh()
    }

    /// The answer to Sparkle's question may have changed the setting.
    func refresh() {
        guard let updater = controller?.updater, updater.automaticallyChecksForUpdates != checksAutomatically else { return }
        checksAutomatically = updater.automaticallyChecksForUpdates
    }

    func checkForUpdates() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    // MARK: - SPUStandardUserDriverDelegate

    /// Without a Dock icon, an update window could go unnoticed behind the others.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        DockPresence.windowOpened(self)
    }

    func standardUserDriverWillFinishUpdateSession() { DockPresence.windowClosed(self) }
}
