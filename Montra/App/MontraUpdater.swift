#if os(macOS)
import Sparkle

/// Sparkle checks the public appcast once a day. Replacing the app starts only
/// when the person presses Update. Test and screenshot launches never start it.
@MainActor
final class MontraUpdater: NSObject, SPUUpdaterDelegate {
    static let shared = MontraUpdater()

    /// Raw appcast on the default branch. The enclosure is the notarized DMG.
    static let feedURL = "https://raw.githubusercontent.com/rGradov/montra/main/appcast.xml"

    /// EdDSA public key. The private seed stays in `~/.montra/sparkle-private-key`.
    static let publicKey = "rLQA5d9k5ga+rgA0okWXCL/CiYTT1x0zTRBZ9mORG1k="

    private var controller: SPUStandardUpdaterController?

    private override init() {
        super.init()
    }

    /// `-selftest`, snapshots and preview launches must not open Sparkle.
    static func shouldStart(arguments: [String], environment: [String: String] = [:]) -> Bool {
        let blocked = [
            "-selftest",
            "-snapshot",
            "-preview-onboarding",
            "-animate-header",
            "-animate-onboarding-intro",
        ]
        if arguments.contains(where: blocked.contains) { return false }
        if environment["MONTRA_ANALYTICS_SHOT"] == "1" { return false }
        if environment["MONTRA_ANALYTICS_SCOPE"] != nil { return false }
        if environment["MONTRA_DISABLE_UPDATES"] == "1" { return false }
        return true
    }

    func startIfNeeded() {
        guard controller == nil else { return }
        guard Self.shouldStart(
            arguments: CommandLine.arguments,
            environment: ProcessInfo.processInfo.environment
        ) else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
    }

    /// Opens Sparkle's update window. A newer build downloads and replaces the app.
    func checkForUpdates() {
        startIfNeeded()
        controller?.checkForUpdates(nil)
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        Self.feedURL
    }
}
#endif
