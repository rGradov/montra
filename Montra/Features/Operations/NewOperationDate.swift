import Foundation

/// The date a new transaction form opens on.
///
/// The first transaction of a calendar day opens at the current moment. After
/// one is saved today for another day, the next form reuses that date and time,
/// so several past days can be entered without setting the date again.
enum NewOperationDate {
    static func initial(
        operations: [Operation],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> Date {
        guard let latest = operations
            .filter({ calendar.isDate($0.createdAt, inSameDayAs: now) })
            .max(by: { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString
            })
        else { return now }

        guard !calendar.isDate(latest.date, inSameDayAs: now) else { return now }
        return latest.date
    }
}
