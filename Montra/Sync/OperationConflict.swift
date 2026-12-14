import CryptoKit
import Foundation
import SwiftData

/// A preview concerns physical copies of a single operation. Their ledger ID
/// stays the same, so references to that ID continue to point to the survivor.
@MainActor
enum OperationConflict {
    struct Balance: Codable, Equatable {
        let accountID: UUID
        let name: String
        let currency: Currency
        let before: Decimal
        let after: Decimal
    }

    struct Version: Codable, Equatable, Identifiable {
        let id: String
        let token: String
        let kind: OperationKind
        let currency: Currency
        let amount: Decimal
        let date: Date
        let account: String
        let category: String
        let note: String
        let place: String
        let latitude: Double?
        let longitude: Double?
        let balances: [Balance]
    }

    struct Group: Codable, Identifiable {
        let id: UUID
        let versions: [Version]
        let canResolve: Bool
    }

    private struct Record: Encodable {
        let rowID: String
        let accountID: PersistentIdentifier?
        let categoryID: PersistentIdentifier?
        let transferID: UUID?
        let adjustmentRequestFingerprint: String?
        let kind: String
        let currency: String
        let amount: Decimal
        let date: Date
        let place: String
        let note: String
        let latitude: Double?
        let longitude: Double?

        init(_ operation: Operation) {
            let identity = String(describing: operation.persistentModelID)
            rowID = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
            accountID = operation.account?.persistentModelID
            categoryID = operation.category?.persistentModelID
            transferID = operation.transferID
            adjustmentRequestFingerprint = operation.adjustmentRequestFingerprint
            kind = operation.kindRaw
            currency = operation.currencyRaw
            amount = operation.amount
            date = operation.date
            place = operation.place
            note = operation.note
            latitude = operation.latitude
            longitude = operation.longitude
        }
    }

    private struct Preview: Encodable {
        let records: [Record]
        let selectedID: String
        let balances: [Balance]
    }

    enum ResolutionError: Error {
        case changed, unsafe
    }

    static func sameContent(_ lhs: Operation, _ rhs: Operation) -> Bool {
        (lhs.kindRaw, lhs.amount, lhs.currencyRaw, lhs.date) == (rhs.kindRaw, rhs.amount, rhs.currencyRaw, rhs.date)
            && (lhs.place, lhs.latitude, lhs.longitude, lhs.note) == (rhs.place, rhs.latitude, rhs.longitude, rhs.note)
            && (lhs.account?.id, lhs.category?.id, lhs.transferID) == (rhs.account?.id, rhs.category?.id, rhs.transferID)
            && lhs.adjustmentRequestFingerprint == rhs.adjustmentRequestFingerprint
    }

    static func list(in context: ModelContext) throws -> [Group] {
        let operations = try context.fetch(FetchDescriptor<Operation>())
        let protected = try protectedOperations(in: context)
        return try Dictionary(grouping: operations, by: \.id).values.compactMap {
            try makeGroup($0, protected: protected)
        }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Stages one deletion set. The caller saves the transaction or rolls it
    /// back on error. Transfers and ambiguous accounts cannot be resolved here.
    @discardableResult
    static func resolve(id: UUID, keeping versionID: String, token: String, in context: ModelContext) throws -> Int {
        let rows = try context.fetch(FetchDescriptor<Operation>(predicate: #Predicate { $0.id == id }))
        guard let group = try makeGroup(rows, protected: protectedOperations(in: context)) else { throw ResolutionError.changed }
        guard group.canResolve else { throw ResolutionError.unsafe }
        guard group.versions.contains(where: { $0.id == versionID && $0.token == token }) else {
            throw ResolutionError.changed
        }
        for row in rows where Record(row).rowID != versionID {
            context.delete(row)
        }
        return rows.count - 1
    }

    private static func protectedOperations(in context: ModelContext) throws -> Set<UUID> {
        Set(try context.fetch(FetchDescriptor<PlannedOperation>()).compactMap(\.linkedOperationID))
    }

    private static func makeGroup(_ rows: [Operation], protected: Set<UUID>) throws -> Group? {
        guard let first = rows.first, rows.contains(where: { !sameContent(first, $0) }) else { return nil }
        let copies = rows.map { ($0, Record($0)) }.sorted { $0.1.rowID < $1.1.rowID }
        let ordered = copies.map { $0.0 }
        let records = copies.map { $0.1 }
        let accounts = Dictionary(grouping: ordered.compactMap(\.account), by: \.id)
        let safe = !protected.contains(first.id) && ordered.allSatisfy { $0.transferID == nil && $0.account != nil }
            && accounts.values.allSatisfy { Set($0.map(\.persistentModelID)).count == 1 }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Group(id: first.id, versions: try copies.map { operation, record in
            let balances = accounts.values.compactMap(\.first).map { account in
                let removed = ordered.filter { $0 !== operation && $0.account === account }
                let after = removed.reduce(account.balance) { $0 - $1.signedAmount }
                return Balance(accountID: account.id, name: account.name, currency: account.currency,
                               before: account.balance, after: after)
            }.sorted { $0.accountID.uuidString < $1.accountID.uuidString }
            let preview = Preview(records: records, selectedID: record.rowID, balances: balances)
            let token = SHA256.hash(data: try encoder.encode(preview)).map { String(format: "%02x", $0) }.joined()
            return Version(id: record.rowID, token: token, kind: operation.kind, currency: operation.currency,
                           amount: operation.amount, date: operation.date, account: operation.account?.name ?? "",
                           category: operation.category?.displayName ?? "", note: operation.note,
                           place: operation.place, latitude: operation.latitude, longitude: operation.longitude,
                           balances: balances)
        }, canResolve: safe)
    }
}
