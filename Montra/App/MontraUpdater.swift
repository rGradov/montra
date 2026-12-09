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

/// Each normal macOS launch asks Sparkle for an update in the background.
/// That check uses the scheduled-update path: a newer build shows the bottom
/// button and leaves Sparkle's window closed. Check for Updates still opens
/// the window. The Info.plist interval remains the later automatic check while
/// the app stays open. Test and screenshot launches never start Sparkle.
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

    /// What a process start should ask Sparkle to do.
    enum LaunchUpdate: Equatable {
        /// Do not start Sparkle.
        case skip
        /// Background check. The scheduled-update path shows the bottom button.
        case background
        /// `-check-for-updates` opens Sparkle's window and must not also start a background session.
        case userInitiated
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

    /// A normal launch checks in the background. The explicit update argument
    /// stays on the user-initiated path that opens Sparkle's window.
    static func launchUpdate(arguments: [String], environment: [String: String] = [:]) -> LaunchUpdate {
        guard shouldStart(arguments: arguments, environment: environment) else { return .skip }
        if arguments.contains("-check-for-updates") { return .userInitiated }
        return .background
    }

    func startIfNeeded() {
        guard controller == nil else { return }
        let behavior = Self.launchUpdate(
            arguments: CommandLine.arguments,
            environment: ProcessInfo.processInfo.environment
        )
        guard behavior != .skip else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        self.controller = controller
        // Before the next run loop, so Sparkle's own scheduler does not start a second session.
        // This is the scheduled-update path: the window stays closed and a newer build shows the button.
        if behavior == .background {
            controller.updater.checkForUpdatesInBackground()
        }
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
