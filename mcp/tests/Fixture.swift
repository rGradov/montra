import Foundation
import SwiftData

@main
struct Fixture {
    @MainActor
    static func main() async throws {
        let port = UInt16(CommandLine.arguments[1])!
        let schema = Schema([Account.self, Category.self, Operation.self, Period.self, PlannedOperation.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = container.mainContext
        context.insert(Account(name: "Fixture", currency: .byn, initialAmount: 25, iconName: "creditcard.fill", color: .blue))
        if CommandLine.arguments.contains("conflict") {
            let account = try context.fetch(FetchDescriptor<Account>()).first!
            let first = Operation(kind: .expense, amount: 4, currency: .byn, date: .now,
                                  account: account, category: nil)
            let second = Operation(kind: .expense, amount: 6, currency: .byn, date: first.date,
                                   account: account, category: nil)
            second.id = first.id
            context.insert(first)
            context.insert(second)
        }
        let closed = Period(start: Date(timeIntervalSince1970: 1794182400),
                            end: Date(timeIntervalSince1970: 1794268799))
        closed.id = UUID(uuidString: "3b80bd27-2229-4238-8eab-3b22ef9fb700")!
        context.insert(closed)
        let now = Date.now
        let dayAfterTomorrow = Calendar.current.date(byAdding: .day, value: 2,
                                                      to: Calendar.current.startOfDay(for: now))!
        context.insert(Period(start: now.addingTimeInterval(-3_600), end: dayAfterTomorrow.addingTimeInterval(-1)))
        try context.save()

        let server = try LocalHTTPServer(port: port)
        let defaults = UserDefaults(suiteName: "montra.fixture.\(UUID().uuidString)")!
        defaults.set("eur", forKey: "montra.primaryCurrency")
        let ledger = LedgerAPI(context: context, defaults: defaults)
        server.start(token: String(repeating: "a", count: 64)) { state in
            if case .failed = state { exit(1) }
        } handle: { body, reply in
            Task { @MainActor in
                reply(LocalIntegration.respond(
                    body, ledger: ledger, allowDelete: CommandLine.arguments[2] == "1"
                ))
            }
        }
        defer { server.stop() }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
    }
}
