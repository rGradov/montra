import AppIntents
import os
import SwiftData
import SwiftUI
#if os(iOS)
import UIKit
#endif
#if os(macOS)
import Security
#endif

@main
struct MontraApp: App {
    private let container: ModelContainer
    private let needsOnboarding: Bool
    /// QA launches that screenshot the Analytics heat map open that screen
    /// directly; a normal launch keeps the Overview.
    private let launchRoute: Route
    private let launchSheet: AppSheet?
    @StateObject private var settings: SettingsStore
    @StateObject private var integration: LocalIntegration
    @StateObject private var rates: RateStore
    #if os(iOS)
    @UIApplicationDelegateAdaptor(IOSAppDelegate.self) private var appDelegate
    #endif

    @MainActor
    init() {
        AppFonts.register()
        #if os(macOS)
        if SelfTest.runIfRequested() { exit(0) }
        if OnboardingIntroSnapshot.renderIfRequested() { exit(0) }
        #else
        if let code = IOSSelfTest.runIfRequested() { exit(code) }
        #endif

        // `-preview-onboarding` runs the welcome flow on a throwaway store, so it
        // can be tried without touching real data. Used by the README and for QA.
        let previewOnboarding = CommandLine.arguments.contains("-preview-onboarding")
        // The snapshot runs render their own in-memory fixtures; opening the real
        // store here would still migrate it, so QA launches stay isolated too.
        let rendersOnly = CommandLine.arguments.contains("-snapshot")
            || CommandLine.arguments.contains("-animate-header")
            || CommandLine.arguments.contains("-animate-onboarding-intro")
        #if DEBUG
        let qaDemo = QAFixtures.isEnabled
        #else
        let qaDemo = false
        #endif
        let container = previewOnboarding || rendersOnly || qaDemo
            ? ModelContainerFactory.make(inMemory: true)
            : ModelContainerFactory.make()
        self.container = container

        let settings: SettingsStore
        if qaDemo {
            let qaDefaults = UserDefaults(suiteName: "montra.qa") ?? .standard
            qaDefaults.removePersistentDomain(forName: "montra.qa")
            settings = SettingsStore(defaults: qaDefaults)
            #if DEBUG
            if let appearance = QAFixtures.appearance { settings.appearance = appearance }
            // The same store the macOS snapshots render: same rows, same rates,
            // so the platforms are compared on identical figures.
            QAFixtures.seedStore(container.mainContext, settings: settings)
            #endif
        } else if previewOnboarding {
            let previewDefaults = UserDefaults(suiteName: "montra.preview") ?? .standard
            previewDefaults.removePersistentDomain(forName: "montra.preview")
            settings = SettingsStore(defaults: previewDefaults)
            #if DEBUG
            if let appearance = QAFixtures.appearance { settings.appearance = appearance }
            #endif
        } else {
            settings = SettingsStore()
        }
        let analyticsLaunch = ProcessInfo.processInfo.environment["MONTRA_ANALYTICS_SHOT"] == "1"
            || ProcessInfo.processInfo.environment["MONTRA_ANALYTICS_SCOPE"] != nil
        var initialRoute: Route = analyticsLaunch ? .analytics : .overview
        #if DEBUG
        if qaDemo {
            let accounts = (try? container.mainContext.fetch(
                FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortIndex)])
            )) ?? []
            initialRoute = QAFixtures.route(accounts: accounts) ?? initialRoute
        }
        #endif
        launchRoute = initialRoute
        #if DEBUG
        launchSheet = qaDemo ? QAFixtures.sheet : nil
        #else
        launchSheet = nil
        #endif
        _settings = StateObject(wrappedValue: settings)
        #if DEBUG
        let rates = qaDemo ? QAFixtures.makeRates() : RateStore()
        #else
        let rates = RateStore()
        #endif
        _rates = StateObject(wrappedValue: rates)
        _integration = StateObject(wrappedValue: LocalIntegration(container: container, available: !previewOnboarding))

        // A store that already has accounts belongs to someone who has used the
        // app before the welcome flow existed: never put a first run on top of
        // their data. Once the flow has been opened, only finishing it counts —
        // see `OnboardingLaunch`.
        let accountCount = previewOnboarding
            ? 0
            : ((try? container.mainContext.fetchCount(FetchDescriptor<Account>())) ?? 0)
        needsOnboarding = qaDemo
            ? false
            : (previewOnboarding
                || OnboardingLaunch.needsOnboarding(accountCount: accountCount, settings: settings))

        #if os(macOS)
        if #available(macOS 26.0, *) {
            let isPersistent = container.configurations.contains { !$0.isStoredInMemoryOnly }
            let ledger = SpotlightLedger(
                context: container.mainContext, settings: settings, rates: rates, available: isPersistent
            )
            AppDependencyManager.shared.add(dependency: ledger)
        }

        SnapshotRunner.runIfRequested(container: container, settings: settings)
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            root
                .background(WindowConfigurator())
                .frame(minWidth: AppWindowLayout.width, maxWidth: AppWindowLayout.width,
                       minHeight: AppWindowLayout.minHeight)
        }
        .defaultSize(width: AppWindowLayout.width, height: AppWindowLayout.defaultHeight)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandMenu(String(localized: "common.integration")) {
                Button(integration.enabled ? String(localized: "app.disable_local_api") : String(localized: "app.enable_local_api")) {
                    integration.setEnabled(!integration.enabled, onboardingComplete: settings.hasCompletedOnboarding)
                }
                .disabled(!settings.hasCompletedOnboarding)

                Button(String(localized: "app.copy_api_token")) { integration.copyToken() }
                    .disabled(!integration.active)

                Toggle(String(localized: "app.allow_deletion_via_api"), isOn: $integration.allowDelete)
                    .disabled(!integration.active)

                if let failure = integration.failure {
                    Text(failure)
                } else if integration.active {
                    Text("127.0.0.1:8766")
                }
            }

            CommandGroup(replacing: .newItem) {
                Button(String(localized: "transaction.new")) {
                    NotificationCenter.default.post(name: .montraNewOperation, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button(String(localized: "account.new")) {
                    NotificationCenter.default.post(name: .montraNewAccount, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }

            CommandGroup(after: .sidebar) {
                Divider()
                Button(String(localized: "navigation.overview")) { NotificationCenter.default.post(name: .montraGoOverview, object: nil) }
                    .keyboardShortcut("1", modifiers: .command)
                Button(String(localized: "transaction.all")) { NotificationCenter.default.post(name: .montraGoOperations, object: nil) }
                    .keyboardShortcut("2", modifiers: .command)
                Button(String(localized: "navigation.categories")) { NotificationCenter.default.post(name: .montraGoCategories, object: nil) }
                    .keyboardShortcut("3", modifiers: .command)
                Button(String(localized: "navigation.analytics")) { NotificationCenter.default.post(name: .montraGoAnalytics, object: nil) }
                    .keyboardShortcut("4", modifiers: .command)
                Button(String(localized: "navigation.settings")) { NotificationCenter.default.post(name: .montraGoSettings, object: nil) }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
        #else
        // One shared `ModelContainer` for every window: a second container over
        // the same store is the classic SwiftData trap. A window opens on the
        // tab it was asked for (`openWindow(id:value:)`), otherwise on the
        // launch route.
        WindowGroup(id: AppSceneID.main, for: AppTab.self) { tab in
            root(initialTab: tab.wrappedValue)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1180, height: 820)
        .commands {
            IOSAppCommands()
        }
        #endif
    }

    private var root: some View {
        root(initialTab: nil)
    }

    @ViewBuilder
    private func root(initialTab: AppTab?) -> some View {
        AppRootView(
            initialRoute: initialTab?.route ?? launchRoute,
            needsOnboarding: needsOnboarding,
            initialSheet: launchSheet
        )
            .environmentObject(settings)
            .environmentObject(rates)
            .environmentObject(integration)
            .modelContainer(container)
            .onChange(of: settings.hasCompletedOnboarding, initial: true) { _, completed in
                integration.startIfEnabled(onboardingComplete: completed)
            }
            #if os(iOS)
            .preferredColorScheme(settings.appearance.colorScheme)
            .tint(AppColors.accent)
            #endif
    }
}

extension Notification.Name {
    static let montraNewOperation = Notification.Name("montra.newOperation")
    static let montraNewAccount = Notification.Name("montra.newAccount")
    static let montraGoOverview = Notification.Name("montra.go.overview")
    static let montraGoOperations = Notification.Name("montra.go.operations")
    static let montraGoCategories = Notification.Name("montra.go.categories")
    static let montraGoAnalytics = Notification.Name("montra.go.analytics")
    static let montraGoSettings = Notification.Name("montra.go.settings")
}

enum AppWindowLayout {
    /// The reference app keeps one width and lets only the height change, so the
    /// sidebar and the page column always hold their proportions.
    static let width: CGFloat = 980
    static let minHeight: CGFloat = 700
    static let defaultHeight: CGFloat = 700
}

/// Pins the window to the app's one width and clears the title bar, leaving the
/// traffic lights floating over the sidebar exactly as the reference does.
#if os(macOS)
private struct WindowConfigurator: NSViewRepresentable {
    /// `MONTRA_ANALYTICS_SHOT` keeps the window's top-left corner on the screen's
    /// top-left corner so `screencapture -R 0,0,<w>,<h>` frames the window.
    private static var didFocusShotWindow = false

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { configure(nsView.window) }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.styleMask.insert(.resizable)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(AppColors.surfaceBase)
        window.minSize = NSSize(width: AppWindowLayout.width, height: AppWindowLayout.minHeight)
        window.maxSize = NSSize(width: AppWindowLayout.width, height: .greatestFiniteMagnitude)
        if abs(window.frame.width - AppWindowLayout.width) > 1 {
            var frame = window.frame
            let height = max(frame.height, AppWindowLayout.defaultHeight)
            frame.size = NSSize(width: AppWindowLayout.width, height: height)
            window.setFrame(frame, display: true)
        }
        if ProcessInfo.processInfo.environment["MONTRA_ANALYTICS_SHOT"] == "1" {
            pinForShots(window)
        }
    }

    private func pinForShots(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        // The menu bar keeps a normal window out of the screen's very top strip, so
        // the harness pins the window to the usable area's top-left corner and
        // captures that exact rect. The telemetry reports it as `window`.
        let visible = screen.visibleFrame
        let target = NSPoint(
            x: visible.minX,
            y: visible.maxY - window.frame.height
        )
        if abs(window.frame.minX - target.x) > 0.5 || abs(window.frame.minY - target.y) > 0.5 {
            window.setFrameOrigin(target)
        }
        guard !Self.didFocusShotWindow else { return }
        Self.didFocusShotWindow = true
        window.makeKeyAndOrderFront(nil)
        NSRunningApplication.current.activate()
    }
}
#endif

enum ModelContainerFactory {
    private static let logger = Logger(subsystem: "app.finance.montra", category: "cloudkit")
    static let schema = Schema([Account.self, Category.self, Operation.self, Period.self, PlannedOperation.self])

    /// False in the simulator and in unsigned/ad-hoc builds (no iCloud
    /// entitlement). Signed device/TestFlight/Mac builds take the CloudKit path.
    static var cloudSyncAvailable: Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let value = SecTaskCopyValueForEntitlement(
            task,
            "com.apple.developer.icloud-container-identifiers" as CFString,
            nil
        )
        return value != nil
        #elseif os(iOS)
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
        #else
        return false
        #endif
    }

    /// Set by `make`; the status screen only claims "connected" when CloudKit
    /// actually opened. A CloudKit failure falls back to the local store.
    private(set) static var isUsingCloudKit = false
    /// True when the build had an iCloud entitlement but CloudKit could not
    /// open; the UI then says "unavailable" rather than "off for this build".
    private(set) static var cloudInitFailed = false

    static func make(inMemory: Bool = false) -> ModelContainer {
        let wantsCloud = !inMemory
            && cloudSyncAvailable
            && UserDefaults.standard.bool(forKey: SyncPreference.key)
        let configuration = ModelConfiguration(
            "Montra",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: wantsCloud ? .private(SyncService.containerIdentifier) : .none
        )
        do {
            let container = try ModelContainer(for: schema, configurations: [configuration])
            isUsingCloudKit = wantsCloud
            cloudInitFailed = false
            return container
        } catch {
            // A missing/disabled iCloud container must not take the app down.
            // Keep the local store; the iCloud sheet reports sync as unavailable.
            if wantsCloud {
                logger.error("CloudKit container failed: \(error.localizedDescription)")
                let local = ModelConfiguration(
                    "Montra",
                    schema: schema,
                    isStoredInMemoryOnly: false,
                    cloudKitDatabase: .none
                )
                if let localContainer = try? ModelContainer(for: schema, configurations: [local]) {
                    isUsingCloudKit = false
                    cloudInitFailed = true
                    logger.notice("Fell back to the local store after CloudKit failed.")
                    return localContainer
                }
            }
            isUsingCloudKit = false
            cloudInitFailed = wantsCloud
            logger.error("Local store failed too; using memory: \(error.localizedDescription)")
            // A corrupt local store should not keep the app closed either; fall
            // back to memory and let the user reset from Settings.
            assertionFailure(String(localized: "storage.open_error \(error.localizedDescription)"))
            return try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        }
    }
}

#if os(iOS)
/// CloudKit mirroring needs a device token for silent pushes. Registering does
/// not ask for alert permission; SwiftData still owns the actual sync.
final class IOSAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Logger(subsystem: "app.finance.montra", category: "cloudkit")
            .error("Remote notifications registration failed: \(error.localizedDescription)")
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        completionHandler(.newData)
    }
}
#endif
