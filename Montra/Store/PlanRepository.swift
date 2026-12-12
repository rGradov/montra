import Foundation
import SwiftData

@MainActor
struct PlanRepository {
    let context: ModelContext

    @discardableResult
    func create(
        kind: OperationKind,
        amount: Decimal,
        account: Account,
        category: Category?,
        date: Date,
        place: String,
        note: String,
        frequency: PlanFrequency,
        weekdays: Set<Int>,
        end: Date,
        seriesID: UUID = UUID(),
        saveImmediately: Bool = true
    ) -> [PlannedOperation] {
        let dates = PlanSchedule.dates(
            start: date,
            end: end,
            frequency: frequency,
            weekdays: weekdays
        )
        guard !dates.isEmpty else { return [] }

        let plans = dates.map { dueDate in
            PlannedOperation(
                seriesID: seriesID,
                kind: kind,
                amount: amount,
                currency: account.currency,
                date: dueDate,
                place: place.trimmingCharacters(in: .whitespacesAndNewlines),
                note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                frequency: frequency,
                weekdays: weekdays,
                seriesStart: date,
                seriesEnd: end,
                account: account,
                category: category
            )
        }
        for plan in plans { context.insert(plan) }
        if saveImmediately { try? context.save() }
        return plans
    }

    enum EditError: Error { case invalidChange }

    struct Changes {
        var amount: Decimal?
        var category: Category?
        var clearCategory = false
        var place: String?
        var note: String?
        var date: Date?
    }

    @discardableResult
    func update(_ plan: PlannedOperation, series: Bool, changes: Changes) throws -> Int {
        guard !plan.isLinked, !series || changes.date == nil,
              changes.amount.map({ $0 > 0 }) ?? true,
              changes.category.map({ $0.kind == plan.kind }) ?? true else {
            throw EditError.invalidChange
        }
        let seriesID = plan.seriesID
        let targets = series ? try context.fetch(FetchDescriptor<PlannedOperation>(
            predicate: #Predicate { $0.seriesID == seriesID && $0.linkedOperationID == nil }
        )) : [plan]
        for target in targets {
            if let amount = changes.amount { target.amount = amount }
            if changes.clearCategory || changes.category != nil { target.category = changes.category }
            if let place = changes.place { target.place = place }
            if let note = changes.note { target.note = note }
            if let date = changes.date { target.date = date }
        }
        return targets.count
    }

    func delete(_ plan: PlannedOperation) {
        context.delete(plan)
        try? context.save()
    }

    func deleteSeries(_ plan: PlannedOperation) {
        let seriesID = plan.seriesID
        let all = (try? context.fetch(FetchDescriptor<PlannedOperation>())) ?? []
        for item in all where item.seriesID == seriesID {
            context.delete(item)
        }
        try? context.save()
    }

    func link(_ plan: PlannedOperation, to operation: Operation) {
        plan.linkedOperationID = operation.id
        try? context.save()
    }
}
