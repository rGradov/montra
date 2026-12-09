import Foundation

#if os(macOS)
import LocalAuthentication
#endif

/// Decides when showing amounts again must go through the system unlock.
///
/// macOS asks for Touch ID or the account password. iPhone and iPad change the
/// same toggle immediately: the prompt is a Mac-only request.
enum BalanceRevealGate {
    /// `willHide` is the toggle's next value. Unlock is required only when a
    /// Mac is about to make hidden amounts visible.
    static func needsSystemUnlock(isMac: Bool, currentlyHidden: Bool, willHide: Bool) -> Bool {
        isMac && currentlyHidden && !willHide
    }

    /// Presents the system dialog. Returns true when the person confirms, or
    /// when the Mac has no password or Touch ID to ask for. Cancellation and a
    /// failed check leave the amounts hidden.
    @MainActor
    static func confirmReveal() async -> Bool {
        #if os(macOS)
        let context = LAContext()
        context.localizedCancelTitle = String(localized: "common.cancel")
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return true
        }
        do {
            return try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: String(localized: "settings.confirm_to_show_amounts")
            )
        } catch {
            return false
        }
        #else
        return true
        #endif
    }
}
