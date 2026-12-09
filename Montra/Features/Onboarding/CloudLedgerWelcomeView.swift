import SwiftData
import SwiftUI

/// Shown instead of the first-account flow when this Mac is still finding out
/// whether iCloud already has a ledger, and when it does. It never creates an
/// account, a category, or an operation.
struct CloudLedgerWelcomeView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var rates: RateStore
    @EnvironmentObject private var sync: SyncService
    @Query(sort: [SortDescriptor(\Account.sortIndex, order: .forward)]) private var accounts: [Account]
    @Query private var operations: [Operation]

    var isPreview: Bool = false
    let onBeginFresh: () -> Void
    let onOpen: () -> Void

    @State private var footerHeight: CGFloat = 120
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var found: Bool { !accounts.isEmpty || !operations.isEmpty }

    private var currency: Currency {
        CloudLedgerSummary.displayCurrency(for: accounts) ?? settings.primaryCurrency
    }

    private var savings: Decimal? {
        CloudLedgerSummary.savingsTotal(accounts: accounts, currency: currency, rates: rates.rates)
    }

    private var spent: Decimal {
        CloudLedgerSummary.lifetimeSpend(operations: operations, currency: currency, rates: rates.rates)
    }

    var body: some View {
        ZStack {
            AppColors.surfaceBase.ignoresSafeArea()
            #if os(iOS)
            iosLayout
            #else
            macLayout
            #endif
        }
        .onAppear(perform: adoptCurrency)
        .onChange(of: accounts.count) { _, _ in adoptCurrency() }
        #if os(macOS)
        .frame(minWidth: AppWindowLayout.width, minHeight: AppWindowLayout.minHeight)
        #endif
    }

    /// The Mac keeps the welcome column: the copy is centred and the button
    /// sits under it, inside the window.
    private var macLayout: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: OnboardingLayout.contentMaxWidth, maxHeight: .infinity)
                .padding(.horizontal, OnboardingLayout.horizontalPadding)
                .padding(.top, OnboardingLayout.verticalPadding)

            footer
                .padding(.horizontal, OnboardingLayout.horizontalPadding)
                .padding(.top, AppStyle.Spacing.medium)
                .padding(.bottom, OnboardingLayout.verticalPadding)
        }
    }

    #if os(iOS)
    private var iosLayout: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                ScrollView {
                    content
                        .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                        .frame(
                            minHeight: max(0, proxy.size.height - footerHeight),
                            alignment: .center
                        )
                        .padding(.horizontal, horizontalPadding)
                        .padding(.top, verticalPadding)
                        .padding(.bottom, AppStyle.Spacing.medium)
                }
                .scrollBounceBehavior(.basedOnSize)

                footer
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, AppStyle.Spacing.medium)
                    .padding(.bottom, verticalPadding)
                    .background {
                        GeometryReader { footerProxy in
                            Color.clear
                                .onAppear { footerHeight = footerProxy.size.height }
                                .onChange(of: footerProxy.size.height) { _, height in
                                    footerHeight = height
                                }
                        }
                    }
            }
        }
    }

    private var horizontalPadding: CGFloat { sizeClass == .compact ? 24 : 48 }
    private var verticalPadding: CGFloat { sizeClass == .compact ? 28 : 40 }
    #endif

    @ViewBuilder
    private var content: some View {
        if found {
            foundContent
        } else {
            checkingContent
        }
    }

    private var checkingContent: some View {
        VStack(spacing: AppStyle.Spacing.xLarge) {
            MontraArtwork(size: artworkSize)
                .shadow(color: .black.opacity(0.10), radius: 12, x: 0, y: 6)
                .onboardingBlurIn(index: 0)

            VStack(spacing: AppStyle.Spacing.small) {
                Text(String(localized: "onboarding.cloud_checking_title"))
                    .font(AppStyle.Typography.title)
                    .foregroundStyle(AppColors.textPrimary)
                    .multilineTextAlignment(.center)
                Text(String(localized: "onboarding.cloud_checking_detail"))
                    .font(AppStyle.Typography.body)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400)
            }
            .onboardingBlurIn(index: 1)

            ProgressView()
                .controlSize(.small)
                .onboardingBlurIn(index: 2)
        }
    }

    private var foundContent: some View {
        VStack(spacing: AppStyle.Spacing.xLarge) {
            MontraArtwork(size: artworkSize)
                .shadow(color: .black.opacity(0.10), radius: 12, x: 0, y: 6)
                .onboardingBlurIn(index: 0)

            VStack(spacing: AppStyle.Spacing.small) {
                Text(String(localized: "onboarding.cloud_found_title"))
                    .font(AppStyle.Typography.title)
                    .foregroundStyle(AppColors.textPrimary)
                    .multilineTextAlignment(.center)
                Text(String(localized: "onboarding.cloud_found_detail"))
                    .font(AppStyle.Typography.body)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
            }
            .onboardingBlurIn(index: 1)

            VStack(spacing: AppStyle.Spacing.large) {
                if let savings {
                    CloudLedgerFigure(
                        title: String(localized: "onboarding.cloud_savings"),
                        value: savings,
                        currency: currency,
                        masked: settings.hideBalances,
                        isPreview: isPreview
                    )
                }
                CloudLedgerFigure(
                    title: String(localized: "onboarding.cloud_spent"),
                    value: spent,
                    currency: currency,
                    masked: settings.hideBalances,
                    isPreview: isPreview
                )
            }
            .onboardingBlurIn(index: 2)

            if sync.importMayBePending {
                Text(String(localized: "onboarding.cloud_still_downloading"))
                    .font(AppStyle.Typography.callout)
                    .foregroundStyle(AppColors.textTertiary)
                    .multilineTextAlignment(.center)
                    .onboardingBlurIn(index: 3)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        VStack(spacing: AppStyle.Spacing.small) {
            if found {
                OnboardingPrimaryButton(
                    title: String(localized: "common.open_montra"),
                    systemImage: "arrow.forward",
                    action: onOpen
                )
            } else {
                OnboardingPrimaryButton(
                    title: String(localized: "onboarding.cloud_first_book"),
                    systemImage: "arrow.forward",
                    action: onBeginFresh
                )
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var artworkSize: CGFloat {
        #if os(iOS)
        AppPlatform.isPad ? 184 : 148
        #else
        148
        #endif
    }

    /// The screen's currency follows the book. On a new Mac `primaryCurrency`
    /// is still the local default, and it does not come down from iCloud.
    private func adoptCurrency() {
        guard found, let adopted = CloudLedgerSummary.displayCurrency(for: accounts) else { return }
        if settings.primaryCurrency != adopted {
            settings.primaryCurrency = adopted
        }
    }
}

/// One total. The digits roll up from zero like a counter, using the same
/// numeric text transition as the last onboarding step. Interpolating the
/// number would only slide the value; the wheels need one change from the
/// zero text to the final text. The column fades in first, so the roll waits
/// until the digits are visible. A later change rolls on from the text
/// already on screen.
private struct CloudLedgerFigure: View {
    let title: String
    let value: Decimal
    let currency: Currency
    let masked: Bool
    let isPreview: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: String
    @State private var didReveal = false

    /// Blur index 2: delay `2 * 0.08`, then a 0.45s fade. Rolling during that
    /// fade finishes before the digits can be seen.
    private static let countDelay: Duration = .milliseconds(620)
    private static let roll = Animation.easeOut(duration: 0.85)

    init(title: String, value: Decimal, currency: Currency, masked: Bool, isPreview: Bool) {
        self.title = title
        self.value = value
        self.currency = currency
        self.masked = masked
        self.isPreview = isPreview
        let settled = isPreview || masked
        _shown = State(initialValue: Self.text(settled ? value : 0, currency: currency, masked: masked))
        _didReveal = State(initialValue: settled)
    }

    var body: some View {
        VStack(spacing: AppStyle.Spacing.xxxSmall) {
            Text(shown)
                .font(AppStyle.Typography.displayLarge.numbers)
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: false))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text(title)
                .font(AppStyle.Typography.body)
                .foregroundStyle(AppColors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
        .task { await countFromZero() }
        .onChange(of: value) { _, newValue in
            guard didReveal else { return }
            roll(to: newValue)
        }
        .onChange(of: currency) { _, _ in
            if didReveal {
                roll(to: value)
            } else {
                shown = Self.text(0, currency: currency, masked: masked)
            }
        }
    }

    private func countFromZero() async {
        if isPreview || reduceMotion || masked {
            shown = Self.text(value, currency: currency, masked: masked)
            didReveal = true
            return
        }
        guard !didReveal else { return }
        shown = Self.text(0, currency: currency, masked: masked)
        try? await Task.sleep(for: Self.countDelay)
        guard !Task.isCancelled else { return }
        didReveal = true
        roll(to: value)
    }

    /// One text change. The numeric transition turns that into the wheel roll.
    /// A `Double` would be interpolated and the wheels would never leave zero
    /// as a single spin.
    private func roll(to target: Decimal) {
        let next = Self.text(target, currency: currency, masked: masked)
        if isPreview || reduceMotion || masked {
            shown = next
            return
        }
        withAnimation(Self.roll) { shown = next }
    }

    private static func text(_ value: Decimal, currency: Currency, masked: Bool) -> String {
        MoneyFormat.string(value, currency: currency, masked: masked)
    }
}
