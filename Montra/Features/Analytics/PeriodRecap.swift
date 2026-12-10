import Foundation

struct PeriodRecap {
    let period: Period
    let currency: Currency
    let income: Decimal
    let expenses: Decimal
    let savingsIn: Decimal
    let savingsOut: Decimal
    let largest: (operation: Operation, amount: Decimal)?

    var saved: Decimal { savingsIn - savingsOut }

    static func latest(in periods: [Period], now: Date) -> Period? {
        periods.filter { $0.end < now }.max { $0.end < $1.end }
    }

    static func hiddenCategories(_ raw: String) -> Set<UUID> {
        Set(raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    init(period: Period, operations: [Operation], currency: Currency, rates: ExchangeRates,
         hiddenCategories: Set<UUID>, now: Date = .now) {
        self.period = period
        self.currency = currency
        let snapshot = AnalyticsEngine.snapshot(
            range: AnalyticsEngine.periodRange(period: period, previous: nil, now: now),
            operations: operations, displayCurrency: currency, rates: rates,
            hiddenCategoryIDs: hiddenCategories, now: now
        )
        income = snapshot.income
        expenses = snapshot.expenses
        savingsIn = snapshot.savingsIn
        savingsOut = snapshot.savingsOut
        largest = snapshot.categories.flatMap(\.operations).compactMap { operation -> (operation: Operation, amount: Decimal)? in
            guard let amount = rates.convert(operation.amount, from: operation.currency, to: currency) else { return nil }
            return (operation, amount)
        }.min { lhs, rhs in
            if lhs.amount != rhs.amount { return lhs.amount > rhs.amount }
            if lhs.operation.date != rhs.operation.date { return lhs.operation.date < rhs.operation.date }
            return lhs.operation.id.uuidString < rhs.operation.id.uuidString
        }
    }
}
