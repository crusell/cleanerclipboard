import AppKit
import Sparkle

/// Sparkle updates: checks the GitHub-hosted appcast, verifies the EdDSA signature, installs and relaunches.
final class Updater {
    /// Until a real key replaces the placeholder in Info.plist, Sparkle is not started: it would only show an error.
    static let isConfigured: Bool = {
        guard Bundle.main.bundleIdentifier != nil, let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String else { return false }
        return !key.isEmpty && key != "REPLACE_WITH_SPARKLE_PUBLIC_KEY"
    }()

    // Outside an app bundle (swift run, tests) there is nothing to update, and Sparkle would show an error.
    private let controller = SPUStandardUpdaterController(
        startingUpdater: Updater.isConfigured, updaterDelegate: nil, userDriverDelegate: nil)

    var automaticallyChecks: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var canCheck: Bool { Self.isConfigured }

    func check() {
        guard canCheck else { return }
        NSApp.activate()   // agent app: bring Sparkle's window to the front
        controller.checkForUpdates(nil)
    }
}
