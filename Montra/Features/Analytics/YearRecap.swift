import Foundation
import SwiftUI

/// One spending category on the year story. Transfers and investment set-asides
/// never arrive here: both stay out of spending.
struct YearCategoryFact {
    let name: String
    let symbol: String
    let color: Color
    let amount: Decimal
}

/// The single most expensive purchase in the year.
struct YearPurchaseFact {
    let name: String
    let symbol: String
    let color: Color
    let amount: Decimal
    let date: Date
}

/// A calendar day and one total: spending for the heaviest day, income for the richest.
struct YearDayFact {
    let date: Date
    let amount: Decimal
    /// Symbol of the largest real expense that day. Empty for an income day.
    var symbol: String = ""
    var color: Color = AppColors.Chart.vermillion
}

/// Facts for the December year story. The window is `AnalyticsEngine.yearRange`,
/// the same one the year page already shows. Nothing here is stored.
/// Spending figures omit investment set-asides; `AnalyticsEngine` itself is unchanged.
struct YearRecap {
    let rangeStart: Date
    let rangeEnd: Date
    let year: Int
    let currency: Currency
    let categories: [YearCategoryFact]
    let heaviest: YearDayFact?
    let largest: YearPurchaseFact?
    let richest: YearDayFact?
    /// Median of the days that had spending. Zero when the year has no such day.
    let typical: Decimal
    /// Net savings (`savingsIn - savingsOut`) plus net investment set-asides.
    /// An expense in that category increases the total; income decreases it.
    /// A transfer already counted as savings is not added again.
    let saved: Decimal
    /// The investments chart belongs on the saved frame when this is true.
    let includesInvestments: Bool
    let savedByCurrency: [Currency: Decimal]

    /// The plaque is on the year page, for the year that is still open, and only in December.
    /// `now` is an argument so a test does not depend on the month of the machine.
    static func showsPlaque(
        scope: AnalyticsScope,
        selectedYear: Date,
        now: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard scope == .year else { return false }
        guard calendar.component(.month, from: now) == 12 else { return false }
        return calendar.component(.year, from: selectedYear) == calendar.component(.year, from: now)
    }

    init(
        year: Date,
        operations: [Operation],
        currency: Currency,
        rates: ExchangeRates,
        hiddenCategories: Set<UUID>,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let range = AnalyticsEngine.yearRange(containing: year, now: now, calendar: calendar)
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))?
            .addingTimeInterval(-1) ?? range.end
        let effectiveEnd = range.isCurrent ? min(range.end, endOfToday) : range.end
        // Drop set-asides before the snapshot so categories, days, and the median
        // are rebuilt from real expenses. Transfers stay: savings math still needs them.
        let spending = operations.filter { operation in
            operation.transferID != nil || !Self.isSetAsideInvestment(operation.category)
        }
        let snapshot = AnalyticsEngine.snapshot(
            range: range,
            operations: spending,
            displayCurrency: currency,
            rates: rates,
            hiddenCategoryIDs: hiddenCategories,
            now: now,
            calendar: calendar
        )
        let investmentNet = Self.investmentSetAside(
            operations: operations,
            rangeStart: range.start,
            rangeEnd: effectiveEnd
        )

        rangeStart = range.start
        rangeEnd = effectiveEnd
        self.year = calendar.component(.year, from: range.start)
        self.currency = currency
        categories = snapshot.categories.filter { $0.amount > 0 }.prefix(3).map { slice in
            YearCategoryFact(name: slice.name, symbol: slice.symbol, color: slice.color, amount: slice.amount)
        }
        heaviest = snapshot.days.filter { !$0.isFuture && $0.amount > 0 }.max { lhs, rhs in
            if lhs.amount != rhs.amount { return lhs.amount < rhs.amount }
            return lhs.date > rhs.date
        }.map { day in
            let lead = Self.leadExpense(on: day, currency: currency, rates: rates)
            return YearDayFact(date: day.date, amount: day.amount, symbol: lead.symbol, color: lead.color)
        }
        largest = Self.largestPurchase(in: snapshot, currency: currency, rates: rates)
        richest = Self.richestDay(
            operations: spending,
            rangeStart: range.start,
            rangeEnd: effectiveEnd,
            currency: currency,
            rates: rates,
            hiddenCategories: hiddenCategories,
            calendar: calendar
        )
        typical = snapshot.medianSpendingDay
        let net = snapshot.savingsByCurrency.mapValues(\.net).merging(investmentNet, uniquingKeysWith: +)
        saved = net[currency, default: 0]
        savedByCurrency = net.filter { $0.value != 0 }
        includesInvestments = investmentNet.values.contains { $0 != 0 }
    }

    /// The investments starter, or any category whose name is that starter's name.
    /// A child filed under such a category counts too. Matching ignores case, so a
    /// ledger category stored as «инвестиции» is the same set-aside as «Инвестиции».
    private static func isSetAsideInvestment(_ category: Category?) -> Bool {
        guard let category else { return false }
        if category.starterCategory == .investments || category.parent?.starterCategory == .investments {
            return true
        }
        let targets = [StarterCategory.investments.storedName, StarterCategory.investments.displayName]
        let names = [category.displayName, category.parent?.displayName].compactMap { $0 }
        return names.contains { name in
            targets.contains { namesMatch(name, $0) }
        }
    }

    private static func namesMatch(_ lhs: String, _ rhs: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let russian = Locale(identifier: "ru")
        let english = Locale(identifier: "en")
        return lhs.compare(rhs, options: options, locale: russian) == .orderedSame
            || lhs.compare(rhs, options: options, locale: english) == .orderedSame
    }

    /// Expense amounts increase what was set aside; income in the same category reduces it.
    /// Transfers are skipped so a savings leg is not counted twice.
    private static func investmentSetAside(
        operations: [Operation],
        rangeStart: Date,
        rangeEnd: Date
    ) -> [Currency: Decimal] {
        var net: [Currency: Decimal] = [:]
        for operation in operations {
            guard operation.transferID == nil, isSetAsideInvestment(operation.category) else { continue }
            guard operation.date >= rangeStart, operation.date <= rangeEnd else { continue }
            net[operation.currency, default: 0] -= operation.signedAmount
        }
        return net
    }

    /// The biggest single expense. An earlier purchase wins a tie, then the smaller id.
    private static func largestPurchase(
        in snapshot: AnalyticsSnapshot,
        currency: Currency,
        rates: ExchangeRates
    ) -> YearPurchaseFact? {
        snapshot.categories.flatMap(\.operations).compactMap { operation -> (Operation, Decimal)? in
            guard operation.kind != .adjustment,
                  let amount = rates.convert(operation.amount, from: operation.currency, to: currency) else { return nil }
            return (operation, amount)
        }.min { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            if lhs.0.date != rhs.0.date { return lhs.0.date < rhs.0.date }
            return lhs.0.id.uuidString < rhs.0.id.uuidString
        }.map { operation, amount in
            let category = operation.category
            let top = category?.parent ?? category
            return YearPurchaseFact(
                name: top?.displayName ?? String(localized: "analytics.uncategorized"),
                symbol: top?.iconName ?? "tag.fill",
                color: (top?.color ?? .graphite).color,
                amount: amount,
                date: operation.date
            )
        }
    }

    /// Icon of the largest real expense on a spending day. Same tie-break as the largest purchase.
    private static func leadExpense(
        on day: AnalyticsDay,
        currency: Currency,
        rates: ExchangeRates
    ) -> (symbol: String, color: Color) {
        let ranked = day.operations.compactMap { operation -> (Operation, Decimal)? in
            guard let amount = rates.convert(operation.reportingAmount, from: operation.currency, to: currency) else { return nil }
            return (operation, amount)
        }
        let operation = ranked.min { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            if lhs.0.date != rhs.0.date { return lhs.0.date < rhs.0.date }
            return lhs.0.id.uuidString < rhs.0.id.uuidString
        }?.0
        if let operation, operation.kind == .adjustment { return (operation.displayIcon, operation.displayColor) }
        let category = operation?.category
        let top = category?.parent ?? category
        return (top?.iconName ?? "tag.fill", (top?.color ?? .graphite).color)
    }

    /// Income for one calendar day. Transfers are not income, and investment
    /// set-asides are removed before this runs. The heat map does not carry this sum.
    private static func richestDay(
        operations: [Operation],
        rangeStart: Date,
        rangeEnd: Date,
        currency: Currency,
        rates: ExchangeRates,
        hiddenCategories: Set<UUID>,
        calendar: Calendar
    ) -> YearDayFact? {
        var totals: [Date: Decimal] = [:]
        for operation in operations {
            guard operation.transferID == nil, operation.effectiveKind == .income else { continue }
            guard operation.date >= rangeStart, operation.date <= rangeEnd else { continue }
            if let category = operation.category, hiddenCategories.contains(category.id) { continue }
            let day = calendar.startOfDay(for: operation.date)
            totals[day, default: 0] += rates.convert(operation.reportingAmount, from: operation.currency, to: currency) ?? 0
        }
        return totals.filter { $0.value > 0 }.max { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            return lhs.key > rhs.key
        }.map { YearDayFact(date: $0.key, amount: $0.value) }
    }
}
