import CloudKit
import SwiftData
import SwiftUI

struct AppRootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var rates: RateStore
    @EnvironmentObject private var sync: SyncService

    @Query(sort: [SortDescriptor(\Account.sortIndex, order: .forward)]) private var accounts: [Account]
    @Query(sort: [SortDescriptor(\Category.sortIndex, order: .forward)]) private var categories: [Category]
    @Query private var operations: [Operation]
    @Query(sort: [SortDescriptor(\Period.start, order: .forward)]) private var periods: [Period]

    @StateObject private var app: AppModel
    @StateObject private var headerHost = DetailHeaderHost()
    @StateObject private var viewedPeriods = ViewedPeriodStore()
    @State private var didBootstrap = false
    @State private var showsOnboarding: Bool
    @State private var showsOnboardingIntro: Bool
    @State private var showsCloudGate: Bool
    @State private var isOnboardingExiting = false
    @State private var sessionAccountID: UUID?
    @State private var showsRemoteLedgerNote = false
    @State private var seedDeferred = false
    @State private var periodRevision = 0
    @State private var lastSheetID: String?
    @State private var onboardingReplay: OnboardingReplay?
    @State private var isReplayExiting = false
    @State private var onboardingHeroSource: OnboardingHeroFrame?
    @State private var welcomeArtworkFrame: CGRect = .zero
    @State private var sidebarAccountFrames: [UUID: CGRect] = [:]
    @State private var heroAccount: Account?
    @State private var heroPosition: CGPoint = .zero
    @State private var heroSize: CGSize = .zero
    @State private var heroScale: CGFloat = 1
    @State private var heroShowsChrome = true
    @State private var hiddenSidebarAccountID: UUID?
    #if os(macOS)
    @ObservedObject private var updates = MontraUpdater.shared
    #endif

    private let initialSheet: AppSheet?
    /// The store had no accounts and no operations when the process started.
    private let launchWasEmpty: Bool
    /// Snapshots draw the update button without an appcast. A normal launch ignores this.
    private let showsUpdatePreview: Bool

    init(
        initialRoute: Route = .overview,
        needsOnboarding: Bool = false,
        initialSheet: AppSheet? = nil,
        opensCloudGate: Bool = false,
        launchWasEmpty: Bool = false,
        showsUpdatePreview: Bool = false
    ) {
        _app = StateObject(wrappedValue: AppModel(route: initialRoute))
        _showsOnboarding = State(initialValue: needsOnboarding)
        _showsOnboardingIntro = State(initialValue: needsOnboarding && !opensCloudGate)
        _showsCloudGate = State(initialValue: opensCloudGate)
        self.initialSheet = initialSheet
        self.launchWasEmpty = launchWasEmpty
        self.showsUpdatePreview = showsUpdatePreview
    }

    var body: some View {
        ZStack {
            appShell
                .opacity(showsOnboarding && !isOnboardingExiting ? 0 : 1)
                .blur(radius: showsOnboarding && !isOnboardingExiting ? 10 : 0)
                .allowsHitTesting(!showsOnboarding)
                .accessibilityHidden(showsOnboarding || onboardingReplay != nil)

            if showsOnboarding {
                Group {
                    if showsCloudGate {
                        CloudLedgerWelcomeView(
                            onBeginFresh: beginFreshOnboarding,
                            onOpen: completeCloudWelcome
                        )
                    } else {
                        OnboardingFlowView(
                            resumeAccount: didBootstrap ? nil : accounts.first,
                            remoteLedgerNote: showsRemoteLedgerNote,
                            onAccountCreated: noteAccountCreated,
                            onFinish: completeOnboarding
                        )
                    }
                }
                    .background(AppColors.surfaceBase)
                    .opacity(isOnboardingExiting ? 0 : 1)
                    .blur(radius: isOnboardingExiting ? 12 : 0)
                    // The icon holds its focus until the mascot has landed on it
                    // and faded into it. The swap from the flying mascot to the
                    // painted one then happens out of focus, where the two cannot
                    // be told apart, and the icon focuses up around the mascot
                    // that is already in place.
                    .environment(\.welcomeArtworkWaitsForMori, isIntroVisible)
                    // The first run opens with Mori on the soundtrack's peak;
                    // the flow underneath waits, so a stray Return cannot skip it.
                    .disabled(isIntroVisible)
                    // The intro belongs on top of the flow, not beside it in the
                    // stack: its glow is bigger than the window, and as a sibling
                    // it would stretch the stack and push the welcome column down
                    // until the intro goes away.
                    .overlay {
                        if isIntroVisible {
                            OnboardingIntroView(
                                landing: OnboardingHero.flight(toArtwork: welcomeArtworkFrame),
                                onFinished: { showsOnboardingIntro = false }
                            )
                        }
                    }
                    .zIndex(10)
            }

            if let replay = onboardingReplay {
                onboardingReplayOverlay(replay)
            }

            if let account = heroAccount {
                OnboardingAccountHeroChip(
                    account: account,
                    masked: settings.hideBalances,
                    showsChrome: heroShowsChrome
                )
                .frame(width: heroSize.width, height: heroSize.height)
                .scaleEffect(heroScale)
                .position(heroPosition)
                .zIndex(30)
            }
        }
        .coordinateSpace(name: OnboardingHero.coordinateSpace)
        .onPreferenceChange(OnboardingHeroSourceKey.self) { onboardingHeroSource = $0 }
        .onPreferenceChange(SidebarAccountFramesKey.self) { sidebarAccountFrames = $0 }
        .onPreferenceChange(OnboardingWelcomeArtworkKey.self) { welcomeArtworkFrame = $0 ?? .zero }
        .animation(.easeInOut(duration: 0.45), value: isOnboardingExiting)
        .background {
            #if os(macOS)
            TouchBarHost(
                accounts: accounts.map {
                    .init(id: $0.id, name: $0.name, iconName: $0.iconName, isSavings: $0.isSavings)
                },
                route: app.route,
                isEnabled: canUseTouchBar,
                actions: .init(
                    openOverview: { app.open(.overview) },
                    openAnalytics: { app.open(.analytics) },
                    newOperation: {
                        app.present(.newOperation(OperationSource(account: selectedAccount, kind: nil)))
                    },
                    openAccount: { id in
                        guard accounts.contains(where: { $0.id == id }) else { return }
                        app.open(.account(id))
                    }
                )
            )
            #endif
        }
        .environmentObject(viewedPeriods)
        .onChange(of: periodIDKey) { _, _ in
            viewedPeriods.clamp(toExisting: periods)
        }
        .sheet(item: $app.sheet) { sheet in
            sheetContent(sheet)
                .environmentObject(settings)
                .environmentObject(rates)
                .environmentObject(viewedPeriods)
        }
        #if os(iOS)
        // The iPad menu bar and hardware keyboard act on the focused window's
        // model. macOS keeps its `NotificationCenter` menu bus below.
        .focusedSceneValue(\.appModel, app)
        #endif
        .task {
            // Duplicates can already be on disk from an earlier import. Collapse
            // them before the screens read the store, and again after each import.
            sync.hasLedgerConflicts = LedgerReconcile.run(context: context).hasConflicts
            // The welcome flow creates the categories and the first account; a
            // launch that opens onboarding must not seed the full default set
            // behind it.
            if !showsOnboarding {
                commitLedgerBootstrap()
                if let initialSheet { app.present(initialSheet) }
            }
            // With Reduce Motion on the intro is skipped; mark it consumed so
            // toggling the setting later cannot make it appear retroactively.
            if reduceMotion { showsOnboardingIntro = false }
            await rates.refreshIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            sync.refresh()
            sync.requestSync()
        }
        .onChange(of: sync.importMayBePending) { _, pending in
            if !pending { commitLedgerBootstrap() }
            guard showsCloudGate, !pending, ledgerIsEmpty() else { return }
            beginFreshOnboarding()
        }
        .onChange(of: sync.importEpoch) { _, epoch in
            guard epoch > 0 else { return }
            sync.hasLedgerConflicts = LedgerReconcile.run(context: context).hasConflicts
        }
        .onChange(of: showsOnboarding) { _, showing in
            if !showing { commitLedgerBootstrap() }
        }
        .onChange(of: accounts.count) { _, _ in adoptImportedLedgerIfNeeded() }
        .onChange(of: operations.count) { _, _ in
            adoptImportedLedgerIfNeeded()
            if sync.hasLedgerConflicts {
                sync.hasLedgerConflicts = (try? LedgerReconcile.hasConflicts(in: context)) ?? true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            sync.refresh()
        }
        .onChange(of: settings.rule) { _, _ in
            PeriodService.regenerate(context: context, settings: settings)
        }
        .onChange(of: app.sheet?.id) { _, newID in
            // The header sits behind the sheet, so its animation would play
            // unseen. Replay it once the sheet is gone.
            if newID == nil, lastSheetID == AppSheet.periods.id {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    withAnimation(.easeInOut(duration: 0.4)) { periodRevision += 1 }
                }
            }
            lastSheetID = newID
        }
        .onReceive(NotificationCenter.default.publisher(for: .montraNewOperation)) { _ in
            guard !isCovered else { return }
            app.present(.newOperation(OperationSource(account: nil, kind: nil)))
        }
        .onReceive(NotificationCenter.default.publisher(for: .montraNewAccount)) { _ in
            guard !isCovered else { return }
            app.present(.newAccount(isSavings: false))
        }
        .onReceive(NotificationCenter.default.publisher(for: .montraGoOverview)) { _ in
            guard !isCovered else { return }
            app.open(.overview)
        }
        .onReceive(NotificationCenter.default.publisher(for: .montraGoOperations)) { _ in
            guard !isCovered else { return }
            app.open(.operations)
        }
        .onReceive(NotificationCenter.default.publisher(for: .montraGoCategories)) { _ in
            guard !isCovered else { return }
            app.open(.categories)
        }
        .onReceive(NotificationCenter.default.publisher(for: .montraGoAnalytics)) { _ in
            guard !isCovered else { return }
            app.open(.analytics)
        }
        .onReceive(NotificationCenter.default.publisher(for: .montraGoSettings)) { _ in
            guard !isCovered else { return }
            app.open(.settings)
        }
    }

    @ViewBuilder
    private var appShell: some View {
        #if os(macOS)
        HStack(spacing: 0) {
            SidebarView(
                route: $app.route,
                accounts: accounts,
                categoryCount: categories.count,
                iCloud: sync.appearance,
                showsSyncButton: sync.isConnected,
                isSyncing: sync.isRequestingSync,
                onSync: { sync.requestSync(userInitiated: true) },
                hiddenAccountID: hiddenSidebarAccountID,
                onNewAccount: { app.present(.newAccount(isSavings: false)) },
                onNewSavingsAccount: { app.present(.newAccount(isSavings: true)) },
                onOpenAccount: { account in app.open(.account(account.id)) },
                onOpenSettings: { app.open(.settings) },
                onOpenAbout: { app.open(.about) },
                onOpenICloud: { app.present(.iCloud) }
            )

            Rectangle()
                .fill(AppColors.borderSubtle)
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .ignoresSafeArea(.container, edges: .top)

            detail
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.surfaceBase)
        #else
        // Five roots behind one bottom menu: the system tab bar on iPhone, the
        // custom Liquid Glass bar on iPad. Both own a `NavigationStack` per tab,
        // so each tab keeps its own page and history.
        IOSNavigationShell(
            app: app,
            rootContent: { tab in AnyView(screen(tab.route)) },
            destinationContent: { route in AnyView(screen(route)) }
        )
        #endif
    }

    private var isCovered: Bool {
        showsOnboarding || onboardingReplay != nil
    }

    #if os(macOS)
    /// Scheduled finds stay on this button. Onboarding and its replay cover the window.
    private var updateOffer: UpdateOffer? {
        guard !isCovered else { return nil }
        if showsUpdatePreview { return UpdateOffer(displayVersion: "1.3.0") }
        return updates.offer ?? UpdatePrompt.previewOffer()
    }

    /// Centered in the detail column. A full-window inset would sit left of that
    /// center by half the sidebar, and it would also shorten the sidebar.
    @ViewBuilder
    private var updateButton: some View {
        if let offer = updateOffer {
            ZStack(alignment: .bottom) {
                UpdateBottomGlow(animates: !showsUpdatePreview)
                UpdateNowButton(
                    version: offer.displayVersion,
                    animates: !showsUpdatePreview
                ) {
                    updates.installAvailableUpdate()
                }
                .padding(.top, AppStyle.Spacing.xSmall)
                .padding(.bottom, AppStyle.Spacing.medium)
            }
            .frame(maxWidth: .infinity)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
    #endif

    /// The mascot intro is decorative: with Reduce Motion on, the welcome step
    /// opens directly and no music plays.
    private var isIntroVisible: Bool {
        showsOnboardingIntro && !reduceMotion
    }

    private var canUseTouchBar: Bool {
        !isCovered && app.sheet == nil
    }

    private var selectedAccount: Account? {
        guard case .account(let id) = app.route else { return nil }
        return accounts.first(where: { $0.id == id })
    }

    private var onboardingReplayOverlay: (OnboardingReplay) -> AnyView {
        { replay in
            AnyView(
                ZStack(alignment: .topTrailing) {
                    OnboardingFlowView(onFinish: finishOnboardingReplay)
                        .modelContainer(replay.container)
                        .environmentObject(replay.settings)
                        .background(AppColors.surfaceBase)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Text(String(localized: "onboarding.preview"))
                        .font(AppStyle.Typography.metadata)
                        .foregroundStyle(AppColors.textTertiary)
                        .padding(.horizontal, AppStyle.Spacing.small)
                        .padding(.vertical, AppStyle.Spacing.xxSmall)
                        .background(AppColors.surfaceRaised.opacity(0.8), in: Capsule(style: .continuous))
                        .padding(.top, AppStyle.Spacing.medium)
                        .padding(.leading, AppStyle.Spacing.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    Button {
                        finishOnboardingReplay()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.montra(.secondary, size: .small, width: .square))
                    .keyboardShortcut(.cancelAction)
                    .padding(.top, AppStyle.Spacing.medium)
                    .padding(.trailing, AppStyle.Spacing.large)
                    .accessibilityLabel(String(localized: "common.close_onboarding"))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.surfaceBase)
                .opacity(isReplayExiting ? 0 : 1)
                .blur(radius: isReplayExiting ? 12 : 0)
                .zIndex(20)
                .transition(.opacity)
            )
        }
    }

    private func startOnboardingReplay() {
        guard onboardingReplay == nil, !showsOnboarding else { return }

        let container = ModelContainerFactory.make(inMemory: true)

        let defaults = UserDefaults(suiteName: "montra.onboarding.replay") ?? .standard
        defaults.removePersistentDomain(forName: "montra.onboarding.replay")
        let previewSettings = SettingsStore(defaults: defaults)
        // Keep the window's appearance as the person set it; the preview store
        // otherwise resets it to Auto.
        previewSettings.appearance = settings.appearance

        withAnimation(.easeInOut(duration: 0.35)) {
            onboardingReplay = OnboardingReplay(container: container, settings: previewSettings)
        }
    }

    private func finishOnboardingReplay() {
        guard onboardingReplay != nil, !isReplayExiting else { return }
        app.open(.overview)
        withAnimation(.easeInOut(duration: 0.45)) {
            isReplayExiting = true
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                onboardingReplay = nil
                isReplayExiting = false
            }
        }
    }

    private func openOperation(_ operation: Operation) {
        if operation.isTransfer, let transferID = operation.transferID {
            app.present(.transferDetails(transferID))
        } else {
            app.present(.editOperation(operation))
        }
    }

    /// Sends the new account from the onboarding card into its sidebar row.
    /// Falls back to the plain fade when either end of the flight was not
    /// measured (for example with Reduce Motion on).
    private func beginAccountHeroIfPossible() {
        guard !reduceMotion,
              let account = accounts.first,
              let source = onboardingHeroSource,
              source.accountID == account.id,
              let target = sidebarAccountFrames[account.id]
        else { return }

        heroAccount = account
        heroSize = target.size
        heroPosition = CGPoint(x: source.rect.midX, y: source.rect.midY)
        heroScale = 1.35
        heroShowsChrome = true
        hiddenSidebarAccountID = account.id

        Task { @MainActor in
            // Mount the chip on its source frame, then let the spring take it.
            try? await Task.sleep(nanoseconds: 20_000_000)
            withAnimation(.spring(response: 0.58, dampingFraction: 0.84)) {
                heroPosition = CGPoint(x: target.midX, y: target.midY)
                heroScale = 1
            }

            try? await Task.sleep(nanoseconds: 600_000_000)
            // Reveal the real row under the chip, then fade the chip's card.
            withAnimation(.easeOut(duration: 0.14)) {
                heroShowsChrome = false
                hiddenSidebarAccountID = nil
            }

            try? await Task.sleep(nanoseconds: 160_000_000)
            heroAccount = nil
            heroScale = 1.35
            heroShowsChrome = true
        }
    }

    private func showOnboardingAfterClear() {
        // Deleting everything is a fresh start, not a state the person should
        // have to restart the app to leave: show the real first-run flow now,
        // opening with the mascot scene as on a real first launch.
        app.open(.overview)
        isOnboardingExiting = false
        sessionAccountID = nil
        showsRemoteLedgerNote = false
        showsCloudGate = false
        withAnimation(.easeInOut(duration: 0.35)) {
            showsOnboardingIntro = !reduceMotion
            showsOnboarding = true
        }
    }

    /// A restored backup has just replaced the store under every screen, so the
    /// route goes back to the Overview: account pages may point at ids that no
    /// longer exist. An empty backup made before the welcome flow returns the
    /// app to that first run, mirroring the launch rules.
    private func showAfterRestore() {
        didBootstrap = true
        // Restoring writes the backup on top of a store CloudKit is mirroring, so
        // the same starter rows can exist twice until the next merge.
        sync.hasLedgerConflicts = LedgerReconcile.run(context: context).hasConflicts
        sync.requestSync(userInitiated: true)
        if settings.hasCompletedOnboarding {
            periodRevision += 1
            app.open(.overview)
        } else {
            showOnboardingAfterClear()
        }
    }

    private func completeOnboarding() {
        guard !isOnboardingExiting else { return }
        settings.hasCompletedOnboarding = true
        app.open(.overview)
        // Periods (and categories, if a preview skipped the step) are ensured
        // once the real data is in place. A first import that has not landed
        // yet keeps the starter rows unwritten.
        commitLedgerBootstrap(whileOnboarding: true)
        beginAccountHeroIfPossible()
        withAnimation(.easeInOut(duration: 0.45)) {
            isOnboardingExiting = true
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                showsOnboarding = false
                isOnboardingExiting = false
            }
        }
    }

    private var periodIDKey: String {
        periods.map(\.id.uuidString).joined(separator: ",")
    }

    private var routeKey: String {
        switch app.route {
        case .account(let id): "account-\(id)"
        default: "\(app.route)"
        }
    }

    #if os(macOS)
    private var detail: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                SharedDetailHeader(host: headerHost)

                ZStack {
                    Group {
                        screen(app.route)
                    }
                    .id(routeKey)
                    .transition(.opacity)
                    .environmentObject(headerHost)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(AppMotion.route, value: routeKey)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // A sibling, not a safe-area inset. The page above gives up this
            // height, so the last row cannot draw through the button, and the
            // sidebar — which is outside this column — keeps its own height.
            updateButton
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.surfaceBase.ignoresSafeArea(edges: .top))
        .animation(reduceMotion ? nil : AppMotion.insert, value: updateOffer)
    }
    #endif

    /// One page. The macOS shell shows the current route here; the iOS shell
    /// builds each tab's root and every pushed page from the same switch, so the
    /// two platforms can never drift apart.
    @ViewBuilder
    private func screen(_ route: Route) -> some View {
        switch route {
        case .overview:
            OverviewView(
                periodRevision: periodRevision,
                onNewOperation: { account in
                    app.present(.newOperation(OperationSource(account: account, kind: nil)))
                },
                onNewAccount: { app.present(.newAccount(isSavings: false)) },
                onOpenAccount: { account in app.open(.account(account.id)) },
                onOpenOperations: { app.open(.operations) },
                onEditOperation: openOperation
            )

        case .operations:
            OperationsView(
                onBack: { app.open(.overview) },
                onNewOperation: { kind in
                    app.present(.newOperation(OperationSource(account: nil, kind: kind)))
                },
                onEditOperation: openOperation,
                onOpenPlan: { plan in app.present(.planActions(plan.id)) }
            )

        case .categories:
            CategoriesView(
                onNewCategory: { kind in app.present(.newCategory(kind)) },
                onEditCategory: { category in app.present(.editCategory(category)) }
            )

        case .analytics:
            AnalyticsView(
                onNewOperation: {
                    app.present(.newOperation(OperationSource(account: nil, kind: nil)))
                }
            )

        case .settings:
            SettingsView(
                onOpenPeriods: { app.present(.periods) },
                onOpenICloud: { app.present(.iCloud) },
                onOpenAbout: { app.present(.about) },
                onDataCleared: showOnboardingAfterClear,
                onDataRestored: showAfterRestore
            )

        case .about:
            AboutView(onReplayOnboarding: startOnboardingReplay)

        case .account(let id):
            if let account = accounts.first(where: { $0.id == id }) {
                AccountDetailView(
                    account: account,
                    onBack: { app.open(.overview) },
                    onEdit: { app.present(.editAccount(account)) },
                    onNewOperation: { kind in
                        app.present(.newOperation(OperationSource(account: account, kind: kind)))
                    },
                    onEditOperation: openOperation,
                    onOpenPlan: { plan in app.present(.planActions(plan.id)) }
                )
                .id(account.id)
            } else {
                EmptyState(
                    symbol: "questionmark.circle",
                    title: String(localized: "app.account_not_found"),
                    message: String(localized: "app.it_may_have_been_deleted"),
                    actionTitle: String(localized: "app.back_to_overview"),
                    action: { app.open(.overview) }
                )
            }
        }
    }

    /// Every sheet's content. The iOS presentation chrome (detents, drag
    /// indicator, form sizing) is applied once, here, so no sheet repeats it.
    @ViewBuilder
    private func sheetContent(_ sheet: AppSheet) -> some View {
        #if os(iOS)
        BottomSheetHost(sheet: sheet) {
            sheetBody(sheet)
        }
        #else
        sheetBody(sheet)
        #endif
    }

    @ViewBuilder
    private func sheetBody(_ sheet: AppSheet) -> some View {
        switch sheet {
        case .newOperation(let source):
            OperationSheet(
                mode: .create(source),
                initialDate: source.planned == nil ? NewOperationDate.initial(operations: operations) : nil
            )
        case .editOperation(let operation):
            OperationSheet(mode: .edit(operation))
        case .transferDetails(let transferID):
            TransferDetailSheet(transferID: transferID)
        case .planActions(let planID):
            PlanActionSheet(planID: planID) { plan in
                app.sheet = .newOperation(OperationSource(
                    account: plan.account,
                    kind: plan.kind,
                    planned: plan
                ))
            }
        case .newAccount(let isSavings):
            AccountSheet(mode: .create, startsAsSavings: isSavings)
        case .editAccount(let account):
            AccountSheet(mode: .edit(account))
        case .newCategory(let kind):
            CategorySheet(mode: .create(kind))
        case .editCategory(let category):
            CategorySheet(mode: .edit(category))
        case .periods:
            PeriodsSheet()
        case .iCloud:
            ICloudSheet()
        case .about:
            AboutSheet(onReplayOnboarding: replayOnboardingFromSheet)
        }
    }

    /// A replay starts from a sheet that has to be gone first: the welcome flow
    /// is a full-window overlay behind the presentation.
    private func replayOnboardingFromSheet() {
        app.sheet = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 550_000_000)
            startOnboardingReplay()
        }
    }

    private func noteAccountCreated(_ id: UUID) {
        sessionAccountID = id
    }

    /// iCloud delivered a ledger while the new-account flow was open and this
    /// session had not saved one yet. Step aside so those rows are not joined
    /// by a second account.
    private func adoptImportedLedgerIfNeeded() {
        guard showsOnboarding, !showsCloudGate, onboardingReplay == nil else { return }
        guard !ledgerIsEmpty() else { return }
        if let sessionAccountID {
            let extraAccount = accounts.contains { $0.id != sessionAccountID }
            let extraOperation = operations.contains { $0.account?.id != sessionAccountID }
            if extraAccount || extraOperation { showsRemoteLedgerNote = true }
            return
        }
        settings.isAwaitingCloudImport = true
        settings.hasStartedOnboarding = false
        showsRemoteLedgerNote = false
        showsOnboardingIntro = false
        showsCloudGate = true
    }

    /// The import settled on an empty store, or the person said this is a new
    /// ledger. The current welcome flow, including its intro, takes over.
    private func beginFreshOnboarding() {
        settings.beginFreshOnboarding()
        guard showsCloudGate else { return }
        sessionAccountID = nil
        showsRemoteLedgerNote = false
        showsCloudGate = false
        showsOnboarding = true
        showsOnboardingIntro = !reduceMotion
    }

    private func completeCloudWelcome() {
        guard !isOnboardingExiting else { return }
        if let adopted = CloudLedgerSummary.displayCurrency(for: accounts) {
            settings.primaryCurrency = adopted
        }
        settings.hasCompletedOnboarding = true
        app.open(.overview)
        commitLedgerBootstrap(whileOnboarding: true)
        settings.isAwaitingCloudImport = false
        withAnimation(.easeInOut(duration: 0.45)) {
            isOnboardingExiting = true
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                showsOnboarding = false
                showsCloudGate = false
                isOnboardingExiting = false
            }
        }
    }

    private func ledgerIsEmpty() -> Bool {
        let accountCount = (try? context.fetchCount(FetchDescriptor<Account>())) ?? accounts.count
        let operationCount = (try? context.fetchCount(FetchDescriptor<Operation>())) ?? operations.count
        return accountCount == 0 && operationCount == 0
    }

    private func commitLedgerBootstrap(whileOnboarding: Bool = false) {
        guard !didBootstrap else { return }
        if !whileOnboarding, showsOnboarding { return }
        var deferred = seedDeferred
        CloudLedgerSummary.seedIfSettled(
            context: context,
            settings: settings,
            launchWasEmpty: launchWasEmpty,
            awaitingCloudImport: settings.isAwaitingCloudImport,
            importMayBePending: sync.importMayBePending,
            seedDeferred: &deferred
        )
        seedDeferred = deferred
        if !deferred { didBootstrap = true }
    }
}

/// A throwaway store and settings for replaying the welcome flow from About,
/// so a replay never creates a duplicate account in the real data.
private struct OnboardingReplay: Identifiable {
    let id = UUID()
    let container: ModelContainer
    let settings: SettingsStore
}
