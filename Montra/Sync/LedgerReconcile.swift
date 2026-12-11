import Foundation
import SQLite3
import SwiftData

/// Collapses rows that are the same ledger entry twice.
///
/// Two different things arrive that way. A second Mac creates its own starter
/// categories and periods before the real ones download, so those match by name
/// or by date range and have different ids. A CloudKit record can also be
/// uploaded twice under two record names while keeping the model's id; those
/// match by id. User categories that merely share a name are left alone.
@MainActor
enum LedgerReconcile {
    struct Result: Equatable {
        var categories = 0
        var periods = 0
        var accounts = 0
        var operations = 0
        var plans = 0
        var hasConflicts = false
        var isEmpty: Bool {
            categories == 0 && periods == 0 && accounts == 0 && operations == 0 && plans == 0
        }
    }

    @discardableResult
    static func run(context: ModelContext) -> Result {
        let accounts = fetch(Account.self, in: context)
        let categories = fetch(Category.self, in: context)
        let operations = fetch(Operation.self, in: context)
        let plans = fetch(PlannedOperation.self, in: context)
        let periods = fetch(Period.self, in: context)

        // Reconciliation deletes cloud records. When copies disagree, leave the
        // entire ledger intact, including both sides of transfers and their links.
        guard !hasConflict(accounts, by: \.id, comparing: accountContent),
              !hasConflict(categories, by: \.id, comparing: categoryContent),
              !hasConflict(operations, by: \.id, comparing: OperationConflict.sameContent),
              !hasConflict(plans, by: \.id, comparing: planContent) else {
            return Result(hasConflicts: true)
        }

        let names = CloudRecordNames(context: context)
        var removed = Set<ObjectIdentifier>()
        var result = Result()

        let accountSurvivor = survivors(accounts, names: names) { $0.id }
        let categorySurvivor = survivors(categories, names: names) { $0.id }

        result.operations = mergeOperations(
            operations,
            accountSurvivor: accountSurvivor,
            categorySurvivor: categorySurvivor,
            names: names,
            context: context,
            removed: &removed
        )
        result.plans = mergePlans(
            plans,
            accountSurvivor: accountSurvivor,
            categorySurvivor: categorySurvivor,
            names: names,
            context: context,
            removed: &removed
        )
        // Account deletion cascades to transactions still attached to the copy.
        // Move those off first, including any the inverse has not dropped yet.
        for account in accounts {
            guard let survivor = accountSurvivor[account.id], survivor !== account else { continue }
            for operation in account.operations ?? [] where !removed.contains(ObjectIdentifier(operation)) {
                operation.account = survivor
            }
            for plan in account.plannedOperations ?? [] where !removed.contains(ObjectIdentifier(plan)) {
                plan.account = survivor
            }
        }
        result.accounts = deleteDuplicates(
            accounts,
            survivor: accountSurvivor,
            context: context,
            removed: &removed
        )
        result.categories = deleteDuplicates(
            categories,
            survivor: categorySurvivor,
            context: context,
            removed: &removed
        )

        let liveCategories = categories.filter { !removed.contains(ObjectIdentifier($0)) }
        result.categories += mergeSystemCategories(liveCategories, context: context, removed: &removed)
        result.periods = mergePeriods(periods, context: context, removed: &removed)

        if !result.isEmpty {
            try? context.save()
        }
        return result
    }

    static func hasConflicts(in context: ModelContext) throws -> Bool {
        try hasConflict(context.fetch(FetchDescriptor<Account>()), by: \.id, comparing: accountContent)
            || hasConflict(context.fetch(FetchDescriptor<Category>()), by: \.id, comparing: categoryContent)
            || hasConflict(context.fetch(FetchDescriptor<Operation>()), by: \.id, comparing: OperationConflict.sameContent)
            || hasConflict(context.fetch(FetchDescriptor<PlannedOperation>()), by: \.id, comparing: planContent)
    }

    private static func hasConflict<Row>(
        _ rows: [Row], by id: KeyPath<Row, UUID>, comparing content: (Row, Row) -> Bool
    ) -> Bool {
        var firstByID: [UUID: Row] = [:]
        for row in rows {
            let key = row[keyPath: id]
            if let first = firstByID[key] {
                if !content(first, row) { return true }
            } else {
                firstByID[key] = row
            }
        }
        return false
    }

    private static func accountContent(_ lhs: Account, _ rhs: Account) -> Bool {
        (lhs.name, lhs.currencyRaw, lhs.initialAmount, lhs.isSavings, lhs.isHiddenFromOverview)
            == (rhs.name, rhs.currencyRaw, rhs.initialAmount, rhs.isSavings, rhs.isHiddenFromOverview)
            && (lhs.iconName, lhs.colorRaw, lhs.sortIndex) == (rhs.iconName, rhs.colorRaw, rhs.sortIndex)
    }

    private static func categoryContent(_ lhs: Category, _ rhs: Category) -> Bool {
        (lhs.name, lhs.kindRaw, lhs.iconName, lhs.colorRaw) == (rhs.name, rhs.kindRaw, rhs.iconName, rhs.colorRaw)
            && (lhs.isMandatory, lhs.isSystem, lhs.sortIndex, lhs.parent?.id)
                == (rhs.isMandatory, rhs.isSystem, rhs.sortIndex, rhs.parent?.id)
    }

    private static func planContent(_ lhs: PlannedOperation, _ rhs: PlannedOperation) -> Bool {
        (lhs.kindRaw, lhs.amount, lhs.currencyRaw, lhs.date, lhs.place, lhs.note)
            == (rhs.kindRaw, rhs.amount, rhs.currencyRaw, rhs.date, rhs.place, rhs.note)
            && (lhs.seriesID, lhs.frequencyRaw, lhs.weekdayMask, lhs.seriesStart, lhs.seriesEnd)
                == (rhs.seriesID, rhs.frequencyRaw, rhs.weekdayMask, rhs.seriesStart, rhs.seriesEnd)
            && (lhs.account?.id, lhs.category?.id, lhs.linkedOperationID)
                == (rhs.account?.id, rhs.category?.id, rhs.linkedOperationID)
    }

    // MARK: - Same id

    /// One object per duplicated id. The CloudKit record name is the tie-break
    /// both Macs can see, so they delete the same extra server record.
    private static func survivors<T: PersistentModel>(
        _ items: [T],
        names: CloudRecordNames,
        id: (T) -> UUID
    ) -> [UUID: T] {
        var groups: [UUID: [T]] = [:]
        for item in items {
            groups[id(item), default: []].append(item)
        }
        var chosen: [UUID: T] = [:]
        for (key, group) in groups where group.count > 1 {
            chosen[key] = preferred(group, names: names)
        }
        return chosen
    }

    private static func preferred<T: PersistentModel>(_ items: [T], names: CloudRecordNames) -> T {
        items.sorted { lhs, rhs in
            rank(lhs, names: names) < rank(rhs, names: names)
        }[0]
    }

    /// Named CloudKit records sort before rows that have not been uploaded.
    /// Equal names fall through to the older row, then the model id.
    private static func rank<T: PersistentModel>(_ item: T, names: CloudRecordNames) -> (Int, String, Date, String) {
        let recordName = names.name(of: item)
        let created = (item as? Account)?.createdAt
            ?? (item as? Category)?.createdAt
            ?? (item as? Operation)?.createdAt
            ?? (item as? PlannedOperation)?.createdAt
            ?? (item as? Period)?.createdAt
            ?? .distantFuture
        let modelID = (item as? Account)?.id.uuidString
            ?? (item as? Category)?.id.uuidString
            ?? (item as? Operation)?.id.uuidString
            ?? (item as? PlannedOperation)?.id.uuidString
            ?? (item as? Period)?.id.uuidString
            ?? ""
        return (recordName == nil ? 1 : 0, recordName ?? "", created, modelID)
    }

    private static func mergeOperations(
        _ operations: [Operation],
        accountSurvivor: [UUID: Account],
        categorySurvivor: [UUID: Category],
        names: CloudRecordNames,
        context: ModelContext,
        removed: inout Set<ObjectIdentifier>
    ) -> Int {
        var groups: [UUID: [Operation]] = [:]
        for operation in operations {
            groups[operation.id, default: []].append(operation)
        }
        var deleted = 0
        for group in groups.values where group.count > 1 {
            let survivor = preferred(group, names: names)
            retarget(survivor, accountSurvivor: accountSurvivor, categorySurvivor: categorySurvivor)
            for extra in group where extra !== survivor {
                delete(extra, context: context, removed: &removed)
                deleted += 1
            }
        }
        for operation in operations where !removed.contains(ObjectIdentifier(operation)) {
            retarget(operation, accountSurvivor: accountSurvivor, categorySurvivor: categorySurvivor)
        }
        return deleted
    }

    private static func retarget(
        _ operation: Operation,
        accountSurvivor: [UUID: Account],
        categorySurvivor: [UUID: Category]
    ) {
        if let account = operation.account, let survivor = accountSurvivor[account.id], survivor !== account {
            operation.account = survivor
        }
        if let category = operation.category, let survivor = categorySurvivor[category.id], survivor !== category {
            operation.category = survivor
        }
    }

    private static func mergePlans(
        _ plans: [PlannedOperation],
        accountSurvivor: [UUID: Account],
        categorySurvivor: [UUID: Category],
        names: CloudRecordNames,
        context: ModelContext,
        removed: inout Set<ObjectIdentifier>
    ) -> Int {
        var groups: [UUID: [PlannedOperation]] = [:]
        for plan in plans {
            groups[plan.id, default: []].append(plan)
        }
        var deleted = 0
        for group in groups.values where group.count > 1 {
            let survivor = preferred(group, names: names)
            if let account = survivor.account, let kept = accountSurvivor[account.id], kept !== account {
                survivor.account = kept
            }
            if let category = survivor.category, let kept = categorySurvivor[category.id], kept !== category {
                survivor.category = kept
            }
            for extra in group where extra !== survivor {
                delete(extra, context: context, removed: &removed)
                deleted += 1
            }
        }
        for plan in plans where !removed.contains(ObjectIdentifier(plan)) {
            if let account = plan.account, let survivor = accountSurvivor[account.id], survivor !== account {
                plan.account = survivor
            }
            if let category = plan.category, let survivor = categorySurvivor[category.id], survivor !== category {
                plan.category = survivor
            }
        }
        return deleted
    }

    private static func deleteDuplicates<T: PersistentModel>(
        _ items: [T],
        survivor: [UUID: T],
        context: ModelContext,
        removed: inout Set<ObjectIdentifier>
    ) -> Int {
        var deleted = 0
        for item in items {
            let modelID = (item as? Account)?.id
                ?? (item as? Category)?.id
            guard let modelID, let kept = survivor[modelID], kept !== item else { continue }
            if let category = item as? Category {
                for child in category.children ?? [] where !removed.contains(ObjectIdentifier(child)) {
                    child.parent = kept as? Category
                }
            }
            delete(item, context: context, removed: &removed)
            deleted += 1
        }
        return deleted
    }

    /// Keeps one starter category per (kind, name), moves its operations over and
    /// deletes the duplicates.
    private static func mergeSystemCategories(
        _ categories: [Category],
        context: ModelContext,
        removed: inout Set<ObjectIdentifier>
    ) -> Int {
        let system = categories.filter {
            !removed.contains(ObjectIdentifier($0)) && $0.isSystem && $0.parent == nil
        }
        var groups: [String: [Category]] = [:]
        for category in system {
            groups["\(category.kindRaw)|\(category.name)", default: []].append(category)
        }

        var deleted = 0
        for group in groups.values where group.count > 1 {
            let ordered = group.sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
            guard let survivor = ordered.first else { continue }
            for duplicate in ordered.dropFirst() {
                for operation in duplicate.operations ?? [] where !removed.contains(ObjectIdentifier(operation)) {
                    operation.category = survivor
                }
                for child in duplicate.children ?? [] where !removed.contains(ObjectIdentifier(child)) {
                    child.parent = survivor
                }
                delete(duplicate, context: context, removed: &removed)
                deleted += 1
            }
        }
        return deleted
    }

    /// Keeps one period per exact date range. A hand-edited period wins, because
    /// regenerating would otherwise discard the person's own boundary.
    private static func mergePeriods(
        _ periods: [Period],
        context: ModelContext,
        removed: inout Set<ObjectIdentifier>
    ) -> Int {
        var groups: [String: [Period]] = [:]
        for period in periods where !removed.contains(ObjectIdentifier(period)) {
            let start = Int(period.start.timeIntervalSince1970)
            let end = Int(period.end.timeIntervalSince1970)
            groups["\(start)|\(end)", default: []].append(period)
        }

        var deleted = 0
        for group in groups.values where group.count > 1 {
            let ordered = group.sorted {
                if $0.isManual != $1.isManual { return $0.isManual }
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
            guard let survivor = ordered.first else { continue }
            for duplicate in ordered.dropFirst() {
                delete(duplicate, context: context, removed: &removed)
                deleted += 1
            }
            _ = survivor
        }
        return deleted
    }

    private static func delete(
        _ model: some PersistentModel,
        context: ModelContext,
        removed: inout Set<ObjectIdentifier>
    ) {
        let key = ObjectIdentifier(model)
        guard removed.insert(key).inserted else { return }
        context.delete(model)
    }

    private static func fetch<T: PersistentModel>(_ type: T.Type, in context: ModelContext) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }
}

/// CloudKit record names already stored for this Mac's rows. Empty for an
/// in-memory store, which has nothing to mirror.
struct CloudRecordNames {
    private var byRow: [String: String] = [:]

    init(context: ModelContext) {
        for configuration in context.container.configurations where !configuration.isStoredInMemoryOnly {
            byRow.merge(Self.load(configuration.url)) { current, _ in current }
        }
    }

    func name(of model: any PersistentModel) -> String? {
        guard let key = Self.primaryKey(of: model) else { return nil }
        return byRow["\(model.persistentModelID.entityName)\t\(key)"]
    }

    static func primaryKey(of model: any PersistentModel) -> Int? {
        let text = String(describing: model.persistentModelID)
        guard let match = text.range(of: #"/p(\d+)"#, options: .regularExpression) else { return nil }
        let digits = text[match].dropFirst(2)
        return Int(digits)
    }

    private static func load(_ url: URL) -> [String: String] {
        var database: OpaquePointer?
        let uri = url.absoluteString + "?mode=ro"
        guard sqlite3_open_v2(uri, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            if database != nil { sqlite3_close(database) }
            return [:]
        }
        defer { sqlite3_close(database) }
        let sql = """
        SELECT p.Z_NAME, m.ZENTITYPK, m.ZCKRECORDNAME
        FROM ANSCKRECORDMETADATA m
        JOIN Z_PRIMARYKEY p ON p.Z_ENT = m.ZENTITYID
        WHERE m.ZCKRECORDNAME IS NOT NULL
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(statement) }
        var loaded: [String: String] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameChars = sqlite3_column_text(statement, 0),
                  let recordChars = sqlite3_column_text(statement, 2) else { continue }
            let entity = String(cString: nameChars)
            let pk = Int(sqlite3_column_int64(statement, 1))
            loaded["\(entity)\t\(pk)"] = String(cString: recordChars)
        }
        return loaded
    }
}
