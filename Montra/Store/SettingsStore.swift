import Combine
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Everything the app remembers between launches. Kept in UserDefaults (through
/// one type, so a future iCloud key-value sync plugs in here) and published for
/// the views that read it.
@MainActor
final class SettingsStore: ObservableObject {
    enum Appearance: String, CaseIterable, Identifiable {
        case auto
        case light
        case dark

        var id: String { rawValue }

        var title: String {
            switch self {
            case .auto: String(localized: "common.automatic")
            case .light: String(localized: "common.light")
            case .dark: String(localized: "common.dark")
            }
        }

    }

    /// Interface language. `system` follows macOS or iOS. Any other value is a
    /// catalog this build ships. Like appearance, this is a per-device display
    /// preference: it is part of the backup, and it is not a Local API field.
    struct InterfaceLanguage: Hashable, Identifiable {
        let rawValue: String

        var id: String { rawValue }

        static let system = InterfaceLanguage(rawValue: "system")

        /// System, then every language catalog the app actually ships.
        static var options: [InterfaceLanguage] {
            [.system] + AppLocalization.shippedLanguageCodes.map(InterfaceLanguage.init(rawValue:))
        }

        var title: String {
            switch rawValue {
            case Self.system.rawValue:
                return String(localized: "settings.language.system")
            case "ru":
                return String(localized: "settings.language.russian")
            case "en":
                return String(localized: "settings.language.english")
            default:
                let code = AppLocalization.baseLanguageCode(rawValue)
                let name = AppLocalization.locale.localizedString(forLanguageCode: code) ?? code
                return name.capitalized(with: AppLocalization.locale)
            }
        }

        /// A stored code this build can show. Anything else becomes system.
        static func resolved(_ raw: String?) -> InterfaceLanguage {
            guard let raw, !raw.isEmpty, raw != system.rawValue else { return .system }
            let base = AppLocalization.baseLanguageCode(raw)
            guard AppLocalization.shippedLanguageCodes.contains(base) else { return .system }
            return InterfaceLanguage(rawValue: base)
        }
    }

    enum PeriodMode: String, CaseIterable, Identifiable {
        /// Salary to salary, anchored on a day of the month.
        case payday
        /// Fixed number of days from an anchor date.
        case fixedDays

        var id: String { rawValue }

        var title: String {
            switch self {
            case .payday: String(localized: "common.payday")
            case .fixedDays: String(localized: "common.fixed_length")
            }
        }
    }

    /// How the Analytics pace card summarises a typical day.
    enum SpendMetric: String, CaseIterable, Identifiable {
        /// The period total spread over every elapsed day.
        case average
        /// The median of the elapsed days that had spending.
        case median

        var id: String { rawValue }

        var title: String {
            switch self {
            case .average: String(localized: "analytics.average")
            case .median: String(localized: "analytics.metric_median")
            }
        }

        /// What the figure is measured over, printed after the amount.
        var unitTitle: String {
            switch self {
            case .average: String(localized: "analytics.per_day")
            case .median: String(localized: "analytics.per_spending_day")
            }
        }
    }

    private enum Key {
        static let reminderSettings = "montra.reminders"
        static let appearance = "montra.appearance"
        static let language = "montra.language"
        static let hideBalances = "montra.hideBalances"
        static let primaryCurrency = "montra.primaryCurrency"
        static let periodMode = "montra.periodMode"
        static let paydayDay = "montra.paydayDay"
        static let fixedLengthDays = "montra.fixedLengthDays"
        static let periodAnchor = "montra.periodAnchor"
        static let didSeed = "montra.didSeedDemo"
        static let onboardingCompleted = "montra.onboarding.completed"
        static let onboardingStarted = "montra.onboarding.started"
        static let awaitingCloudImport = "montra.onboarding.awaitingCloudImport"
        static let lastBackup = "montra.backup.lastSavedAt"
        static let spendMetric = "montra.analytics.spendMetric"
    }

    struct ReminderSettings: Codable, Equatable {
        var overdueEnabled = false
        var overdueTime = "09:00"
        var inactivityEnabled = false
        var inactivityTime = "20:00"

        static func timeComponents(_ value: String) -> (hour: Int, minute: Int)? {
            let bytes = Array(value.utf8)
            guard bytes.count == 5, bytes[2] == 58,
                  [bytes[0], bytes[1], bytes[3], bytes[4]].allSatisfy({ (48...57).contains($0) }) else { return nil }
            let hour = Int(bytes[0] - 48) * 10 + Int(bytes[1] - 48)
            let minute = Int(bytes[3] - 48) * 10 + Int(bytes[4] - 48)
            guard hour < 24, minute < 60 else { return nil }
            return (hour, minute)
        }

        var validated: Self {
            var result = self
            if Self.timeComponents(overdueTime) == nil { result.overdueTime = Self().overdueTime }
            if Self.timeComponents(inactivityTime) == nil { result.inactivityTime = Self().inactivityTime }
            return result
        }
    }

    @Published var reminderSettings: ReminderSettings {
        didSet {
            defaults.set(try? JSONEncoder().encode(reminderSettings), forKey: Key.reminderSettings)
        }
    }

    private let defaults: UserDefaults

    @Published var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Key.appearance)
            applyAppearance()
        }
    }

    /// Chosen interface language. The strings on screen stay on the catalog
    /// this process started with; the override is read on the next launch.
    @Published var language: InterfaceLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Key.language)
            guard defaults === UserDefaults.standard else { return }
            AppLocalization.writeOverride(for: language.rawValue, defaults: defaults)
        }
    }

    @Published var hideBalances: Bool {
        didSet { defaults.set(hideBalances, forKey: Key.hideBalances) }
    }

    @Published var primaryCurrency: Currency {
        didSet { defaults.set(primaryCurrency.rawValue, forKey: Key.primaryCurrency) }
    }

    @Published var periodMode: PeriodMode {
        didSet { defaults.set(periodMode.rawValue, forKey: Key.periodMode) }
    }

    @Published var paydayDay: Int {
        didSet { defaults.set(paydayDay, forKey: Key.paydayDay) }
    }

    @Published var fixedLengthDays: Int {
        didSet { defaults.set(fixedLengthDays, forKey: Key.fixedLengthDays) }
    }

    @Published var periodAnchor: Date {
        didSet { defaults.set(periodAnchor, forKey: Key.periodAnchor) }
    }

    @Published var didSeedDemo: Bool {
        didSet { defaults.set(didSeedDemo, forKey: Key.didSeed) }
    }

    /// False until the welcome flow is finished. Legacy installs that already
    /// have accounts are marked complete at launch, so nobody is shown a first
    /// run on top of their own data.
    @Published var hasCompletedOnboarding: Bool {
        didSet {
            defaults.set(hasCompletedOnboarding, forKey: Key.onboardingCompleted)
            // Unfinished means started: this keeps a reset (delete all data, an
            // empty restore) from looking like a legacy install on the next launch.
            if !hasCompletedOnboarding, !hasStartedOnboarding { hasStartedOnboarding = true }
        }
    }

    /// True from the first launch that opens the welcome flow, including one
    /// interrupted after the first account. It separates "the person quit in the
    /// middle of onboarding" from "this store predates onboarding", which both
    /// end up as `hasCompletedOnboarding == false` with accounts on disk.
    /// Waiting for an iCloud import does not set this: that wait is not a
    /// half-finished new ledger.
    @Published var hasStartedOnboarding: Bool {
        didSet { defaults.set(hasStartedOnboarding, forKey: Key.onboardingStarted) }
    }

    /// This Mac opened on an empty store and is still deciding whether iCloud
    /// already has a ledger. It is not part of the backup: another Mac has its
    /// own first launch.
    @Published var isAwaitingCloudImport: Bool {
        didSet { defaults.set(isAwaitingCloudImport, forKey: Key.awaitingCloudImport) }
    }

    /// Mean or median on the Analytics pace card. Remembered because it is a way
    /// of reading the same numbers, not a per-visit choice.
    @Published var spendMetric: SpendMetric {
        didSet { defaults.set(spendMetric.rawValue, forKey: Key.spendMetric) }
    }

    /// When a backup was last written from this Mac. It describes the machine,
    /// not the money, so a restore leaves it alone.
    @Published var lastBackupAt: Date? {
        didSet { defaults.set(lastBackupAt, forKey: Key.lastBackup) }
    }

    static func primaryCurrency(in defaults: UserDefaults) -> Currency {
        Currency(rawValue: defaults.string(forKey: Key.primaryCurrency) ?? "") ?? .byn
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        reminderSettings = defaults.data(forKey: Key.reminderSettings)
            .flatMap { try? JSONDecoder().decode(ReminderSettings.self, from: $0) }?.validated ?? ReminderSettings()
        appearance = Appearance(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .auto
        language = Self.storedLanguage(in: defaults)
        hideBalances = defaults.bool(forKey: Key.hideBalances)
        primaryCurrency = Self.primaryCurrency(in: defaults)
        periodMode = PeriodMode(rawValue: defaults.string(forKey: Key.periodMode) ?? "") ?? .payday
        let payday = defaults.integer(forKey: Key.paydayDay)
        paydayDay = payday == 0 ? 15 : min(max(payday, 1), 31)
        let length = defaults.integer(forKey: Key.fixedLengthDays)
        fixedLengthDays = length == 0 ? 30 : min(max(length, 1), 90)
        if let stored = defaults.object(forKey: Key.periodAnchor) as? Date {
            periodAnchor = stored
        } else {
            periodAnchor = Calendar.current.startOfDay(for: .now)
        }
        didSeedDemo = defaults.bool(forKey: Key.didSeed)
        hasCompletedOnboarding = defaults.bool(forKey: Key.onboardingCompleted)
        hasStartedOnboarding = defaults.bool(forKey: Key.onboardingStarted)
        isAwaitingCloudImport = defaults.bool(forKey: Key.awaitingCloudImport)
        lastBackupAt = defaults.object(forKey: Key.lastBackup) as? Date
        spendMetric = SpendMetric(rawValue: defaults.string(forKey: Key.spendMetric) ?? "") ?? .average
        applyAppearance()
        if defaults.string(forKey: Key.language) != language.rawValue {
            defaults.set(language.rawValue, forKey: Key.language)
        }
        // Only the real app domain. A self-test suite must not change the
        // language this Mac will use the next time Montra opens.
        if defaults === UserDefaults.standard {
            AppLocalization.writeOverride(for: language.rawValue, defaults: defaults)
        }
    }

    /// The running catalog and the saved choice disagree, so the new language
    /// is waiting for the next launch.
    var needsLanguageRelaunch: Bool {
        AppLocalization.catalogCode(for: language.rawValue) != AppLocalization.activeCatalogCode
    }

    private static func storedLanguage(in defaults: UserDefaults) -> InterfaceLanguage {
        if defaults.object(forKey: Key.language) != nil {
            return InterfaceLanguage.resolved(defaults.string(forKey: Key.language))
        }
        // First launch of this setting: keep a language already pinned for
        // Montra in System Settings. The global domain holds the Mac's own
        // language list and is visible through every suite, so it is not a pin.
        guard defaults === UserDefaults.standard,
              let bundleID = Bundle.main.bundleIdentifier,
              let domain = defaults.persistentDomain(forName: bundleID),
              let codes = domain[AppLocalization.appleLanguagesKey] as? [String]
        else { return .system }
        for code in codes {
            let pinned = InterfaceLanguage.resolved(code)
            if pinned != .system { return pinned }
        }
        return .system
    }

    var rule: PeriodRule {
        PeriodRule(
            mode: periodMode,
            paydayDay: paydayDay,
            fixedLengthDays: fixedLengthDays,
            anchor: periodAnchor
        )
    }

    /// The person chose a new ledger. The iCloud wait ends, and the current
    /// welcome flow is the one that may create an account.
    func beginFreshOnboarding() {
        if !hasStartedOnboarding { hasStartedOnboarding = true }
        if isAwaitingCloudImport { isAwaitingCloudImport = false }
    }

    /// Today's money, hidden on screen while someone is looking over a shoulder.
    func money(_ value: Decimal, currency: Currency, sign: MoneyFormat.Sign = .none) -> String {
        MoneyFormat.string(value, currency: currency, sign: sign, masked: hideBalances)
    }

    private func applyAppearance() {
        #if os(macOS)
        NSApplication.shared.appearance = appearance.nsAppearance
        #endif
        // iOS applies `appearance.colorScheme` at the root of the scene.
    }
}

/// The one place that decides whether a launch opens the welcome flow.
///
/// Accounts on disk mean three different things. A store from a Montra that
/// predates onboarding, or any store that already had rows before this Mac
/// started waiting for iCloud, belongs to someone who has used the app: it is
/// marked complete once, so a first run is never put on top of real data. A
/// store from a flow that was closed after the first account does not: the
/// account is a step inside onboarding, so the flow comes back until the person
/// actually finishes it. An empty store on a new Mac is neither: it waits to
/// see whether iCloud already has a ledger, and that wait does not count as
/// starting a new one.
@MainActor
enum OnboardingLaunch {
    enum Route: Equatable {
        /// Open the app. Onboarding is done, or this store already had a ledger
        /// before anyone started the welcome flow here.
        case app
        /// The current welcome flow: account, categories, first expense.
        case fresh
        /// Look for an existing iCloud ledger before creating anything.
        case cloud
    }

    static func route(
        accountCount: Int,
        operationCount: Int = 0,
        settings: SettingsStore,
        preferFresh: Bool = false
    ) -> Route {
        if preferFresh {
            if settings.hasCompletedOnboarding { return .app }
            settings.beginFreshOnboarding()
            return .fresh
        }

        if settings.hasCompletedOnboarding { return .app }

        let hasLedger = accountCount > 0 || operationCount > 0
        if hasLedger {
            if settings.isAwaitingCloudImport, !settings.hasStartedOnboarding {
                return .cloud
            }
            if !settings.hasStartedOnboarding {
                settings.hasCompletedOnboarding = true
                return .app
            }
            return .fresh
        }

        if settings.hasStartedOnboarding { return .fresh }

        settings.isAwaitingCloudImport = true
        return .cloud
    }

    static func needsOnboarding(
        accountCount: Int,
        operationCount: Int = 0,
        settings: SettingsStore,
        preferFresh: Bool = false
    ) -> Bool {
        route(
            accountCount: accountCount,
            operationCount: operationCount,
            settings: settings,
            preferFresh: preferFresh
        ) != .app
    }
}
