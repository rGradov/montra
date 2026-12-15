import CloudKit
import CoreData
import Foundation
import OSLog
import SwiftData
#if os(macOS)
import Security
#endif

/// What the sidebar and Settings can honestly say about iCloud.
///
/// SwiftData mirrors the store through `NSPersistentCloudKitContainer`. The
/// system normally chooses when a transfer runs. The sidebar reload button and
/// a restored backup ask that transfer to run now. The connected state reports
/// whether iCloud is usable and when the last import finished successfully,
/// including an import that brought no new rows.
enum CloudSyncState: Equatable {
    /// No iCloud capability in this build, or sync was switched off.
    case notConfigured
    /// The person is not signed in to iCloud on this Mac.
    case noAccount
    /// iCloud is restricted, typically by a managed Mac.
    case restricted
    /// The account state could not be determined.
    case unknown
    /// iCloud is usable. The date is the last successful import, not the newest transaction.
    case active(lastPull: Date?)
    case failed(String)

    var isConnected: Bool {
        if case .active = self { return true }
        return false
    }

    /// `.unknown` is not an error and not a success, so it is the only state
    /// that stays neutral.
    var needsAttention: Bool {
        switch self {
        case .noAccount, .restricted, .failed, .notConfigured: true
        case .unknown, .active: false
        }
    }
}

/// Presentation for the state. Kept beside the enum so every surface shows the
/// same words, symbol and tone instead of inventing its own.
struct CloudSyncAppearance {
    let symbol: String
    let tone: AppBadge.Tone
    /// One or two words for a badge.
    let badge: String
    /// True when the state needs the person's attention. Fed from
    /// `CloudSyncState.needsAttention` so the icon and the badge can never
    /// disagree about it.
    let needsAttention: Bool
    /// A full sentence for a sheet subtitle or a Settings value.
    let sentence: String
    /// Short form that fits the 240 pt sidebar.
    let compact: String
    /// Action offered when the state is actionable.
    let action: String?
}

/// Reads iCloud availability and the last successful import, so the UI can show
/// the real state instead of inventing progress. A connected Mac can also ask
/// the mirror to export and import immediately.
@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()
    private static let mirrorLogger = Logger(subsystem: "app.finance.montra", category: "cloudkit")

    /// The value the app uses once the container exists in the developer
    /// account and the entitlement is added. Derived from the bundle id because
    /// CloudKit containers are named `iCloud.<bundle id>`.
    nonisolated static let containerIdentifier = "iCloud.\(Bundle.main.bundleIdentifier ?? "com.example.montra")"

    // Ad-hoc macOS builds have no iCloud entitlements. Creating CKContainer
    // without them traps before accountStatus() can throw a Swift error.
    nonisolated static let supportsCloudKit: Bool = {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        func values(_ name: String) -> [String] {
            SecTaskCopyValueForEntitlement(task, name as CFString, nil) as? [String] ?? []
        }
        return values("com.apple.developer.icloud-services").contains("CloudKit")
            && values("com.apple.developer.icloud-container-identifiers").contains(containerIdentifier)
        #else
        return true
        #endif
    }()

    /// `nil` while the first account check is still running, so nothing flashes
    /// "not connected" during launch.
    @Published private(set) var state: CloudSyncState?

    /// True from a disk launch until the first CloudKit import ends, or until
    /// the account cannot sync at all. An empty store in that window must not
    /// grow its own categories, periods, or onboarding rows.
    @Published private(set) var importMayBePending = false

    /// True once an import event has finished. Combined with an empty store it
    /// means this iCloud has no ledger yet.
    @Published private(set) var importDidFinish = false

    /// Bumps every time an import ends, including ones after the first, so the
    /// ledger can collapse rows that arrived twice.
    @Published private(set) var importEpoch = 0

    /// True while a person asked for a transfer and its export and import have
    /// not both finished. Automatic transfers stay quiet.
    @Published private(set) var isRequestingSync = false

    /// End of the last import that finished without an error. Stays put when an
    /// import fails, and moves even when the import brought no new rows.
    private(set) var lastSuccessfulPull: Date?

    /// This Mac's pull clock. Not part of the ledger and not written into a
    /// `.montra` backup: another Mac pulls on its own schedule.
    static let lastSuccessfulImportDefaultsKey = "montra.sync.lastSuccessfulImportAt"

    private var isEnabled = false
    private var timer: Timer?
    private var container: ModelContainer?
    private var importObserver: NSObjectProtocol?
    /// One in-flight check at a time. Launch, window activation and the sheet can
    /// all ask at once, and a late stale answer must not overwrite a fresh one.
    private var refreshTask: Task<Void, Never>?
    /// Invalidates a spinner when a newer request, or `stop`, supersedes it.
    private var syncRequestGeneration = 0
    private var transferInFlight = false
    @Published private(set) var importFailed = false
    @Published private(set) var exportFailed = false
    @Published private var requestFailed = false
    @Published var hasLedgerConflicts = false
    private var lastAutomaticSyncRequest = Date.distantPast

    private init() {}

    static func previewWithExportFailure() -> SyncService {
        let service = SyncService()
        service.state = .active(lastPull: nil)
        service.noteExportFinished(succeeded: false)
        return service
    }

    var isConnected: Bool { state?.isConnected ?? false }

    var appearance: CloudSyncAppearance {
        if isConnected {
            if hasLedgerConflicts {
                return Self.warning(
                    String(localized: "sync.conflict_compact"),
                    sentence: String(localized: "sync.conflict_sentence")
                )
            }
            if importFailed || exportFailed || requestFailed {
                let sentence: String
                if exportFailed {
                    sentence = String(localized: "sync.export_failed_sentence")
                } else if importFailed {
                    sentence = String(localized: "sync.import_failed_sentence")
                } else {
                    sentence = String(localized: "sync.transfer_unavailable_sentence")
                }
                return Self.warning(String(localized: "sync.transfer_failed_compact"), sentence: sentence)
            }
        }
        return Self.appearance(for: state)
    }

    private static func warning(_ compact: String, sentence: String) -> CloudSyncAppearance {
        CloudSyncAppearance(
            symbol: "exclamationmark.icloud",
            tone: .warning,
            badge: compact,
            needsAttention: true,
            sentence: sentence,
            compact: compact,
            action: nil
        )
    }

    static func appearance(for state: CloudSyncState?) -> CloudSyncAppearance {
        guard let state else {
            return CloudSyncAppearance(
                symbol: "icloud",
                tone: .neutral,
                badge: String(localized: "sync.badge_checking"),
                needsAttention: false,
                sentence: String(localized: "sync.checking"),
                compact: String(localized: "sync.compact_checking"),
                action: nil
            )
        }
        switch state {
        case .active(let lastPull):
            return CloudSyncAppearance(
                symbol: "checkmark.icloud",
                tone: .safe,
                badge: String(localized: "sync.badge_on"),
                needsAttention: false,
                sentence: lastPullText(lastPull),
                compact: compactText(lastPull),
                action: nil
            )
        case .noAccount:
            return CloudSyncAppearance(
                symbol: "icloud.slash",
                tone: .warning,
                badge: String(localized: "sync.badge_off"),
                needsAttention: true,
                sentence: String(localized: "sync.no_account_sentence"),
                compact: String(localized: "sync.compact_no_account"),
                action: String(localized: "sync.open_icloud_settings")
            )
        case .restricted:
            return CloudSyncAppearance(
                symbol: "lock.icloud",
                tone: .warning,
                badge: String(localized: "sync.badge_off"),
                needsAttention: true,
                sentence: String(localized: "sync.restricted_sentence"),
                compact: String(localized: "sync.compact_restricted"),
                action: String(localized: "sync.open_icloud_settings")
            )
        case .unknown:
            return CloudSyncAppearance(
                symbol: "icloud",
                tone: .neutral,
                badge: String(localized: "sync.badge_unknown"),
                needsAttention: false,
                sentence: String(localized: "sync.unknown_sentence"),
                compact: String(localized: "sync.compact_unknown"),
                action: String(localized: "sync.try_again")
            )
        case .failed:
            return CloudSyncAppearance(
                symbol: "exclamationmark.icloud",
                tone: .danger,
                badge: String(localized: "sync.badge_failed"),
                needsAttention: true,
                sentence: String(localized: "sync.failed_sentence"),
                compact: String(localized: "sync.compact_failed"),
                action: String(localized: "sync.try_again")
            )
        case .notConfigured:
            return CloudSyncAppearance(
                symbol: "icloud.slash",
                tone: .neutral,
                badge: String(localized: "sync.badge_off"),
                needsAttention: true,
                sentence: String(localized: "sync.not_configured_sentence"),
                compact: String(localized: "sync.compact_off"),
                action: nil
            )
        }
    }

    /// An absolute time of the last successful import. A relative "3 min ago"
    /// was easy to misread, and the value is the pull, not the newest transaction.
    private static func lastPullText(_ date: Date?) -> String {
        guard let date else { return String(localized: "sync.no_changes_yet") }
        let calendar = Calendar.current
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(AppLocalization.locale))
        if calendar.isDateInToday(date) {
            return String(localized: "sync.last_change_today \(time)")
        }
        return String(localized: "sync.last_change \(date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(AppLocalization.locale)))")
    }

    private static func compactText(_ date: Date?) -> String {
        guard let date else { return String(localized: "sync.compact_on") }
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(AppLocalization.locale))
        return String(localized: "sync.compact_on_at \(time)")
    }

    /// Starts the heartbeat. `inMemory` keeps everything off so `-selftest` and
    /// the snapshot runs never touch the network.
    func start(container: ModelContainer, inMemory: Bool) {
        self.container = inMemory ? nil : container
        guard !inMemory, Self.supportsCloudKit else {
            stop()
            return
        }
        isEnabled = true
        lastSuccessfulPull = UserDefaults.standard.object(forKey: Self.lastSuccessfulImportDefaultsKey) as? Date
        if !importDidFinish { importMayBePending = true }
        observeMirrorEvents()
        refresh()
        timer?.invalidate()
        // CloudKit decides when to transfer. The import event, not this timer,
        // moves the sidebar clock. Two minutes is enough to ask again.
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
                self?.requestSync()
            }
        }
    }

    /// Turns the heartbeat off. Used by teardown and by tests; the state becomes
    /// an honest "off" rather than a permanent "checking".
    func stop() {
        timer?.invalidate()
        timer = nil
        if let importObserver {
            NotificationCenter.default.removeObserver(importObserver)
            self.importObserver = nil
        }
        isEnabled = false
        state = .notConfigured
        importMayBePending = false
        importDidFinish = false
        importEpoch = 0
        isRequestingSync = false
        lastSuccessfulPull = nil
        syncRequestGeneration += 1
        transferInFlight = false
        importFailed = false
        exportFailed = false
        requestFailed = false
        hasLedgerConflicts = false
    }

    /// An import event ended. Tests call this directly; the notification
    /// observer is the production path.
    ///
    /// `succeeded` is the import's own result, the same idea as an HTTP 200:
    /// the pull finished cleanly. An empty pull still counts. A failure leaves
    /// the previous time in place. The in-memory self-test never writes the
    /// clock into this Mac's defaults.
    func noteImportFinished(succeeded: Bool = false, at endDate: Date? = nil) {
        importDidFinish = true
        importMayBePending = false
        importFailed = !succeeded
        guard succeeded, let endDate else { return }
        importEpoch += 1
        lastSuccessfulPull = endDate
        if isEnabled {
            UserDefaults.standard.set(endDate, forKey: Self.lastSuccessfulImportDefaultsKey)
        }
        if case .active = state {
            state = .active(lastPull: endDate)
        }
    }

    func noteExportFinished(succeeded: Bool) {
        exportFailed = !succeeded
    }

    func noteMirrorEvent(
        _ type: NSPersistentCloudKitContainer.EventType,
        succeeded: Bool,
        at endDate: Date,
        error: NSError?
    ) {
        if !succeeded {
            let domain = error?.domain ?? "unknown"
            let code = error?.code ?? 0
            // Core Data cancels redundant queued requests (TN3163) and can
            // defer work until the system permits it to run. Neither event
            // completes an import or supersedes any previous transfer error.
            if type != .setup, domain == NSCocoaErrorDomain, code == 134417 || code == 134419 {
                Self.mirrorLogger.info("CloudKit event \(type.rawValue, privacy: .public) deferred: \(domain, privacy: .public) \(code, privacy: .public)")
                return
            }
            Self.mirrorLogger.error("CloudKit event \(type.rawValue, privacy: .public) failed: \(domain, privacy: .public) \(code, privacy: .public)")
            if let error {
                for code in Self.nestedMirrorErrorCodes(error) {
                    Self.mirrorLogger.error("CloudKit nested error: \(code, privacy: .public)")
                }
            }
        }
        switch type {
        case .import: noteImportFinished(succeeded: succeeded, at: endDate)
        case .export: noteExportFinished(succeeded: succeeded)
        case .setup: break
        @unknown default: break
        }
    }

    /// Keep record IDs and descriptions out of the diagnostics.
    static func nestedMirrorErrorCodes(_ root: NSError) -> [String] {
        var pending = [root]
        var visited: Set<ObjectIdentifier> = [ObjectIdentifier(root)]
        var codes: Set<String> = []
        while let error = pending.popLast() {
            let partialErrors = error.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: NSError]
            var children = partialErrors.map { Array($0.values) } ?? []
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
                children.append(underlying)
            }
            for child in children where visited.insert(ObjectIdentifier(child)).inserted {
                codes.insert("\(child.domain) \(child.code)")
                pending.append(child)
            }
        }
        return codes.sorted()
    }

    private func observeMirrorEvents() {
        guard importObserver == nil else { return }
        importObserver = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event,
                  let endDate = event.endDate else { return }
            let type = event.type
            let succeeded = event.succeeded
            let error = event.error as NSError?
            Task { @MainActor in
                guard let self, self.isEnabled else { return }
                self.noteMirrorEvent(type, succeeded: succeeded, at: endDate, error: error)
            }
        }
    }

    /// The account cannot deliver a ledger, so waiting would never end.
    private func settleWithoutImport() {
        importMayBePending = false
    }

    /// Re-reads the account state. Called at launch, on a timer, when the window
    /// becomes active, and from the sheet. The pull time arrives with the import event.
    func refresh() {
        guard isEnabled, refreshTask == nil else { return }
        refreshTask = Task { @MainActor in
            defer { refreshTask = nil }
            await refreshStatus()
        }
    }

    private func refreshStatus() async {
        do {
            let status = try await CKContainer(identifier: Self.containerIdentifier).accountStatus()
            switch status {
            case .available:
                if case .active = state { return }
                state = .active(lastPull: lastSuccessfulPull)
            case .noAccount:
                state = .noAccount
                settleWithoutImport()
            case .restricted:
                state = .restricted
                settleWithoutImport()
            case .couldNotDetermine, .temporarilyUnavailable:
                state = .unknown
            @unknown default:
                state = .unknown
            }
        } catch {
            state = .failed(error.localizedDescription)
            settleWithoutImport()
        }
    }

    /// Asks the mirror to export and import now.
    ///
    /// A button press or a restored backup passes `userInitiated` and the
    /// sidebar icon spins until both activities call back. Opening the app and
    /// the two-minute heartbeat use the quiet path, and they wait 30 seconds
    /// between attempts so a burst of activations does not queue transfers.
    func requestSync(userInitiated: Bool = false) {
        guard isEnabled, isConnected else { return }
        if transferInFlight {
            if userInitiated { isRequestingSync = true }
            return
        }
        if !userInitiated, Date().timeIntervalSince(lastAutomaticSyncRequest) < 30 { return }
        syncRequestGeneration += 1
        let generation = syncRequestGeneration
        lastAutomaticSyncRequest = .now
        transferInFlight = true
        isRequestingSync = userInitiated

        let started = CloudKitTransfer.request(in: container, importing: true) { [weak self] in
            Task { @MainActor in self?.requestExport(generation) }
        }
        if !started {
            requestExport(generation, importUnavailable: true)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, generation == self.syncRequestGeneration, self.transferInFlight else { return }
            self.requestFailed = true
            self.finishSyncRequest(generation)
        }
    }

    private func requestExport(_ generation: Int, importUnavailable: Bool = false) {
        guard generation == syncRequestGeneration, transferInFlight else { return }
        let started = CloudKitTransfer.request(in: container, importing: false) { [weak self] in
            Task { @MainActor in self?.finishSyncRequest(generation) }
        }
        requestFailed = importUnavailable || !started
        if !started { finishSyncRequest(generation) }
    }

    private func finishSyncRequest(_ generation: Int) {
        guard generation == syncRequestGeneration else { return }
        transferInFlight = false
        isRequestingSync = false
    }

    /// Called before the app terminates. SwiftData saves on every write, so this
    /// only catches a context that was edited but not yet committed.
    func flush() {
        guard let context = container?.mainContext else { return }
        if context.hasChanges {
            try? context.save()
        }
    }
}
