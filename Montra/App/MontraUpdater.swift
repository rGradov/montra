#if os(macOS)
import Combine
import Sparkle

/// A newer build Sparkle found and has not yet handed to its own window.
struct UpdateOffer: Equatable {
    var displayVersion: String
}

/// The bottom button stands in for Sparkle's scheduled window.
/// A check the person starts still opens that window, and the button goes away.
struct UpdatePrompt: Equatable {
    private(set) var offer: UpdateOffer?

    /// Scheduled finds stay quiet, including the ones Sparkle would put in front.
    static func sparkleShowsScheduledUpdate(inImmediateFocus _: Bool) -> Bool {
        false
    }

    /// `MONTRA_PREVIEW_UPDATE=1` draws the button without waiting for the appcast.
    /// It does not change whether Sparkle itself starts.
    static func previewOffer(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> UpdateOffer? {
        guard environment["MONTRA_PREVIEW_UPDATE"] == "1" else { return nil }
        return UpdateOffer(displayVersion: "1.3.0")
    }

    mutating func noteWillShow(handleShowingUpdate: Bool, displayVersion: String) {
        if handleShowingUpdate {
            offer = nil
            return
        }
        let version = displayVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty else { return }
        offer = UpdateOffer(displayVersion: version)
    }

    mutating func noteDismissed() {
        offer = nil
    }
}

/// Sparkle checks the public appcast once a day. A scheduled find shows the
/// bottom button instead of Sparkle's window. Replacing the app starts only
/// when the person presses that button or Check for Updates. Test and
/// screenshot launches never start Sparkle.
@MainActor
final class MontraUpdater: NSObject, ObservableObject, SPUUpdaterDelegate, @MainActor SPUStandardUserDriverDelegate {
    static let shared = MontraUpdater()

    /// Raw appcast on the default branch. The enclosure is the notarized DMG.
    static let feedURL = "https://raw.githubusercontent.com/rGradov/montra/main/appcast.xml"

    /// EdDSA public key. The private seed stays in `~/.montra/sparkle-private-key`.
    static let publicKey = "rLQA5d9k5ga+rgA0okWXCL/CiYTT1x0zTRBZ9mORG1k="

    @Published private(set) var offer: UpdateOffer?

    private var controller: SPUStandardUpdaterController?
    private var prompt = UpdatePrompt() {
        didSet { offer = prompt.offer }
    }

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
            userDriverDelegate: self
        )
    }

    /// Opens Sparkle's update window. A newer build downloads and replaces the app.
    func checkForUpdates() {
        startIfNeeded()
        controller?.checkForUpdates(nil)
    }

    /// The bottom button hands the found build to Sparkle's window.
    /// The button stays if Sparkle never started, so the person can try again.
    func installAvailableUpdate() {
        checkForUpdates()
        guard controller != nil else { return }
        prompt.noteDismissed()
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        Self.feedURL
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        UpdatePrompt.sparkleShowsScheduledUpdate(inImmediateFocus: immediateFocus)
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        prompt.noteWillShow(
            handleShowingUpdate: handleShowingUpdate,
            displayVersion: update.displayVersionString
        )
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        prompt.noteDismissed()
    }

    func standardUserDriverWillFinishUpdateSession() {
        prompt.noteDismissed()
    }
}
#endif
