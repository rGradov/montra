import CloudKit
import Foundation

/// Device-local opt-in. Sync is off until the person turns it on in Settings.
enum SyncPreference {
    static let key = "montra.icloudSyncEnabled"
}

/// The seam for iCloud. Montra writes everything through its repositories and
/// keeps every model CloudKit-safe, so turning sync on is a configuration change
/// plus a container, not a rewrite. Until then the app says so honestly.
enum CloudSyncState: Equatable {
    case notConfigured
    case ready
    case syncing
    case failed(String)

    var title: String {
        switch self {
        case .notConfigured: String(localized: "common.not_connected")
        case .ready: String(localized: "sync.connected")
        case .syncing: String(localized: "common.syncing")
        case .failed: String(localized: "common.error")
        }
    }

    var isConnected: Bool {
        switch self {
        case .ready: true
        case .syncing, .notConfigured, .failed: false
        }
    }
}

protocol SyncProvider {
    var identifier: String { get }
    func start() async throws
    func stop()
}

@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()

    /// The value the app will use once the container is created in the developer
    /// account and the entitlement is added. Kept here so no code has to guess it.
    nonisolated static let containerIdentifier = "iCloud.\(Bundle.main.bundleIdentifier ?? "com.example.montra")"

    @Published private(set) var state: CloudSyncState = .notConfigured

    var isConnected: Bool { state.isConnected }

    private init() {}

    private var didStart = false

    /// Starts once. With no entitlement/provider the screen stays honest.
    func startIfNeeded(provider: SyncProvider?) async {
        let canRetry: Bool
        if case .failed = state { canRetry = true } else { canRetry = !didStart }
        guard canRetry else { return }
        didStart = true
        await start(provider: provider)
    }

    func markUnavailable() {
        state = .failed("CloudKit container is unavailable.")
    }

    func start(provider: SyncProvider?) async {
        guard let provider else {
            state = .notConfigured
            return
        }
        state = .syncing
        do {
            try await provider.start()
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

/// Checks the real iCloud account. SwiftData owns the record sync; this provider
/// only replaces the old fake status so Settings can say connected/unavailable.
struct CloudKitProvider: SyncProvider {
    let identifier: String

    func start() async throws {
        let container = CKContainer(identifier: identifier)
        let status = try await container.accountStatus()
        guard status == .available else {
            throw NSError(
                domain: "Montra.CloudKit",
                code: Int(status.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "iCloud account is not available."]
            )
        }
    }

    func stop() {}
}
