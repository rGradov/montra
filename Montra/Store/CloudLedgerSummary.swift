import Foundation
import SwiftData

/// Figures for the welcome screen that opens when iCloud already has a ledger.
/// Nothing here inserts a row.
@MainActor
enum CloudLedgerSummary {
    /// One currency for the whole screen. A single currency across the accounts
    /// is that currency. Mixed accounts use the currency of the largest balance,
    /// in that account's own units, and every total is then converted into it.
    static func displayCurrency(for accounts: [Account]) -> Currency? {
        let currencies = Set(accounts.map(\.currency))
        if currencies.count == 1 { return currencies.first }
        return accounts.max { magnitude($0.balance) < magnitude($1.balance) }?.currency
    }

    /// Sum of every savings account, converted into `currency`. `nil` when there
    /// is no savings account. A savings account whose balance is zero still
    /// returns zero, so the screen can show it.
    static func savingsTotal(
        accounts: [Account],
        currency: Currency,
        rates: ExchangeRates
    ) -> Decimal? {
        let savings = accounts.filter(\.isSavings)
        guard !savings.isEmpty else { return nil }
        return Finance.totalConverted(savings, to: currency, rates: rates)
    }

    /// Every expense recorded in the app, excluding transfers, in `currency`.
    static func lifetimeSpend(
        operations: [Operation],
        currency: Currency,
        rates: ExchangeRates
    ) -> Decimal {
        Finance.sumConverted(operations, kind: .expense, to: currency, rates: rates)
    }

    /// Starter categories and periods wait while a first import can still
    /// deliver the real rows. `seedDeferred` keeps the wait alive after the
    /// onboarding flag that started it has been cleared.
    static func shouldDeferSeed(
        launchWasEmpty: Bool,
        awaitingCloudImport: Bool,
        importMayBePending: Bool,
        seedDeferred: Bool
    ) -> Bool {
        importMayBePending && (launchWasEmpty || awaitingCloudImport || seedDeferred)
    }

    /// Seeds only once the import can no longer race it. A deferred call still
    /// reconciles, so rows that already arrived can collapse, and it does not
    /// insert the starter set.
    static func seedIfSettled(
        context: ModelContext,
        settings: SettingsStore,
        launchWasEmpty: Bool,
        awaitingCloudImport: Bool,
        importMayBePending: Bool,
        seedDeferred: inout Bool
    ) {
        if shouldDeferSeed(
            launchWasEmpty: launchWasEmpty,
            awaitingCloudImport: awaitingCloudImport,
            importMayBePending: importMayBePending,
            seedDeferred: seedDeferred
        ) {
            seedDeferred = true
            LedgerReconcile.run(context: context)
            return
        }
        seedDeferred = false
        SeedData.bootstrap(context: context, settings: settings)
        LedgerReconcile.run(context: context)
    }

    private static func magnitude(_ value: Decimal) -> Decimal {
        value < 0 ? -value : value
    }
}

/// A throwaway ledger for `-preview-cloud-onboarding` and the snapshot of the
/// existing-book screen. Two savings accounts and one expense, all in BYN, so
/// the counters are readable before rates arrive.
@MainActor
enum CloudLedgerPreview {
    static func seed(context: ModelContext) {
        let cushion = Account(
            name: String(localized: "demo.savings"),
            currency: .byn,
            initialAmount: 4200,
            iconName: "banknote.fill",
            color: .green,
            isSavings: true
        )
        let trip = Account(
            name: String(localized: "demo.crypto"),
            currency: .byn,
            initialAmount: 1800,
            iconName: "airplane",
            color: .blue,
            isSavings: true,
            sortIndex: 1
        )
        let card = Account(
            name: String(localized: "demo.card"),
            currency: .byn,
            initialAmount: 500,
            iconName: "creditcard.fill",
            color: .graphite,
            sortIndex: 2
        )
        context.insert(cushion)
        context.insert(trip)
        context.insert(card)
        let expense = Operation(
            kind: .expense,
            amount: 960,
            currency: .byn,
            date: .now,
            account: card,
            category: nil
        )
        context.insert(expense)
        try? context.save()
    }
}
