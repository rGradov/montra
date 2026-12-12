import AppIntents
import os
import SwiftData
import SwiftUI
#if os(iOS)
import UIKit
#endif
#if os(macOS)
import AppKit
import Carbon
#endif

@main
struct MontraApp: App {
    private let container: ModelContainer
    private let needsOnboarding: Bool
    private let opensCloudGate: Bool
    private let launchWasEmpty: Bool
    /// QA launches that screenshot the Analytics heat map open that screen
    /// directly; a normal launch keeps the Overview.
    private let launchRoute: Route
    private let launchSheet: AppSheet?
    @StateObject private var settings: SettingsStore
    @StateObject private var integration: LocalIntegration
    @StateObject private var rates: RateStore
    @StateObject private var sync = SyncService.shared
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    private let reminderService: ReminderService?
    @NSApplicationDelegateAdaptor(MontraAppDelegate.self) private var appDelegate
    #elseif os(iOS)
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
        // `-preview-cloud-onboarding` is the other welcome, for a Mac that already
        // has a ledger in iCloud. It is also a throwaway store, and it does not
        // play the intro.
        let previewOnboarding = CommandLine.arguments.contains("-preview-onboarding")
        let previewCloud = CommandLine.arguments.contains("-preview-cloud-onboarding")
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
        let container = previewOnboarding || previewCloud || rendersOnly || qaDemo
            ? ModelContainerFactory.make(inMemory: true)
            : ModelContainerFactory.make()
        self.container = container
        SyncService.shared.start(
            container: container,
            inMemory: container.configurations.contains { $0.isStoredInMemoryOnly }
        )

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
        } else if previewOnboarding || previewCloud {
            let suite = previewCloud ? "montra.preview.cloud" : "montra.preview"
            let previewDefaults = UserDefaults(suiteName: suite) ?? .standard
            previewDefaults.removePersistentDomain(forName: suite)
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
        _integration = StateObject(wrappedValue: LocalIntegration(
            container: container,
            available: !previewOnboarding && !previewCloud,
            settings: settings
        ))

        if previewCloud {
            CloudLedgerPreview.seed(context: container.mainContext)
            settings.isAwaitingCloudImport = true
        }

        // A store that already has accounts belongs to someone who has used the
        // app before the welcome flow existed: never put a first run on top of
        // their data. An empty store waits for iCloud before the welcome flow
        // is allowed to create anything. See `OnboardingLaunch`.
        let accountCount = previewOnboarding
            ? 0
            : ((try? container.mainContext.fetchCount(FetchDescriptor<Account>())) ?? 0)
        let operationCount = previewOnboarding
            ? 0
            : ((try? container.mainContext.fetchCount(FetchDescriptor<Operation>())) ?? 0)
        let onboardingRoute: OnboardingLaunch.Route = qaDemo
            ? .app
            : OnboardingLaunch.route(
                accountCount: accountCount,
                operationCount: operationCount,
                settings: settings,
                preferFresh: previewOnboarding
            )
        needsOnboarding = onboardingRoute != .app
        opensCloudGate = onboardingRoute == .cloud
        launchWasEmpty = !qaDemo && !previewOnboarding && accountCount == 0 && operationCount == 0

        #if os(macOS)
        if #available(macOS 26.0, *) {
            let isPersistent = container.configurations.contains { !$0.isStoredInMemoryOnly }
            let ledger = SpotlightLedger(
                context: container.mainContext, settings: settings, rates: rates, available: isPersistent
            )
            AppDependencyManager.shared.add(dependency: ledger)
        }

        if container.configurations.allSatisfy({ !$0.isStoredInMemoryOnly }) {
            let service = ReminderService(container: container, settings: settings)
            service.start()
            reminderService = service
        } else {
            reminderService = nil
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
        .defaultLaunchBehavior(MontraAppDelegate.isLoginLaunch ? .suppressed : .automatic)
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

            CommandGroup(after: .appInfo) {
                Button(String(localized: "app.check_for_updates")) {
                    MontraUpdater.shared.checkForUpdates()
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
            initialSheet: launchSheet,
            opensCloudGate: opensCloudGate,
            launchWasEmpty: launchWasEmpty
        )
            .environmentObject(settings)
            .environmentObject(rates)
            .environmentObject(integration)
            .environmentObject(sync)
            .modelContainer(container)
            .onChange(of: scenePhase) { _, phase in
                // Coming back to the app is the best moment to notice what
                // CloudKit delivered while it was in the background.
                if phase == .active { sync.refresh() }
            }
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
    /// Min and max width are both this value: the window cannot be dragged
    /// wider or narrower. Height still resizes down to `minHeight`.
    static let width: CGFloat = 980
    static let minHeight: CGFloat = 700
    static let defaultHeight: CGFloat = 700

    /// Live resize keeps the designed width and the proposed height, floored
    /// at the existing minimum. It does not impose a maximum height.
    static func resizedSize(proposed: CGSize) -> CGSize {
        CGSize(width: width, height: max(proposed.height, minHeight))
    }

    /// Zoom may grow the window vertically. The width and the current
    /// horizontal origin stay put.
    static func standardFrame(current: CGRect, proposed: CGRect) -> CGRect {
        var frame = proposed
        frame.origin.x = current.origin.x
        frame.size.width = width
        frame.size.height = max(proposed.height, minHeight)
        return frame
    }
}

/// Pins the window to the app's one width and clears the title bar, leaving the
/// traffic lights floating over the sidebar exactly as the reference does.
/// Vertical resizing stays available. Horizontal dragging does not change the width.
#if os(macOS)
private struct WindowConfigurator: NSViewRepresentable {
    func makeCoordinator() -> WidthLock { WidthLock() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { context.coordinator.configure(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { context.coordinator.configure(nsView.window) }
    }
}

/// Holds the window at `AppWindowLayout.width` even when SwiftUI resets the
/// size limits. The previous delegate still receives the messages it implements.
private final class WidthLock: NSObject, NSWindowDelegate {
    /// `MONTRA_ANALYTICS_SHOT` keeps the window's top-left corner on the screen's
    /// top-left corner so `screencapture -R 0,0,<w>,<h>` frames the window.
    private static var didFocusShotWindow = false
    private weak var forwarded: NSWindowDelegate?
    private var isSnapping = false

    func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.styleMask.insert(.resizable)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(AppColors.surfaceBase)
        let minimum = NSSize(width: AppWindowLayout.width, height: AppWindowLayout.minHeight)
        let maximum = NSSize(width: AppWindowLayout.width, height: .greatestFiniteMagnitude)
        window.minSize = minimum
        window.maxSize = maximum
        window.contentMinSize = minimum
        window.contentMaxSize = maximum
        install(on: window)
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

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let proposed = forwarded?.windowWillResize?(sender, to: frameSize) ?? frameSize
        return AppWindowLayout.resizedSize(proposed: proposed)
    }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        let proposed = forwarded?.windowWillUseStandardFrame?(window, defaultFrame: newFrame) ?? newFrame
        return AppWindowLayout.standardFrame(current: window.frame, proposed: proposed)
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else {
            forwarded?.windowDidResize?(notification)
            return
        }
        let locked = AppWindowLayout.resizedSize(proposed: window.frame.size)
        // Live resize is clamped in `windowWillResize`. Snapping mid-drag fights that gesture.
        if !isSnapping, !window.inLiveResize, abs(window.frame.width - locked.width) > 1 {
            isSnapping = true
            var frame = window.frame
            frame.size = locked
            window.setFrame(frame, display: true)
            isSnapping = false
            return
        }
        forwarded?.windowDidResize?(notification)
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return forwarded?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let forwarded, forwarded.responds(to: aSelector) {
            return forwarded
        }
        return super.forwardingTarget(for: aSelector)
    }

    private func install(on window: NSWindow) {
        guard window.delegate !== self else { return }
        if let existing = window.delegate {
            forwarded = existing
        }
        window.delegate = self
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
    /// Set when the real store could not be opened and the app fell back to
    /// memory. Settings shows it, because writes to an in-memory store vanish.
    private(set) static var openFailure: String?

    static let schema = Schema([Account.self, Category.self, Operation.self, Period.self, PlannedOperation.self])

    static func make(inMemory: Bool = false) -> ModelContainer {
        // CloudKit mirroring needs an SQLite-backed store, so the in-memory
        // containers used by `-selftest`, snapshots and the onboarding preview
        // keep `.none` and stay offline and deterministic.
        let configuration = ModelConfiguration(
            "Montra",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: inMemory || !SyncService.supportsCloudKit
                ? .none : .private(SyncService.containerIdentifier)
        )
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // A corrupt store should not keep the app closed, but falling back to
            // memory silently would lose every write, so the failure is recorded
            // and Settings reports it.
            openFailure = error.localizedDescription
            return try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        }
    }
}

#if os(macOS)
/// Commits any pending edits before the app quits. The upload itself happens on
/// CloudKit's own schedule; nothing in the public API can push it.
final class MontraAppDelegate: NSObject, NSApplicationDelegate {
    static var isLoginLaunch: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
            || event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        !Self.isLoginLaunch
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MontraUpdater.shared.startIfNeeded()
        // Lets a launch prove the Update button's action without clicking.
        if CommandLine.arguments.contains("-check-for-updates") {
            MontraUpdater.shared.checkForUpdates()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { SyncService.shared.flush() }
        return .terminateNow
    }
}
#endif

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
