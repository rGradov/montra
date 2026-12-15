#if os(macOS)
import AppKit
import CloudKit
import Foundation
import SwiftData
import SwiftUI

/// A launch-time check of the money and period rules, run with `-selftest`.
/// It uses an in-memory store, prints one line per rule and exits non-zero on a
/// failure, so the arithmetic behind the screens is verified without the UI.
@MainActor
enum SelfTest {
    static func runIfRequested() -> Bool {
        guard CommandLine.arguments.contains("-selftest") else { return false }
        var failures = 0
        let english = AppLocalization.language == "en"

        func check(_ condition: Bool, _ label: String) {
            print(condition ? "PASS  \(label)" : "FAIL  \(label)")
            if !condition { failures += 1 }
        }

        let categorySymbols = CategoryIcons.options.map(\.symbol)
        let ledgerSymbols = Set(categorySymbols + AccountIconCatalog.symbols + ["arrow.left.arrow.right", "slider.horizontal.3"])
        let missingSymbols = ledgerSymbols.filter {
            guard let asset = LedgerGlyph.assetName(for: $0), AppAssets.image(named: asset) != nil else { return true }
            return NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil
        }
        let entities = Dictionary(uniqueKeysWithValues: ModelContainerFactory.schema.entities.map { ($0.name, $0) })
        let unpaired = ModelContainerFactory.schema.entities.flatMap { entity in
            entity.relationships.compactMap { relationship -> String? in
                let namedInverse = relationship.inverseName.flatMap { name -> Schema.Relationship? in
                    guard !name.isEmpty else { return nil }
                    return entities[relationship.destination]?.relationshipsByName[name]
                }
                let linked = namedInverse != nil || relationship.inverseKeyPath != nil
                return linked ? nil : "\(entity.name).\(relationship.name)"
            }
        }
        let uniqueEntities = ModelContainerFactory.schema.entities
            .filter { !$0.uniquenessConstraints.isEmpty }
            .map(\.name)
        check(
            unpaired.isEmpty && uniqueEntities.isEmpty,
            "схема совместима с CloudKit: \(unpaired.joined(separator: ", ")) \(uniqueEntities.joined(separator: ", "))"
        )
        check(missingSymbols.isEmpty, "все иконки категорий доступны: \(missingSymbols)")
        check(["hand.heart.fill", "cigarette.fill"].allSatisfy {
            categorySymbols.contains(AppIconSymbol.resolved($0))
        }, "старые имена иконок заменяются доступными")
        check(AppIconGlyph.isEmoji("💳") && !AppIconGlyph.isEmoji("creditcard.fill"),
              "эмодзи-иконка отличается от имени символа")
        let accountSymbols = AccountIconCatalog.options.map(\.symbol)
        check(accountSymbols.allSatisfy {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
        }, "все иконки счетов доступны")
        let categoryEmojis = CategoryIcons.options.map(\.emoji)
        check(Set(categoryEmojis).count == categoryEmojis.count,
              "у каждой иконки категории свой эмодзи")
        check(CategoryIcons.options.allSatisfy {
            AppIconGlyph.isEmoji($0.emoji)
                && CategoryIcons.catalog(for: .expense).symbol(for: $0.emoji) == $0.symbol
        }, "эмодзи категории возвращается к своей иконке")
        check(CategoryIcons.favorites(for: .expense).count == 5
              && CategoryIcons.favorites(for: .income).count == 5,
              "быстрый ряд категорий показывает пять иконок")
        let accountEmojis = AccountIconCatalog.options.map(\.emoji)
        check(Set(accountEmojis).count == accountEmojis.count,
              "у каждой иконки счёта свой эмодзи")

        // The sheet saves the chosen glyph verbatim, so an emoji chosen for a
        // category must come back from a fresh store unchanged.
        let glyphContainer = ModelContainerFactory.make(inMemory: true)
        let glyphContext = ModelContext(glyphContainer)
        let petCategory = CategoryRepository(context: glyphContext).create(
            name: "Питомцы", kind: .expense, color: .pink, iconName: "🐱", isMandatory: false
        )
        let storedPets = (try? glyphContext.fetch(FetchDescriptor<Category>()))?
            .first { $0.id == petCategory.id }
        check(storedPets?.iconName == "🐱", "эмодзи категории сохраняется и читается")

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "montra.selftest") ?? .standard)
        settings.periodMode = .payday
        settings.paydayDay = 15

        let container = ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)

        let integrationSuite = "montra.selftest.integration"
        if let defaults = UserDefaults(suiteName: integrationSuite) {
            defaults.removePersistentDomain(forName: integrationSuite)
            let accountDeleteKey = "montra.integration.allowAccountDeletion"
            let entryDeleteKey = "montra.integration.allowEntryDeletion"
            defaults.set(true, forKey: accountDeleteKey)
            check(!LocalIntegration(container: container, available: false, defaults: defaults).allowDelete,
                  "разрешение удаления только счетов не расширяется")
            defaults.set(false, forKey: accountDeleteKey)
            defaults.set(true, forKey: entryDeleteKey)
            check(!LocalIntegration(container: container, available: false, defaults: defaults).allowDelete,
                  "разрешение удаления только операций и планов не расширяется")
            defaults.set(true, forKey: accountDeleteKey)
            let integration = LocalIntegration(container: container, available: false, defaults: defaults)
            check(integration.allowDelete, "два старых разрешения включают общее")
            integration.allowDelete = false
            check(!LocalIntegration(container: container, available: false, defaults: defaults).allowDelete,
                  "общее разрешение сохраняется после выключения")
            defaults.removePersistentDomain(forName: integrationSuite)
        } else {
            check(false, "доступны тестовые настройки интеграции")
        }

        // 1. Payday periods are contiguous and span the expected days.
        let periods = PeriodService.generatedPeriods(rule: settings.rule, covering: date(year: 2026, month: 11, day: 9))
        check(periods.count > 5, "периоды сгенерированы")
        var contiguous = true
        for index in 0..<(periods.count - 1) {
            if abs(periods[index].end.addingTimeInterval(1).timeIntervalSince(periods[index + 1].start)) > 0.5 {
                contiguous = false
            }
        }
        check(contiguous, "границы периодов непрерывны")

        let october = periods.first { month(of: $0.start) == 10 && year(of: $0.start) == 2026 }
        check(october?.days == 31, "октябрьский период — 31 день")
        check(day(of: october?.start) == 15, "период начинается 15-го")
        check(day(of: october?.end) == 14, "период заканчивается 14-го")
        check(october?.contains(date(year: 2026, month: 11, day: 9)) == true, "9 ноября входит в период")

        // 2. A 31st payday clamps to the last day of a short month.
        settings.paydayDay = 31
        let clamped = PeriodService.generatedPeriods(rule: settings.rule, covering: date(year: 2027, month: 2, day: 10))
        let february = clamped.first { month(of: $0.start) == 2 && year(of: $0.start) == 2027 }
        check(day(of: february?.start) == 28, "31-е в феврале превращается в 28-е")

        // 3. Fixed-length periods.
        settings.periodMode = .fixedDays
        settings.fixedLengthDays = 10
        let fixed = PeriodService.generatedPeriods(rule: settings.rule, covering: date(year: 2026, month: 11, day: 9))
        check(fixed.allSatisfy { $0.days == 10 }, "фиксированные периоды по 10 дней")
        check(fixed.count > 5, "фиксированные периоды сгенерированы")

        // 4. Moving one boundary drags its neighbours, with no gap.
        settings.periodMode = .payday
        settings.paydayDay = 15
        for period in periods { context.insert(period) }
        try? context.save()
        let target = periods.first { month(of: $0.start) == 10 && year(of: $0.start) == 2026 }!
        PeriodService.update(
            period: target,
            startDay: date(year: 2026, month: 10, day: 13),
            endDay: date(year: 2026, month: 11, day: 12),
            context: context
        )
        let sorted = PeriodService.sorted(PeriodService.allPeriods(context))
        let index = sorted.firstIndex { $0.id == target.id }!
        check(day(of: target.start) == 13, "начало периода сдвинулось")
        check(day(of: target.end) == 12, "конец периода сдвинулся")
        check(sorted[index - 1].end.addingTimeInterval(1).timeIntervalSince(target.start) < 1, "предыдущий период примкнул")
        check(target.end.addingTimeInterval(1).timeIntervalSince(sorted[index + 1].start) < 1, "следующий период примкнул")
        check(target.isManual, "правка помечена ручной")

        if let window = PeriodService.ruleWindow(for: target, rule: settings.rule) {
            check(day(of: window.start) == 15 && month(of: window.start) == 10, "окно правила — октябрь, месяц с наибольшим пересечением")
            check(day(of: window.end) == 14 && month(of: window.end) == 11, "окно правила заканчивается 14 ноября")
            check(PeriodService.isShifted(target, rule: settings.rule), "сдвинутые границы отличаются от правила")
            PeriodService.update(
                period: target,
                startDay: window.start,
                endDay: window.end,
                context: context,
                marksManual: false
            )
            check(day(of: target.start) == 15 && day(of: target.end) == 14, "сброс вернул окно правила")
            check(!target.isManual, "сброс снимает ручную пометку")
            check(!PeriodService.isShifted(target, rule: settings.rule), "после сброса период не сдвинут")
        } else {
            check(false, "окно правила найдено")
        }

        let pulled = Period(
            start: Calendar.current.startOfDay(for: date(year: 2026, month: 11, day: 12)),
            end: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: date(year: 2026, month: 12, day: 14)))?.addingTimeInterval(-1) ?? date(year: 2026, month: 12, day: 14)
        )
        let pulledWindow = PeriodService.ruleWindow(for: pulled, rule: settings.rule)
        check(day(of: pulledWindow?.start) == 15 && month(of: pulledWindow?.start) == 11, "начало, затянутое в прошлый месяц, возвращается в этот")

        let fresh = PeriodService.generatedPeriods(rule: settings.rule, covering: date(year: 2026, month: 12, day: 10))
        let viewing = date(year: 2026, month: 12, day: 10)
        let firstRecord = date(year: 2026, month: 11, day: 20)
        let listed = PeriodService.browsablePeriods(in: fresh, recordDates: [firstRecord], now: viewing)
        check(listed.count == 1, "пустые месяцы до первой записи скрыты")
        check(listed.first?.contains(viewing) == true, "месяц с сегодняшним днём остаётся в списке")
        check(!listed.contains { month(of: $0.start) == 10 }, "октябрь без записей не показывается")

        let withHistory = PeriodService.browsablePeriods(
            in: fresh,
            recordDates: [date(year: 2026, month: 10, day: 20), date(year: 2027, month: 1, day: 3)],
            now: viewing
        )
        check(withHistory.contains { $0.contains(date(year: 2026, month: 10, day: 20)) }, "месяц первой записи виден")
        check(withHistory.contains { $0.contains(viewing) }, "текущий месяц виден рядом с историей")
        check(withHistory.contains { $0.contains(date(year: 2027, month: 1, day: 3)) }, "будущий месяц с записью виден")
        check(!withHistory.contains { month(of: $0.start) == 9 && year(of: $0.start) == 2026 }, "месяц до первой записи скрыт")

        var many: [Date] = []
        for offset in -20...8 {
            if let day = Calendar.current.date(byAdding: .month, value: offset, to: date(year: 2026, month: 12, day: 20)) {
                many.append(day)
            }
        }
        let capped = PeriodService.browsablePeriods(in: fresh, recordDates: many, now: viewing)
        check(capped.count == 12, "в списке не больше 12 периодов")
        check(capped.contains { $0.contains(viewing) }, "среди 12 остаётся текущий месяц")
        let onlyCurrent = PeriodService.browsablePeriods(in: fresh, recordDates: [], now: viewing)
        check(onlyCurrent.count == 1 && onlyCurrent[0].contains(viewing), "без записей виден только текущий период")
        let pinned = fresh.first { month(of: $0.start) == 9 && year(of: $0.start) == 2026 }!
        let keptOpen = PeriodService.browsablePeriods(in: fresh, recordDates: [firstRecord], now: viewing, including: pinned)
        check(keptOpen.contains { $0.id == pinned.id }, "месяц на экране остаётся в списке после правки")
        check(keptOpen.count <= 12, "список с месяцем на экране не длиннее 12")
        check(keptOpen.contains { $0.contains(viewing) }, "текущий месяц не вытесняется открытым")

        let future = fresh.first { $0.contains(date(year: 2026, month: 12, day: 20)) }!
        let open = fresh.first { $0.contains(viewing) }!
        check(PeriodRecap.clock(for: future, now: viewing) == future.end, "другой месяц итогов считается до своего конца")
        check(PeriodRecap.clock(for: open, now: viewing) == viewing, "открытый месяц итогов использует текущий день")
        let edges = [open.start.addingTimeInterval(-1), open.start, open.start, open.end, open.end.addingTimeInterval(1)]
        check(PeriodService.recordCount(in: open, sortedRecords: edges, date: \.self) == 3, "счётчик включает обе границы периода и повторяющиеся даты")
        let rates = ExchangeRates(bynPerUnit: [.byn: 1], date: nil, fetchedAt: nil, source: .fallback)
        let laterIncome = Operation(
            kind: .income,
            amount: 10,
            currency: .byn,
            date: date(year: 2026, month: 12, day: 20),
            account: nil,
            category: nil
        )
        let fullRecap = PeriodRecap(
            period: future,
            operations: [laterIncome],
            currency: .byn,
            rates: rates,
            hiddenCategories: [],
            now: PeriodRecap.clock(for: future, now: viewing)
        )
        let openingDay = date(year: 2026, month: 12, day: 15)
        let eveningIncome = Operation(kind: .income, amount: 5_480, currency: .byn,
                                      date: openingDay.addingTimeInterval(7 * 3_600), account: nil, category: nil)
        let earlyRecap = PeriodRecap(
            period: future,
            operations: [laterIncome, eveningIncome],
            currency: .byn,
            rates: rates,
            hiddenCategories: [],
            now: PeriodRecap.clock(for: future, now: openingDay)
        )
        check(fullRecap.income == 10, "итоги месяца включают операцию, которая в нём уже есть")
        check(earlyRecap.income == 5_480, "в первый день история включает вечерний доход и пропускает последующие дни")

        // 5. Account balance = initial + income − expense.
        let account = Account(name: "Тест", currency: .byn, initialAmount: 100, iconName: "creditcard.fill", color: .blue)
        context.insert(account)
        let food = Category(name: "Еда", kind: .expense, color: .green, iconName: "cart.fill", isMandatory: true, isSystem: true)
        let salary = Category(name: "Зарплата", kind: .income, color: .green, iconName: "banknote.fill", isSystem: true)
        context.insert(food)
        context.insert(salary)
        let income = Operation(kind: .income, amount: 50, currency: .byn, date: .now, account: account, category: salary)
        let expense = Operation(kind: .expense, amount: 20, currency: .byn, date: .now, account: account, category: food)
        context.insert(income)
        context.insert(expense)
        try? context.save()
        check(account.balance == 130, "баланс счёта учитывает доходы и расходы")
        check(expense.amountText() == (english ? "−20.00 Br" : "−20,00 Br"), "расход печатается со знаком минус")
        check(income.amountText() == (english ? "+50.00 Br" : "+50,00 Br"), "доход печатается со знаком плюс")
        check(Finance.mandatoryExpenses([income, expense], currency: .byn) == 20, "обязательные расходы посчитаны")
        check(Finance.shareText(0.5) == (english ? "50.0%" : "50,0%"), "доля печатается как процент")

        // 5b. Analytics: period totals, previous comparison, cumulative chart
        // and the heat grid all come from the same operations.
        let analyticsNow = date(year: 2026, month: 11, day: 11)
        let analyticsAccount = Account(
            name: "Аналитика",
            currency: .byn,
            initialAmount: 0,
            iconName: "creditcard.fill",
            color: .blue
        )
        let analyticsHousing = Category(
            name: "Жильё",
            kind: .expense,
            color: .blue,
            iconName: "house.fill",
            isMandatory: true
        )
        let analyticsFood = Category(
            name: "Еда",
            kind: .expense,
            color: .green,
            iconName: "cart.fill",
            isMandatory: false
        )
        let analyticsSalary = Category(
            name: "Доход",
            kind: .income,
            color: .green,
            iconName: "banknote.fill"
        )
        var analyticsOps = [
            Operation(kind: .expense, amount: 600, currency: .byn,
                      date: date(year: 2026, month: 10, day: 20),
                      account: analyticsAccount, category: analyticsHousing),
            Operation(kind: .expense, amount: 400, currency: .byn,
                      date: date(year: 2026, month: 11, day: 1),
                      account: analyticsAccount, category: analyticsFood),
            Operation(kind: .income, amount: 1_000, currency: .byn,
                      date: date(year: 2026, month: 11, day: 2),
                      account: analyticsAccount, category: analyticsSalary),
            Operation(kind: .expense, amount: 500, currency: .byn,
                      date: date(year: 2026, month: 9, day: 20),
                      account: analyticsAccount, category: analyticsHousing),
            Operation(kind: .expense, amount: 200, currency: .byn,
                      date: date(year: 2026, month: 10, day: 1),
                      account: analyticsAccount, category: analyticsFood),
        ]
        let analyticsSavings = Account(
            name: "Копилка", currency: .byn, initialAmount: 0,
            iconName: "banknote.fill", color: .green, isSavings: true
        )
        let savingsTransferID = UUID()
        let savingsSourceLeg = Operation(
            kind: .expense, amount: 100, currency: .byn,
            date: date(year: 2026, month: 11, day: 3),
            account: analyticsAccount, category: nil
        )
        savingsSourceLeg.transferID = savingsTransferID
        let savingsDestinationLeg = Operation(
            kind: .income, amount: 100, currency: .byn,
            date: date(year: 2026, month: 11, day: 3),
            account: analyticsSavings, category: nil
        )
        savingsDestinationLeg.transferID = savingsTransferID
        let withdrawalID = UUID()
        let withdrawalSourceLeg = Operation(
            kind: .expense, amount: 50, currency: .byn,
            date: date(year: 2026, month: 11, day: 4),
            account: analyticsSavings, category: nil
        )
        withdrawalSourceLeg.transferID = withdrawalID
        let withdrawalDestinationLeg = Operation(
            kind: .income, amount: 50, currency: .byn,
            date: date(year: 2026, month: 11, day: 4),
            account: analyticsAccount, category: nil
        )
        withdrawalDestinationLeg.transferID = withdrawalID
        analyticsOps.append(contentsOf: [
            savingsSourceLeg, savingsDestinationLeg,
            withdrawalSourceLeg, withdrawalDestinationLeg,
        ])

        let analyticsPeriod = Period(
            start: date(year: 2026, month: 10, day: 15),
            end: date(year: 2026, month: 11, day: 14)
        )
        let analyticsPrevious = Period(
            start: date(year: 2026, month: 9, day: 15),
            end: date(year: 2026, month: 10, day: 14)
        )
        let analyticsRange = AnalyticsEngine.periodRange(
            period: analyticsPeriod,
            previous: analyticsPrevious,
            now: analyticsNow
        )
        let analytics = AnalyticsEngine.snapshot(
            range: analyticsRange,
            operations: analyticsOps,
            displayCurrency: .byn,
            rates: .fallback,
            now: analyticsNow
        )
        let cryptoLeg = Operation(
            kind: .income, amount: Decimal(string: "0.28138012")!, currency: .eth,
            date: savingsSourceLeg.date, account: analyticsSavings, category: nil
        )
        cryptoLeg.transferID = savingsTransferID
        let crossCurrencyOps = analyticsOps.filter { $0 !== savingsDestinationLeg } + [cryptoLeg]
        let crossCurrencyStory = PeriodRecap(period: analyticsPeriod, operations: crossCurrencyOps,
                                             currency: .byn, rates: .fallback,
                                             hiddenCategories: [], now: analyticsNow)
        let analyticsWithSavings = AnalyticsEngine.snapshot(
            range: analyticsRange,
            operations: crossCurrencyOps,
            displayCurrency: .byn,
            rates: .fallback,
            includeSavingsTransfers: true,
            now: analyticsNow
        )
        let euroStory = PeriodRecap(period: analyticsPeriod, operations: crossCurrencyOps,
                                    currency: .eur, rates: .fallback, hiddenCategories: [], now: analyticsNow)
        check(analyticsWithSavings.savingsIn == 100 && analyticsWithSavings.savingsOut == 50
                && analyticsWithSavings.expenses == 1_100 && analyticsWithSavings.income == 1_000
                && analyticsWithSavings.remaining == -50
                && crossCurrencyStory.savingsIn == 100 && crossCurrencyStory.saved == 50
                && euroStory.saved == 0 && euroStory.savingsByCurrency[.byn]?.net == 50
                && euroStory.savingsByCurrency[.eth] == nil
                && crossCurrencyStory.expenses == 1_000 && crossCurrencyStory.largest?.amount == 600
                && analyticsWithSavings.categories.reduce(0, { $0 + $1.amount }) == 1_100
                && analyticsWithSavings.days.reduce(0, { $0 + $1.amount }) == 1_100,
              "аналитика: перевод в другой валюте учитывается один раз по сумме списания")
        let closedAt = analyticsPeriod.end.addingTimeInterval(1)
        check(PeriodRecap.current(in: [analyticsPrevious, analyticsPeriod], now: analyticsPeriod.end)?.id == analyticsPeriod.id &&
              PeriodRecap.current(in: [analyticsPrevious, analyticsPeriod], now: closedAt) == nil,
              "история выбирает текущий зарплатный период по его фактическим границам")
        let liveAt = analyticsOps[0].date
        let eveningExpense = Operation(kind: .expense, amount: 900, currency: .byn,
                                       date: liveAt.addingTimeInterval(1), account: analyticsAccount, category: analyticsFood)
        let live = PeriodRecap(period: analyticsPeriod, operations: analyticsOps + [eveningExpense], currency: .byn,
                               rates: .fallback, hiddenCategories: [], now: liveAt)
        check(live.expenses == 1_500 && live.largest?.amount == 900 && live.income == 0,
              "текущая история включает расходы позднее сегодня и исключает расходы следующих дней")
        let recap = PeriodRecap(period: analyticsPeriod, operations: analyticsOps, currency: .byn, rates: .fallback,
                                hiddenCategories: [analyticsHousing.id], now: closedAt)
        check(recap.expenses == 400 && recap.income == 1000 && recap.saved == 50 && recap.largest?.amount == 400,
              "история учитывает фильтр категорий, крупнейшую трату и чистые накопления")
        let internalDestination = Operation(kind: .income, amount: 20, currency: .usd, date: withdrawalSourceLeg.date,
                                            account: analyticsSavings, category: nil)
        internalDestination.transferID = withdrawalID
        let internalRecap = PeriodRecap(period: analyticsPeriod, operations: [withdrawalSourceLeg, internalDestination],
                                        currency: .byn, rates: .fallback, hiddenCategories: [], now: closedAt)
        check(internalRecap.saved == 0 && internalRecap.largest == nil,
              "перевод между накоплениями в разных валютах не создаёт экономию или расход")
        let negative = PeriodRecap(period: analyticsPeriod, operations: [withdrawalSourceLeg, withdrawalDestinationLeg],
                                   currency: .byn, rates: .fallback, hiddenCategories: [], now: closedAt)
        check(negative.saved == -50 && negative.expenses == 0, "чистое снятие из накоплений")
        check(StorySequence.scenes(hasActivity: true, hasLargest: true) == [.cover, .income, .expenses, .largest, .savings, .share],
              "история с тратой идёт от обложки к экрану «Поделиться»")
        check(StorySequence.scenes(hasActivity: true, hasLargest: false) == [.cover, .income, .expenses, .savings, .share],
              "без расходов кадр крупнейшей траты пропускается")
        check(StorySequence.scenes(hasActivity: false, hasLargest: false) == [.cover, .empty, .share],
              "пустой период открывается тихим кадром")
        let mosaic = StoryMosaic.frames(for: [4, 2, 1])
        check(mosaic.count == 3 && mosaic.allSatisfy { rect in
            rect.minX >= -0.001 && rect.minY >= -0.001 && rect.maxX <= 1.001 && rect.maxY <= 1.001
                && rect.width > 0 && rect.height > 0
        }, "мозаика истории укладывается в лист")
        if let png = PeriodStoryPoster(recap: recap, scene: .income, masked: false, reveal: 1, layout: .card).pngData(scheme: .light),
           let rep = NSBitmapImageRep(data: png) {
            check(rep.pixelsWide == 1080 && rep.pixelsHigh == 1350, "постер истории 1080×1350")
        } else {
            check(false, "постер истории 1080×1350")
        }
        let yearNow = date(year: 2026, month: 12, day: 10)
        let yearDate = date(year: 2026, month: 6, day: 1)
        check(YearRecap.showsPlaque(scope: .year, selectedYear: yearDate, now: yearNow),
              "в декабре текущего года плашка итогов видна")
        check(!YearRecap.showsPlaque(scope: .year, selectedYear: yearDate, now: date(year: 2026, month: 11, day: 10)),
              "в ноябре плашки итогов года нет")
        check(!YearRecap.showsPlaque(scope: .year, selectedYear: date(year: 2025, month: 6, day: 1), now: yearNow),
              "в декабре плашки нет, если выбран прошлый год")
        check(!YearRecap.showsPlaque(scope: .month, selectedYear: yearDate, now: yearNow),
              "плашка итогов года не появляется вне годового среза")
        let yearLeisure = Category(name: "Досуг", kind: .expense, color: .pink, iconName: "film", isMandatory: false)
        let yearRoad = Category(name: "Дорога", kind: .expense, color: .orange, iconName: "car", isMandatory: false)
        let heavyDay = date(year: 2026, month: 3, day: 2)
        let lightDay = date(year: 2026, month: 4, day: 8)
        let smallDay = date(year: 2026, month: 6, day: 1)
        let tinyDay = date(year: 2026, month: 6, day: 3)
        let richDay = date(year: 2026, month: 5, day: 1)
        let quietIncomeDay = date(year: 2026, month: 5, day: 2)
        let yearTransfer = Operation(kind: .expense, amount: 9_000, currency: .byn, date: heavyDay,
                                     account: analyticsAccount, category: nil)
        yearTransfer.transferID = UUID()
        let yearSavingsIn = UUID()
        let yearSavingsSource = Operation(kind: .expense, amount: 40, currency: .byn,
                                          date: date(year: 2026, month: 7, day: 1),
                                          account: analyticsAccount, category: nil)
        yearSavingsSource.transferID = yearSavingsIn
        let yearSavingsDestination = Operation(kind: .income, amount: 1, currency: .eth,
                                               date: date(year: 2026, month: 7, day: 1),
                                               account: analyticsSavings, category: nil)
        yearSavingsDestination.transferID = yearSavingsIn
        let yearInvestments = Category(
            name: "инвестиции",
            kind: .expense,
            color: .sky,
            iconName: "chart.line.uptrend.xyaxis"
        )
        let yearInvestmentReturn = Category(
            name: StarterCategory.investments.storedName,
            kind: .income,
            color: .amber,
            iconName: "chart.line.uptrend.xyaxis",
            isSystem: true
        )
        let investDay = date(year: 2026, month: 8, day: 15)
        // The savings leg is categorized, and must still count once as savings.
        yearSavingsDestination.category = yearInvestments
        let yearOps = [
            Operation(kind: .expense, amount: 150, currency: .byn, date: heavyDay, account: analyticsAccount, category: analyticsFood),
            Operation(kind: .expense, amount: 80, currency: .byn, date: heavyDay, account: analyticsAccount, category: analyticsHousing),
            Operation(kind: .expense, amount: 40, currency: .byn, date: lightDay, account: analyticsAccount, category: analyticsFood),
            Operation(kind: .expense, amount: 10, currency: .byn, date: smallDay, account: analyticsAccount, category: yearLeisure),
            Operation(kind: .expense, amount: 5, currency: .byn, date: tinyDay, account: analyticsAccount, category: yearRoad),
            yearTransfer,
            Operation(kind: .income, amount: 700, currency: .byn, date: richDay, account: analyticsAccount, category: analyticsSalary),
            Operation(kind: .income, amount: 20, currency: .byn, date: quietIncomeDay, account: analyticsAccount, category: analyticsSalary),
            yearSavingsSource,
            yearSavingsDestination,
            Operation(kind: .expense, amount: 2_130, currency: .byn, date: investDay, account: analyticsAccount, category: yearInvestments),
            Operation(kind: .expense, amount: 50, currency: .byn, date: investDay, account: analyticsAccount, category: yearInvestments),
            Operation(kind: .income, amount: 80, currency: .byn, date: richDay, account: analyticsAccount, category: yearInvestmentReturn),
        ]
        let yearRecap = YearRecap(year: yearDate, operations: yearOps, currency: .byn, rates: .fallback,
                                  hiddenCategories: [], now: yearNow)
        check(yearRecap.categories.map(\.name) == ["Еда", "Жильё", "Досуг"]
                && yearRecap.categories.map(\.amount) == [Decimal(190), Decimal(80), Decimal(10)],
              "топ-3 категорий года не включает перевод и четвёртую категорию")
        check(yearRecap.heaviest.map { Calendar.current.isDate($0.date, inSameDayAs: heavyDay) } == true
                && yearRecap.heaviest?.amount == Decimal(230)
                && yearRecap.heaviest?.symbol == analyticsFood.iconName,
              "самый дорогой день — сумма реальных трат, со значком этой траты")
        check(yearRecap.largest?.amount == Decimal(150)
                && yearRecap.largest?.name == "Еда"
                && yearRecap.largest?.symbol == analyticsFood.iconName,
              "самая дорогая покупка — реальная трата, не инвестиция и не перевод")
        check(!yearRecap.categories.contains { $0.name == "инвестиции" || $0.name == yearInvestmentReturn.displayName },
              "категория инвестиций не входит в топ трат")
        check(yearRecap.richest.map { Calendar.current.isDate($0.date, inSameDayAs: richDay) } == true
                && yearRecap.richest?.amount == Decimal(700),
              "самый прибыльный день — поступления за день, без переводов и дохода от инвестиций")
        let euroYearRecap = YearRecap(year: yearDate, operations: yearOps, currency: .eur, rates: .fallback,
                                      hiddenCategories: [], now: yearNow)
        check(yearRecap.typical == Decimal(25)
                && yearRecap.saved == Decimal(2_140)
                && euroYearRecap.savedByCurrency == [.byn: Decimal(2_140)]
                && yearRecap.includesInvestments,
              "инвестиции увеличивают отложенное, перевод на накопительный счёт не двоится")
        let yearPage = AnalyticsEngine.snapshot(
            range: AnalyticsEngine.yearRange(containing: yearDate, now: yearNow),
            operations: yearOps,
            displayCurrency: .byn,
            rates: .fallback,
            now: yearNow
        )
        check(yearPage.expenses == 2_465 && yearPage.categories.contains { $0.name == "инвестиции" },
              "страница аналитики по-прежнему считает инвестиции расходом")
        check(YearSequence.scenes(for: yearRecap) == [.cover, .top, .heaviest, .largest, .richest, .typical, .saved, .share],
              "годовая история идёт от обложки к экрану «Поделиться»")
        let quietYear = YearRecap(year: yearDate, operations: [], currency: .byn, rates: .fallback,
                                  hiddenCategories: [], now: yearNow)
        check(YearSequence.scenes(for: quietYear).isEmpty, "пустой год не открывает историю")
        let spentOnly = YearRecap(year: yearDate, operations: Array(yearOps.prefix(5)), currency: .byn,
                                  rates: .fallback, hiddenCategories: [], now: yearNow)
        check(!YearSequence.scenes(for: spentOnly).contains(.saved)
                && !YearSequence.scenes(for: spentOnly).contains(.richest),
              "нулевые накопления и день без доходов не становятся кадрами")
        let sample = Decimal(string: "1234.5") ?? 0
        let parked = YearFigures.moneyGlyphs(amount: sample, progress: 0, currency: .byn)
        let arrived = YearFigures.moneyGlyphs(amount: sample, progress: 1, currency: .byn)
        let formatted = MoneyFormat.string(sample, currency: .byn)
        check(parked.count == arrived.count && parked.count == Array(formatted).count
                && zip(parked, arrived).allSatisfy { $0.isDigit == $1.isDigit && ($0.isDigit || $0.text == $1.text) }
                && arrived.filter(\.isDigit).map(\.text).joined() == formatted.filter(\.isNumber),
              "цифры годовой суммы стоят на своих местах")
        if let yearPNG = YearStoryPoster(recap: yearRecap, scene: .heaviest, masked: false, reveal: 1, layout: .card).pngData(scheme: .light),
           let yearRep = NSBitmapImageRep(data: yearPNG) {
            check(yearRep.pixelsWide == 1080 && yearRep.pixelsHigh == 1350, "постер года 1080×1350")
        } else {
            check(false, "постер года 1080×1350")
        }
        check(analytics.range.totalDays == 31 && analytics.range.elapsedDays == 28,
              "аналитика: период 31 день, прошло 28")
        check(analytics.savingsIn == 100 && analytics.savingsOut == 50,
              "аналитика: переводы в сбережения и обратно")
        check(analytics.expenses == 1_000 && analytics.income == 1_000,
              "аналитика: переводы не считаются расходом или доходом")
        check(analytics.expenses == 1_000 && analytics.income == 1_000 && analytics.mandatory == 600,
              "аналитика: расходы, доходы и обязательные")
        check(analytics.freeExpenses == 400 && analytics.remaining == 0,
              "аналитика: свободные расходы и остаток")
        check(analytics.categories.count == 2
                && analytics.categories.first?.amount == 600
                && analytics.categories.last?.amount == 400,
              "аналитика: категории сложены и отсортированы")
        check(analytics.previousFullTotal == 700 && analytics.comparisonTotal == 700,
              "аналитика: прошлый период для сравнения")
        check(analytics.currentCumulative[27] == 1_000
                && analytics.currentCumulative[28] == nil
                && analytics.previousCumulative.last == 700,
              "аналитика: накопительный график и прошлый итог")
        check(analytics.days.first(where: { $0.id == 6 })?.amount == 600
                && analytics.days.first(where: { $0.id == 18 })?.amount == 400,
              "аналитика: расходы по дням")
        check(analytics.days.first(where: { $0.id == 6 })?.operations.count == 1
                && analytics.days.first(where: { $0.id == 18 })?.operations.count == 1,
              "аналитика: операции привязаны к дням")
        check(analytics.days.filter { $0.amount > 0 }.map(\.level).max() == 4,
              "аналитика: верхний уровень тепловой карты")
        check(analytics.days.allSatisfy { day in
            day.groups.reduce(Decimal(0)) { $0 + $1.amount } == day.amount
              && day.groups.reduce(0) { $0 + $1.count } == day.operationCount
        }, "аналитика: группы дня сходятся с итогом и счётчиком")

        // Day groups: the popup shows one row per category, largest first, and
        // every row is the sum of its operations in the display currency.
        let groupingAccount = Account(
            name: "Группы",
            currency: .byn,
            initialAmount: 0,
            iconName: "creditcard.fill",
            color: .blue
        )
        let groupingFood = Category(
            name: "Продукты",
            kind: .expense,
            color: .green,
            iconName: "cart.fill"
        )
        let groupingTaxi = Category(
            name: "Такси",
            kind: .expense,
            color: .amber,
            iconName: "car.fill"
        )
        let groupingOps = [
            Operation(kind: .expense, amount: 30, currency: .byn,
                      date: date(year: 2026, month: 11, day: 5),
                      account: groupingAccount, category: groupingFood),
            Operation(kind: .expense, amount: 22.49, currency: .byn,
                      date: date(year: 2026, month: 11, day: 5),
                      account: groupingAccount, category: groupingFood),
            Operation(kind: .expense, amount: 15, currency: .byn,
                      date: date(year: 2026, month: 11, day: 5),
                      account: groupingAccount, category: groupingTaxi),
            Operation(kind: .expense, amount: 4, currency: .byn,
                      date: date(year: 2026, month: 11, day: 5),
                      account: groupingAccount, category: nil),
        ]
        let groupingSnapshot = AnalyticsEngine.snapshot(
            range: AnalyticsEngine.monthRange(containing: analyticsNow, now: analyticsNow),
            operations: groupingOps,
            displayCurrency: .byn,
            rates: .fallback,
            now: analyticsNow
        )
        let groupingDay = groupingSnapshot.days.first(where: { $0.id == 5 })
        check(groupingDay?.groups.count == 3,
              "аналитика: группы дня собираются по категориям")
        check(groupingDay?.groups.map(\.title) == [
            "Продукты", "Такси", String(localized: "common.uncategorized"),
        ], "аналитика: группы дня по убыванию суммы")
        check(groupingDay?.groups.first?.amount == 52.49
                && groupingDay?.groups.first?.count == 2
                && groupingDay?.groups.first?.sample.displayIcon == "cart.fill",
              "аналитика: сумма, счётчик и образец группы")
        check(groupingDay?.groups.reduce(Decimal(0)) { $0 + $1.amount } == groupingDay?.amount,
              "аналитика: группы дня равны итогу дня в копейку")

        // 5c. Day popup geometry. The card is 340 wide, so it must still clamp
        // inside the page on the edge columns, never cover its own cell, keep the
        // 8 pt gap and put the caret on the cell centre.
        let popupPage = CGSize(width: 980, height: 700)
        // The real heat grid: columns at 95.5 pt pitch from x = 279, rows from 369.
        let popupColumns: [CGFloat] = [24, 279, 374.5, 470, 565.5, 661.5, 757, 852.5, 890.5]
        let popupRows: [CGFloat] = [20, 60, 110, 160, 210, 260, 310, 360, 410, 460, 510, 560, 620]
        var placementIssues: [String] = []
        for column in popupColumns {
            for row in popupRows {
                let cell = CGRect(x: column, y: row, width: 89.5, height: 44)
                for height in [77.5, 141.5, 237.5, 309.5] {
                    let layout = AnalyticsPopupLayout.make(
                        cell: cell,
                        popupHeight: height,
                        pageSize: popupPage
                    )
                    let popup = CGRect(
                        x: layout.x,
                        y: layout.y,
                        width: AnalyticsPopupLayout.width,
                        height: height
                    )
                    if popup.minX < AnalyticsPopupLayout.pageInset - 0.01
                        || popup.maxX > popupPage.width - AnalyticsPopupLayout.pageInset + 0.01
                        || popup.minY < AnalyticsPopupLayout.pageInset - 0.01
                        || popup.maxY > popupPage.height - AnalyticsPopupLayout.pageInset + 0.01 {
                        placementIssues.append("page \(column),\(row) h\(height)")
                    }
                    if popup.intersects(cell) {
                        placementIssues.append("covers \(column),\(row) h\(height)")
                    }
                    if !layout.isClamped {
                        let gap = layout.side == .above
                            ? cell.minY - popup.maxY
                            : popup.minY - cell.maxY
                        if gap < AnalyticsPopupLayout.gap - 0.01 {
                            placementIssues.append("gap \(column),\(row) h\(height)")
                        }
                    }
                    if abs(layout.x + layout.caretX - cell.midX) > 0.5 {
                        placementIssues.append("caret \(column),\(row) h\(height)")
                    }
                }
            }
        }
        check(placementIssues.isEmpty,
              "аналитика: попап 340 влезает в страницу, не накрывает ячейку и смотрит в её центр \(placementIssues)")

        // The longest category in the store must fit the title's budget, and the
        // widest row (a ×N chip plus the biggest amount of the month) must fit the
        // fixed trailing block, so a chip can never squeeze the title again.
        AppFonts.register()
        let onestFont = NSFont(name: "Onest", size: AppStyle.Typography.callout.size)
        let longestTitle = "Покупки: одежда, техника"
        let longestTitleWidth = onestFont.map { font in
            (longestTitle as NSString).size(withAttributes: [
                .font: font,
                .kern: AppStyle.Typography.callout.tracking,
            ]).width
        } ?? .infinity
        check(longestTitleWidth <= AnalyticsPopupLayout.titleWidth,
              "аналитика: самый длинный заголовок попапа не обрезается "
              + "(\(longestTitleWidth) ≤ \(AnalyticsPopupLayout.titleWidth))")

        let widestAmount = MoneyFormat.string(-181.41, currency: .byn, sign: .always)
        let widestAmountWidth = onestFont.map { font in
            (widestAmount as NSString).size(withAttributes: [
                .font: font,
                .kern: AppStyle.Typography.metadataEmphasis.tracking,
            ]).width
        } ?? .infinity
        let chipWidth = onestFont.map { font in
            ("×2" as NSString).size(withAttributes: [
                .font: font,
                .kern: AppStyle.Typography.metadata.tracking,
            ]).width
        } ?? .infinity
        check(chipWidth + 6 + widestAmountWidth <= AnalyticsPopupLayout.trailingWidth,
              "аналитика: чип и самая широкая сумма влезают в правый блок "
              + "(\(chipWidth + 6 + widestAmountWidth) ≤ \(AnalyticsPopupLayout.trailingWidth))")
        check(AnalyticsFilter.available(in: (0, 0, 0)).isEmpty
                && AnalyticsFilter.available(in: (2, 2, 0)) == [.all, .mandatory]
                && AnalyticsFilter.available(in: (1, 0, 1)) == [.all, .free]
                && AnalyticsFilter.available(in: analytics.filterCounts) == AnalyticsFilter.allCases,
              "аналитика: видны только фильтры с расходами")
        check(AnalyticsFilter.mandatory.resolved(in: (1, 0, 1)) == .all
                && AnalyticsFilter.free.resolved(in: (1, 1, 0)) == .all
                && AnalyticsFilter.free.resolved(in: (0, 0, 0)) == .all
                && AnalyticsFilter.mandatory.resolved(in: analytics.filterCounts) == .mandatory,
              "аналитика: при исчезновении выбранного фильтра показываются все категории")
        check(analytics.filterCounts.all == 2
                && analytics.filterCounts.mandatory == 1
                && analytics.filterCounts.free == 1,
              "аналитика: счётчики фильтра")
        check(analytics.average > 35.7 && analytics.average < 35.8,
              "аналитика: средний расход в день")
        check(analytics.chartMax == 1_200, "аналитика: верхняя граница графика")
        // The median is taken over the days that had spending, so a month with
        // mostly empty days still answers "what does a typical day cost".
        check(analytics.spendingDayCount == 2 && analytics.medianSpendingDay == 500,
              "аналитика: медиана по двум дням с тратами (чётное число)")
        check(groupingSnapshot.spendingDayCount == 1
                && groupingSnapshot.medianSpendingDay == 71.49,
              "аналитика: медиана одного дня с тратами (нулевые дни не в счёт)")
        let hiddenAnalytics = AnalyticsEngine.snapshot(
            range: analyticsRange,
            operations: analyticsOps,
            displayCurrency: .byn,
            rates: .fallback,
            hiddenCategoryIDs: [analyticsHousing.id],
            now: analyticsNow
        )
        check(hiddenAnalytics.expenses == 400,
              "аналитика: скрытая категория исключена из всех итогов")
        // `now` must be pinned as well: the default is the wall clock, so this
        // check started failing on the day after the fixture's date.
        let analyticsMonth = AnalyticsEngine.monthRange(containing: analyticsNow, now: analyticsNow)
        check(analyticsMonth.totalDays == 30
                && analyticsMonth.elapsedDays == 11
                && analyticsMonth.previousTotalDays == 31,
              "аналитика: календарный месяц и его прошлый месяц")
        let analyticsYear = AnalyticsEngine.yearRange(
            containing: analyticsNow,
            now: analyticsNow
        )
        let analyticsYearSnapshot = AnalyticsEngine.snapshot(
            range: analyticsYear,
            operations: analyticsOps,
            displayCurrency: .byn,
            rates: .fallback,
            now: analyticsNow
        )
        check(analyticsYear.totalDays == 365 && analyticsYear.elapsedDays == 315,
              "аналитика: годовой период и прошедшие дни")
        check(analyticsYearSnapshot.expenses == 1_700
                && analyticsYearSnapshot.income == 1_000,
              "аналитика: годовые расходы и доходы")
        check(analyticsYearSnapshot.spendingDayCount == 4
                && analyticsYearSnapshot.medianSpendingDay == 450,
              "аналитика: медиана по четырём дням с тратами")

        // The pace card's mean/median switch is remembered between launches.
        let metricSuite = "montra.selftest.spendMetric"
        if let metricDefaults = UserDefaults(suiteName: metricSuite) {
            metricDefaults.removePersistentDomain(forName: metricSuite)
            let firstLaunch = SettingsStore(defaults: metricDefaults)
            check(firstLaunch.spendMetric == .average,
                  "аналитика: темп трат по среднему по умолчанию")
            firstLaunch.spendMetric = .median
            let nextLaunch = SettingsStore(defaults: metricDefaults)
            check(nextLaunch.spendMetric == .median,
                  "аналитика: выбранный способ расчёта темпа сохраняется")
            metricDefaults.removePersistentDomain(forName: metricSuite)
        } else {
            check(false, "доступны тестовые настройки способа расчёта")
        }

        // 6. Deleting a custom category moves its operations to "Other".
        let fallback = Category(name: "Прочее", kind: .expense, color: .graphite, iconName: "ellipsis.circle.fill", isSystem: true)
        context.insert(fallback)
        let custom = Category(name: "Кофе", kind: .expense, color: .orange, iconName: "cup.and.saucer.fill", isSystem: false)
        context.insert(custom)
        expense.category = custom
        try? context.save()
        CategoryRepository(context: context).delete(custom)
        check(expense.category?.name == "Прочее", "операции переходят в «Прочее» при удалении категории")

        // 7. Cross-currency totals.
        let table = ExchangeRates(
            bynPerUnit: [.byn: 1, .usd: 3, .eur: 3.6, .usdt: 3, .btc: 200_000, .eth: 9_000],
            date: nil,
            fetchedAt: nil,
            source: .nbrb
        )
        let usdAccount = Account(name: "USD", currency: .usd, initialAmount: 100, iconName: "creditcard.fill", color: .sky)
        context.insert(usdAccount)
        check(table.convert(100, from: .usd, to: .byn) == 300, "конвертация USD → BYN")
        check(table.convert(360, from: .byn, to: .eur) == 100, "конвертация BYN → EUR")
        check(table.convert(2, from: .eur, to: .usd) == 2.4, "конвертация EUR → USD")
        check(table.convert(50, from: .byn, to: .byn) == 50, "конвертация в ту же валюту")
        check(Finance.totalConverted([usdAccount], to: .byn, rates: table) == 300, "итог по всем счетам в BYN")
        check(Finance.totalConverted([usdAccount], to: .usd, rates: table) == 100, "итог по всем счетам в USD")
        check(MoneyFormat.string(0.0128, currency: .btc, compact: true) == (english ? "0.0128 ₿" : "0,0128 ₿"), "компактный BTC в сайдбаре")
        check(table.convert(1, from: .eth, to: .byn) == 9_000, "конвертация ETH → BYN")
        check(MoneyFormat.string(0.5, currency: .eth) == (english ? "0.50000000 Ξ" : "0,50000000 Ξ"), "ETH с восемью знаками")

        // 7b. A transfer is two linked legs, moves both balances, and is not
        // counted as ordinary income or expense.
        let transferID = TransferRepository(context: context).create(
            from: account,
            to: usdAccount,
            sent: 30,
            received: 10
        )
        let transferLegs = ((try? context.fetch(FetchDescriptor<Operation>())) ?? [])
            .filter { $0.transferID == transferID }
        check(transferLegs.count == 2, "перевод создаёт две связанные части")
        check(transferLegs.allSatisfy { $0.transferID == transferID }, "обе части ссылаются на один перевод")
        check(account.balance == 100 && usdAccount.balance == 110, "перевод меняет балансы обоих счетов")
        check(
            Finance.sumConverted(transferLegs, kind: .expense, to: .byn, rates: table) == 0
                && Finance.sumConverted(transferLegs, kind: .income, to: .byn, rates: table) == 0,
            "перевод не считается расходом или доходом"
        )
        let transferRequest = DeleteRequest.make(
            operations: transferLegs.filter { $0.kind == .expense },
            settings: settings,
            rates: RateStore(preview: table),
            context: context
        )
        check(transferRequest?.items.count == 2, "удаление одной части расширяется до всего перевода")

        // 7c. A subcategory keeps its parent, inherits mandatory status, and
        // survives its parent's deletion as a normal category.
        let parentCategory = Category(
            name: "Дом",
            kind: .expense,
            color: .blue,
            iconName: "house.fill",
            isMandatory: true,
            isSystem: false
        )
        context.insert(parentCategory)
        let childCategory = Category(
            name: "Ремонт",
            kind: .expense,
            color: .blue,
            iconName: "hammer.fill",
            isMandatory: false,
            isSystem: false
        )
        childCategory.parent = parentCategory
        context.insert(childCategory)
        let childOperation = Operation(
            kind: .expense,
            amount: 10,
            currency: .byn,
            date: .now,
            account: account,
            category: childCategory
        )
        context.insert(childOperation)
        try? context.save()
        check(childCategory.parent?.id == parentCategory.id, "подкатегория знает родителя")
        check(Finance.mandatoryExpenses([childOperation], currency: .byn) == 10, "подкатегория наследует обязательность")
        CategoryRepository(context: context).delete(parentCategory)
        check(childCategory.parent == nil, "подкатегория становится обычной при удалении родителя")

        // 7d. Operations group into day sections with friendly titles.
        let today = Calendar.current.startOfDay(for: .now)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        let todayOperation = Operation(
            kind: .expense,
            amount: 1,
            currency: .byn,
            date: today.addingTimeInterval(3600),
            account: account,
            category: food
        )
        let yesterdayOperation = Operation(
            kind: .expense,
            amount: 1,
            currency: .byn,
            date: yesterday.addingTimeInterval(3600),
            account: account,
            category: food
        )
        let daySections = OperationDaySection.sections(from: [yesterdayOperation, todayOperation])
        check(daySections.count == 2, "операции группируются по дням")
        check(daySections.map(\.title) == (english ? ["Today", "Yesterday"] : ["Сегодня", "Вчера"]),
              "сегодня и вчера подписаны")

        // 8. A newly added row is highlighted; a bulk change is not.
        let highlighter = NewRowHighlighter()
        let rowA = UUID()
        let rowB = UUID()
        highlighter.track([rowA])
        check(highlighter.highlighted.isEmpty, "первая отрисовка не подсвечивает старые строки")
        highlighter.track([rowA, rowB])
        check(highlighter.isNew(rowB), "новая строка получает подсветку")
        check(!highlighter.isNew(rowA), "старая строка остаётся спокойной")
        highlighter.track([rowA, rowB, UUID(), UUID(), UUID(), UUID()])
        check(highlighter.highlighted.count == 1, "массовая вставка не мигает")

        // 9. A clean install opens the welcome flow, and has no demo rows under it.
        let freshDefaults = UserDefaults(suiteName: "montra.selftest.fresh") ?? .standard
        freshDefaults.removePersistentDomain(forName: "montra.selftest.fresh")
        let freshSettings = SettingsStore(defaults: freshDefaults)
        check(!freshSettings.hasCompletedOnboarding, "знакомство не пройдено по умолчанию")

        // 9-0. A launch opens the welcome flow until it is actually finished: the
        // first account is a step inside onboarding, not a completion signal.
        // A store that predates onboarding still opens as before, exactly once.
        let launchSuite = "montra.selftest.onboarding.launch"
        UserDefaults(suiteName: launchSuite)?.removePersistentDomain(forName: launchSuite)
        let launchSettings = SettingsStore(defaults: UserDefaults(suiteName: launchSuite) ?? .standard)
        check(OnboardingLaunch.needsOnboarding(accountCount: 0, settings: launchSettings),
              "первый запуск открывает знакомство")
        check(!launchSettings.hasStartedOnboarding, "проверка iCloud не начинает создание книги")
        check(launchSettings.isAwaitingCloudImport, "пустой первый запуск ждёт книгу из iCloud")
        check(OnboardingLaunch.route(accountCount: 2, operationCount: 4, settings: launchSettings) == .cloud,
              "книга, приехавшая во время ожидания, открывает сводку")
        check(!launchSettings.hasCompletedOnboarding, "сводка не отмечается пройденной сама")
        launchSettings.beginFreshOnboarding()
        check(launchSettings.hasStartedOnboarding && !launchSettings.isAwaitingCloudImport,
              "первая книга заканчивает ожидание")
        check(OnboardingLaunch.needsOnboarding(accountCount: 1, settings: launchSettings),
              "после перезапуска знакомство возвращается даже со счётом")
        check(!launchSettings.hasCompletedOnboarding, "незавершённое знакомство не считается пройденным")
        check(
            OnboardingStep.afterWelcome(hasExistingAccount: true) == .categories
                && OnboardingStep.afterWelcome(hasExistingAccount: false) == .account,
            "прерванное знакомство не просит второй счёт"
        )
        launchSettings.hasCompletedOnboarding = true
        check(!OnboardingLaunch.needsOnboarding(accountCount: 0, settings: launchSettings),
              "пройденное знакомство не повторяется")

        let legacySuite = "montra.selftest.onboarding.legacy"
        UserDefaults(suiteName: legacySuite)?.removePersistentDomain(forName: legacySuite)
        let legacySettings = SettingsStore(defaults: UserDefaults(suiteName: legacySuite) ?? .standard)
        check(!OnboardingLaunch.needsOnboarding(accountCount: 3, settings: legacySettings),
              "хранилище до знакомства не получает первый запуск")
        check(legacySettings.hasCompletedOnboarding, "хранилище до знакомства считается пройденным")
        check(!legacySettings.isAwaitingCloudImport, "старое хранилище не ждёт iCloud")

        let operationLegacySuite = "montra.selftest.onboarding.operations"
        UserDefaults(suiteName: operationLegacySuite)?.removePersistentDomain(forName: operationLegacySuite)
        let operationLegacy = SettingsStore(defaults: UserDefaults(suiteName: operationLegacySuite) ?? .standard)
        check(!OnboardingLaunch.needsOnboarding(accountCount: 0, operationCount: 5, settings: operationLegacy),
              "операции без флага ожидания не получают первый запуск")
        check(operationLegacy.hasCompletedOnboarding, "операции без знакомства считаются пройденными")

        let freshContainer = ModelContainerFactory.make(inMemory: true)
        let freshContext = ModelContext(freshContainer)
        SeedData.bootstrap(context: freshContext, settings: freshSettings)
        let freshAccounts = (try? freshContext.fetchCount(FetchDescriptor<Account>())) ?? -1
        let freshCategories = (try? freshContext.fetchCount(FetchDescriptor<Category>())) ?? -1
        check(freshAccounts == 0, "на первом запуске нет демо-счетов")
        check(freshCategories >= 14, "bootstrap создаёт стандартные категории")

        let deferredContainer = ModelContainerFactory.make(inMemory: true)
        let deferredContext = ModelContext(deferredContainer)
        let deferSuite = "montra.selftest.defer"
        UserDefaults(suiteName: deferSuite)?.removePersistentDomain(forName: deferSuite)
        let deferredSettings = SettingsStore(defaults: UserDefaults(suiteName: deferSuite) ?? .standard)
        var seedDeferred = false
        CloudLedgerSummary.seedIfSettled(
            context: deferredContext,
            settings: deferredSettings,
            launchWasEmpty: true,
            awaitingCloudImport: true,
            importMayBePending: true,
            seedDeferred: &seedDeferred
        )
        let deferredCategories = (try? deferredContext.fetchCount(FetchDescriptor<Category>())) ?? -1
        check(seedDeferred && deferredCategories == 0, "пока импорт может прийти, стартовые категории не создаются")
        CloudLedgerSummary.seedIfSettled(
            context: deferredContext,
            settings: deferredSettings,
            launchWasEmpty: true,
            awaitingCloudImport: false,
            importMayBePending: false,
            seedDeferred: &seedDeferred
        )
        let settledCategories = (try? deferredContext.fetchCount(FetchDescriptor<Category>())) ?? -1
        check(!seedDeferred && settledCategories >= 14, "после импорта пустой книги категории создаются")

        let cloudUsd = Account(name: "Save", currency: .usd, initialAmount: 100,
                               iconName: "banknote.fill", color: .green, isSavings: true)
        let cloudEur = Account(name: "Trip", currency: .eur, initialAmount: 50,
                               iconName: "airplane", color: .blue, isSavings: true)
        let cloudCash = Account(name: "Cash", currency: .byn, initialAmount: 10,
                                iconName: "creditcard.fill", color: .graphite)
        let cloudRates = ExchangeRates.fallback
        check(CloudLedgerSummary.displayCurrency(for: [cloudUsd, cloudEur, cloudCash]) == .usd,
              "смешанные счета показывают валюту наибольшего баланса")
        let cloudSavings = CloudLedgerSummary.savingsTotal(
            accounts: [cloudUsd, cloudEur, cloudCash], currency: .usd, rates: cloudRates
        )
        let expectedSavings = 100 + (cloudRates.convert(50, from: .eur, to: .usd) ?? -1)
        check(cloudSavings == expectedSavings, "накопления складываются в одну валюту")
        check(CloudLedgerSummary.savingsTotal(accounts: [cloudCash], currency: .byn, rates: cloudRates) == nil,
              "без накопительных счетов отдельной суммы нет")
        let emptySavings = Account(name: "Empty", currency: .byn, initialAmount: 0,
                                   iconName: "banknote.fill", color: .green, isSavings: true)
        check(CloudLedgerSummary.savingsTotal(accounts: [emptySavings], currency: .byn, rates: cloudRates) == 0,
              "пустой накопительный счёт всё равно показывается")
        let cloudSpend = Operation(kind: .expense, amount: 20, currency: .usd, date: .now, account: cloudCash, category: nil)
        let cloudTransfer = Operation(kind: .expense, amount: 5, currency: .usd, date: .now, account: cloudCash, category: nil)
        cloudTransfer.transferID = UUID()
        let cloudIncome = Operation(kind: .income, amount: 80, currency: .usd, date: .now, account: cloudCash, category: nil)
        check(
            CloudLedgerSummary.lifetimeSpend(
                operations: [cloudSpend, cloudTransfer, cloudIncome], currency: .usd, rates: cloudRates
            ) == 20,
            "траты за всё время не включают переводы и доходы"
        )

        let orphanPlan = PlannedOperation(
            seriesID: UUID(),
            kind: .expense,
            amount: 1,
            currency: .byn,
            date: .now,
            frequency: .month,
            weekdays: [],
            seriesStart: .now,
            seriesEnd: .now,
            account: nil,
            category: nil
        )
        freshContext.insert(orphanPlan)
        try? freshContext.save()

        freshSettings.hasCompletedOnboarding = true
        SeedData.clearEverything(context: freshContext, settings: freshSettings)
        check(!freshSettings.hasCompletedOnboarding, "после удаления всех данных знакомство вернётся")
        check(freshSettings.hasStartedOnboarding, "удаление данных помечает знакомство начатым")
        let leftoverPlans = (try? freshContext.fetchCount(FetchDescriptor<PlannedOperation>())) ?? -1
        check(leftoverPlans == 0, "удаление всех данных убирает и планы")
        let leftoverCategories = (try? freshContext.fetchCount(FetchDescriptor<Category>())) ?? -1
        check(leftoverCategories == 0, "удаление всех данных очищает и категории")

        // 9a. The onboarding category step: skips fall back to "Other", picks
        // are created alongside it, and replaying never duplicates rows.
        let skippedContainer = ModelContainerFactory.make(inMemory: true)
        let skippedContext = ModelContext(skippedContainer)
        SeedData.createStarterCategories(context: skippedContext, selected: [])
        let skipped = (try? skippedContext.fetch(FetchDescriptor<Category>())) ?? []
        check(skipped.count == 2, "пропуск категорий создаёт две запасные")
        check(skipped.allSatisfy { $0.name == "Прочее" }, "запасные категории названы «Прочее»")

        let pickedContainer = ModelContainerFactory.make(inMemory: true)
        let pickedContext = ModelContext(pickedContainer)
        let picked = SeedData.expenseCategories.filter { $0.starter == .food || $0.starter == .transport }
        SeedData.createStarterCategories(context: pickedContext, selected: picked)
        SeedData.createStarterCategories(context: pickedContext, selected: picked)
        let pickedAll = (try? pickedContext.fetch(FetchDescriptor<Category>())) ?? []
        check(pickedAll.count == 4, "выбранные категории не дублируются при повторе")
        check(pickedAll.filter { $0.kind == .expense }.count == 3, "два выбора плюс «Прочее»")

        // 9a-2. The category step opens with exactly housing, food and salary
        // ticked — a first budget needs nothing else, and the rest is one tap away.
        check(
            SeedData.onboardingDefaults.map(\.starter) == [.housing, .food, .salary],
            "знакомство по умолчанию отмечает жильё, еду и зарплату"
        )

        // 9b. A savings flag is just a label: deposits and withdrawals behave
        // exactly like on a regular account.
        let savingsContainer = ModelContainerFactory.make(inMemory: true)
        let savingsContext = ModelContext(savingsContainer)
        let savingsRepository = AccountRepository(context: savingsContext)
        let piggy = savingsRepository.create(
            name: "Копилка", currency: .byn, initialAmount: 150,
            iconName: "building.columns.fill", color: .blue, isSavings: true
        )
        check(piggy.isSavings, "счёт создаётся накопительным")
        check(piggy.balance == 150, "флаг не меняет начальный баланс")

        _ = OperationRepository(context: savingsContext).create(
            kind: .expense, amount: 50, account: piggy, category: nil,
            date: .now, place: "", latitude: nil, longitude: nil, note: ""
        )
        check(piggy.balance == 100, "с накопительного можно списывать")

        _ = OperationRepository(context: savingsContext).create(
            kind: .income, amount: 20, account: piggy, category: nil,
            date: .now, place: "", latitude: nil, longitude: nil, note: ""
        )
        check(piggy.balance == 120, "накопительный можно пополнять")

        savingsRepository.update(
            piggy, name: "Копилка", initialAmount: 150,
            iconName: "building.columns.fill", color: .blue, isSavings: false,
            isHiddenFromOverview: false
        )
        check(!piggy.isSavings, "флаг снимается при редактировании")

        // 9b-2. Hiding from the Overview is a view setting, not a money rule: the
        // account keeps its balance and stays available to the sidebar and API.
        let vacation = savingsRepository.create(
            name: "Отпуск", currency: .usd, initialAmount: 300,
            iconName: "airplane", color: .green, isHiddenFromOverview: true
        )
        check(vacation.isHiddenFromOverview, "счёт создаётся скрытым из обзора")
        check(vacation.balance == 300, "скрытие не меняет баланс")

        savingsRepository.update(
            vacation, name: "Отпуск", initialAmount: 300,
            iconName: "airplane", color: .green, isSavings: false,
            isHiddenFromOverview: false
        )
        check(!vacation.isHiddenFromOverview, "скрытие снимается при редактировании")

        // 9b. Recurring plans: date clamping, weekdays, linking and deletion.
        var planCalendar = Calendar(identifier: .gregorian)
        planCalendar.timeZone = TimeZone(identifier: "Europe/Minsk")!
        let jan31 = planCalendar.date(from: DateComponents(year: 2026, month: 1, day: 31, hour: 10))!
        let apr30 = planCalendar.date(from: DateComponents(year: 2026, month: 4, day: 30, hour: 23))!
        let monthlyDates = PlanSchedule.dates(
            start: jan31,
            end: apr30,
            frequency: .month,
            weekdays: [],
            calendar: planCalendar
        )
        check(monthlyDates.count == 4, "месячный план даёт 4 платежа")
        check(planCalendar.component(.day, from: monthlyDates[1]) == 28, "31-е переносится на конец февраля")
        check(planCalendar.component(.day, from: monthlyDates[2]) == 31, "март возвращается к 31-му")

        let monday = planCalendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9))!
        let weekEnd = planCalendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23))!
        let weeklyDates = PlanSchedule.dates(
            start: monday,
            end: weekEnd,
            frequency: .week,
            weekdays: [2, 4],
            calendar: planCalendar
        )
        check(weeklyDates.count == 9, "недельный план учитывает выбранные дни")

        let balanceBeforePlans = account.balance
        let planRepository = PlanRepository(context: context)
        let madePlans = planRepository.create(
            kind: .expense,
            amount: 700,
            account: account,
            category: food,
            date: monday,
            place: "Арендодатель",
            note: "Аренда",
            frequency: .week,
            weekdays: [2, 4],
            end: weekEnd,
            saveImmediately: false
        )
        check(madePlans.count == 9 && Set(madePlans.map(\.seriesID)).count == 1, "серия планов создаётся одной цепочкой")
        check(account.balance == balanceBeforePlans, "планы не меняют баланс счёта")

        let planFact = OperationRepository(context: context).create(
            kind: .expense,
            amount: 700,
            account: account,
            category: food,
            date: monday,
            place: "Арендодатель",
            latitude: nil,
            longitude: nil,
            note: "Факт",
            saveImmediately: false
        )
        let reminderNow = monday
        func reminders(for plans: [PlannedOperation], after now: Date = reminderNow) -> [ReminderSchedule.Request] {
            ReminderSchedule.overdue(
                dueDates: plans.filter { !$0.isLinked }.map(\.date),
                time: "09:00", now: now, calendar: planCalendar
            )
        }
        let firstThree = Array(reminders(for: [madePlans[0]]).prefix(3))
        let expectedDays = [1, 4, 7].map { planCalendar.date(byAdding: .day, value: $0, to: monday)! }
        check(firstThree.map(\.date) == expectedDays, "напоминания о платеже на 1-й, 4-й и 7-й дни")
        check(reminders(for: [madePlans[0]], after: expectedDays[0]).first?.date == expectedDays[1],
              "прошедшее уведомление о платеже не возвращается")
        let matchedDates = ReminderSchedule.overdue(
            dueDates: [monday, monday], time: "09:00", now: monday, calendar: planCalendar
        )
        check(matchedDates.first?.kind == .overdue(count: 2) && Set(matchedDates.map(\.date)).count == matchedDates.count,
              "напоминания с одинаковым временем объединяются")
        check(!reminders(for: [madePlans[0]]).isEmpty, "отдельная операция не закрывает платёж")
        planRepository.link(madePlans[0], to: planFact)
        check(reminders(for: [madePlans[0]]).isEmpty, "привязка факта убирает напоминания")
        check(!reminders(for: [madePlans[1]]).isEmpty, "привязка оставляет следующее вхождение открытым")

        let recorded = OperationRepository(context: context).create(
            kind: .expense, amount: madePlans[1].amount, account: account, category: food,
            date: madePlans[1].date, place: "", latitude: nil, longitude: nil, note: "",
            saveImmediately: false
        )
        planRepository.link(madePlans[1], to: recorded)
        check(reminders(for: [madePlans[1]]).isEmpty && !reminders(for: [madePlans[2]]).isEmpty,
              "записанный из плана факт закрывает одно вхождение")

        let evening = ReminderSchedule.inactivity(operationDates: [], time: "20:00", now: monday, calendar: planCalendar)
        let nextEvening = ReminderSchedule.inactivity(
            operationDates: [planFact.date], time: "20:00", now: monday, calendar: planCalendar
        )
        check(evening?.date == monday.addingTimeInterval(11 * 3600), "пустой день планирует вечернее напоминание")
        check(nextEvening?.date == evening?.date.addingTimeInterval(24 * 3600),
              "операция за сегодня отменяет сегодняшнее вечернее напоминание")
        check(madePlans[0].isLinked, "план связывается с фактом")

        let yesterdayPlan = PlannedOperation(
            seriesID: UUID(),
            kind: .expense,
            amount: 1,
            currency: .byn,
            date: Calendar.current.date(byAdding: .day, value: -1, to: .now)!,
            frequency: .month,
            weekdays: [],
            seriesStart: .now,
            seriesEnd: .now,
            account: account,
            category: food
        )
        let tomorrowPlan = PlannedOperation(
            seriesID: UUID(),
            kind: .expense,
            amount: 1,
            currency: .byn,
            date: Calendar.current.date(byAdding: .day, value: 1, to: .now)!,
            frequency: .month,
            weekdays: [],
            seriesStart: .now,
            seriesEnd: .now,
            account: account,
            category: food
        )
        check(yesterdayPlan.isMissed && tomorrowPlan.isUpcoming, "пропущенный и будущий планы различаются")

        let single = try? planRepository.update(madePlans[2], series: false, changes: .init(amount: 760, note: "Разово"))
        check(single == 1 && madePlans[2].amount == 760 && madePlans[3].amount == 700, "изменён только один платёж")
        let batchCount = try? planRepository.update(madePlans[3], series: true, changes: .init(amount: 810))
        check(batchCount == 7 && madePlans.dropFirst(2).allSatisfy { $0.amount == 810 }
              && madePlans[2].note == "Разово" && madePlans[0].amount == 700 && recorded.amount == 700,
              "изменение серии сохраняет заметки и проведённые платежи")
        planRepository.delete(madePlans[2])
        check((try? context.fetch(FetchDescriptor<PlannedOperation>()))?.filter {
            $0.seriesID == madePlans[0].seriesID
        }.count == 8, "удаление одного платежа сохраняет остальные")
        planRepository.deleteSeries(madePlans[0])
        let remainingPlans = (try? context.fetch(FetchDescriptor<PlannedOperation>()))?
            .filter { $0.seriesID == madePlans[0].seriesID }.count ?? 0
        check(remainingPlans == 0, "вся серия планов удаляется")

        // Balance adjustments use actual account balances and retain signed history.
        do {
            let container = ModelContainerFactory.make(inMemory: true)
            let context = ModelContext(container)
            let account = Account(name: "Card", currency: .byn, initialAmount: 309, iconName: "creditcard", color: .blue)
            context.insert(account)
            try context.save()
            let repository = OperationRepository(context: context)
            let settings = SettingsStore(defaults: UserDefaults(suiteName: "montra.selftest.adjustment") ?? .standard)
            let environment = BackupService.Environment(rates: .fallback, integrationEnabled: false, integrationAllowsDelete: false)
            var legacy = try BackupService.capture(context: context, settings: settings, environment: environment)
            legacy.formatVersion = 3
            legacy.schemaVersion = 1
            let legacyData = try BackupCoding.encode(legacy)

            let decrease = try repository.saveAdjustment(account: account, actualBalance: 306, note: "Card reconciliation")
            check(account.balance == 306 && decrease.amount == -3 && decrease.kind == .adjustment
                    && decrease.category == nil, "корректировка 309 → 306 сохраняет −3 отдельной операцией")
            let increase = try repository.saveAdjustment(account: account, actualBalance: 308, note: "")
            check(account.balance == 308 && increase.amount == 2, "положительная корректировка увеличивает баланс")
            let analytics = AnalyticsEngine.snapshot(
                range: AnalyticsEngine.monthRange(containing: increase.date),
                operations: [decrease, increase], displayCurrency: .byn, rates: .fallback
            )
            check(Finance.sum([decrease, increase], kind: .expense, currency: .byn) == 3
                    && Finance.sum([decrease, increase], kind: .income, currency: .byn) == 2
                    && analytics.expenses == 3 && analytics.income == 2
                    && analytics.categories.first { $0.id == AnalyticsEngine.balanceAdjustmentCategoryID }?.amount == 3,
                  "знак корректировки определяет участие в отчётах")
            do {
                try repository.saveAdjustment(account: account, actualBalance: 308, note: "")
                check(false, "нулевая корректировка отклоняется")
            } catch OperationRepository.AdjustmentError.unchangedBalance {
                check(account.operations?.count == 2, "нулевая корректировка отклоняется")
            }
            check(OperationRepository.adjustmentDelta(account: account, actualBalance: Decimal(308_001) / 1_000) == nil,
                  "корректировка соблюдает точность валюты")
            do {
                try repository.saveAdjustment(account: account, actualBalance: 307, note: "", expectedDelta: -3)
                check(false, "изменившаяся разница требует подтверждения")
            } catch OperationRepository.AdjustmentError.balanceChanged {
                check(account.balance == 308, "изменившаяся разница требует подтверждения")
            }

            let edited = try repository.saveAdjustment(account: account, actualBalance: 305, note: "Edited", editing: decrease)
            check(edited.id == decrease.id && edited.amount == -6 && account.balance == 305,
                  "редактирование корректировки заменяет прежнюю разницу")
            decrease.adjustmentRequestFingerprint = String(repeating: "a", count: 64)
            try context.save()
            let archive = try BackupService.capture(context: context, settings: settings, environment: environment)
            let decoded = try BackupCoding.decode(BackupCoding.encode(archive))
            check(decoded.payload.operations.contains {
                $0.id == decrease.id && $0.kind == "adjustment"
                    && $0.adjustmentRequestFingerprint == decrease.adjustmentRequestFingerprint
            }, "копия хранит тип корректировки и ключ повторного запроса")

            let restoredContainer = ModelContainerFactory.make(inMemory: true)
            let restoredContext = ModelContext(restoredContainer)
            _ = try BackupService.restore(decoded, context: restoredContext, settings: settings)
            let restoredAccount = try restoredContext.fetch(FetchDescriptor<Account>()).first
            let restored = try restoredContext.fetch(FetchDescriptor<Operation>()).first { $0.id == decrease.id }
            check(restoredAccount?.balance == 305 && restored?.signedAmount == -6 && restored?.kind == .adjustment
                    && restored?.adjustmentRequestFingerprint == decrease.adjustmentRequestFingerprint,
                  "корректировка и баланс восстанавливаются из копии")
            _ = try BackupService.restore(BackupCoding.decode(legacyData), context: restoredContext, settings: settings)
            let legacyAccount = try restoredContext.fetch(FetchDescriptor<Account>()).first
            check(legacyAccount?.balance == 309 && (legacyAccount?.operations ?? []).isEmpty,
                  "копия формата 3 открывается с исходным балансом")

            repository.delete([decrease])
            check(account.balance == 311 && account.operations?.count == 1,
                  "удаление корректировки убирает её из баланса")
        } catch {
            check(false, "проверки корректировок выполнились: \(error)")
        }

        // 10. Backup: every record, the settings around it and the file format.
        let decimal: (String) -> Decimal = { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX"))! }
        let base = Date(timeIntervalSince1970: 1_760_000_000)

        let backupSuite = "montra.selftest.backup"
        UserDefaults(suiteName: backupSuite)?.removePersistentDomain(forName: backupSuite)
        let backupSettings = SettingsStore(defaults: UserDefaults(suiteName: backupSuite) ?? .standard)
        backupSettings.reminderSettings = .init(
            overdueEnabled: true, overdueTime: "08:15", inactivityEnabled: true, inactivityTime: "21:45"
        )
        backupSettings.appearance = .dark
        backupSettings.hideBalances = true
        backupSettings.primaryCurrency = .usd
        backupSettings.periodMode = .fixedDays
        backupSettings.fixedLengthDays = 14
        backupSettings.periodAnchor = base
        backupSettings.didSeedDemo = true
        backupSettings.hasCompletedOnboarding = true
        backupSettings.hasStartedOnboarding = true
        backupSettings.spendMetric = .median
        backupSettings.language = SettingsStore.InterfaceLanguage(rawValue: "en")

        let backupContainer = ModelContainerFactory.make(inMemory: true)
        let backupContext = ModelContext(backupContainer)

        let cash = Account(
            name: "Наличные", currency: .byn, initialAmount: decimal("420.50"),
            iconName: "banknote.fill", color: .green, sortIndex: 0
        )
        cash.createdAt = base
        let crypto = Account(
            name: "Крипто", currency: .btc, initialAmount: decimal("0.0128"),
            iconName: "💰", color: .amber,
            isSavings: true, isHiddenFromOverview: true, sortIndex: 1
        )
        crypto.createdAt = base
        backupContext.insert(cash)
        backupContext.insert(crypto)

        let home = Category(
            name: "Дом", kind: .expense, color: .blue, iconName: "house.fill",
            isMandatory: true, isSystem: false, sortIndex: 0
        )
        home.createdAt = base
        let repair = Category(
            name: "Ремонт", kind: .expense, color: .blue, iconName: "hammer.fill",
            isMandatory: false, isSystem: false, sortIndex: 1
        )
        repair.createdAt = base
        repair.parent = home
        let salaryCategory = Category(
            name: "Зарплата", kind: .income, color: .green, iconName: "banknote.fill",
            isMandatory: false, isSystem: true, sortIndex: 0
        )
        salaryCategory.createdAt = base
        backupContext.insert(home)
        backupContext.insert(repair)
        backupContext.insert(salaryCategory)

        let backupExpense = Operation(
            kind: .expense, amount: decimal("214.30"), currency: .byn,
            date: base.addingTimeInterval(-3600), place: "Green",
            latitude: 53.9, longitude: 27.5, note: "Продукты",
            account: cash, category: repair
        )
        backupExpense.createdAt = base
        let backupIncome = Operation(
            kind: .income, amount: 4200, currency: .byn,
            date: base.addingTimeInterval(-7200), place: "", note: "",
            account: cash, category: salaryCategory
        )
        backupIncome.createdAt = base.addingTimeInterval(1)
        backupContext.insert(backupExpense)
        backupContext.insert(backupIncome)

        let backupTransferID = UUID()
        let sent = Operation(
            kind: .expense, amount: 30, currency: .byn, date: base.addingTimeInterval(-1800),
            place: "", note: "→ Крипто", account: cash, category: nil
        )
        sent.transferID = backupTransferID
        sent.createdAt = base.addingTimeInterval(2)
        let received = Operation(
            kind: .income, amount: decimal("0.0001"), currency: .btc,
            date: base.addingTimeInterval(-1800), place: "", note: "← Наличные",
            account: crypto, category: nil
        )
        received.transferID = backupTransferID
        received.createdAt = base.addingTimeInterval(3)
        backupContext.insert(sent)
        backupContext.insert(received)

        let plan = PlannedOperation(
            seriesID: UUID(), kind: .expense, amount: 700, currency: .byn,
            date: base.addingTimeInterval(86_400), place: "Арендодатель",
            note: "Аренда", frequency: .week, weekdays: [2, 4],
            seriesStart: base, seriesEnd: base.addingTimeInterval(86_400 * 30),
            account: cash, category: home
        )
        plan.id = UUID()
        plan.createdAt = base
        plan.linkedOperationID = backupExpense.id
        // A mask that differs from the initializer's input proves the file's
        // stored mask is what comes back, not a re-derived one.
        plan.weekdayMask = PlanWeekday.mask(for: [1, 3, 5])
        backupContext.insert(plan)

        let manualPeriod = Period(
            start: base.addingTimeInterval(-86_400 * 10),
            end: base.addingTimeInterval(-1),
            isManual: true
        )
        manualPeriod.createdAt = base
        let autoPeriod = Period(
            start: base,
            end: base.addingTimeInterval(86_400 * 20),
            isManual: false
        )
        autoPeriod.createdAt = base
        backupContext.insert(manualPeriod)
        backupContext.insert(autoPeriod)
        try? backupContext.save()

        let backupRates = ExchangeRates(
            bynPerUnit: [.byn: 1, .usd: decimal("3.1234"), .btc: decimal("227000.5")],
            date: base, fetchedAt: base, source: .nbrb
        )
        let archive: MontraBackup
        do {
            archive = try BackupService.capture(
                context: backupContext,
                settings: backupSettings,
                environment: BackupService.Environment(
                    rates: backupRates,
                    integrationEnabled: true,
                    integrationAllowsDelete: false
                ),
                createdAt: base
            )
        } catch {
            check(false, "копия собирается: \(error.localizedDescription)")
            exit(1)
        }
        check(
            archive.format == BackupCoding.formatIdentifier
                && archive.formatVersion == BackupCoding.currentFormatVersion,
            "копия помечена собственным форматом"
        )
        check(
            archive.summary.accounts == 2 && archive.summary.categories == 3
                && archive.summary.operations == 4 && archive.summary.plans == 1
                && archive.summary.periods == 2,
            "в копию попадают все записи"
        )

        var backupData = Data()
        do {
            backupData = try BackupCoding.encode(archive)
            let decoded = try BackupCoding.decode(backupData)
            check(decoded.payload == archive.payload, "все данные переживают запись и чтение")
            check(
                decoded.payload.accounts.first { $0.currency == "btc" }?.initialAmount == "0.0128",
                "дробная сумма сохраняется точно"
            )
            let storedAmount = decoded.payload.operations.first { $0.id == backupExpense.id }?.amount
            check(
                storedAmount.flatMap { try? BackupDecimal.value($0) } == decimal("214.30"),
                "сумма операции хранится без потерь"
            )
            check(decoded.checksum == archive.checksum, "контрольная сумма сходится")

            // A copy written before the flag existed has no such key. It must
            // still decode and match its own checksum, or old files would be read
            // as corrupted.
            var oldPayload = decoded.payload
            oldPayload.settings.hasStartedOnboarding = nil
            oldPayload.settings.spendMetric = nil
            oldPayload.settings.language = nil
            oldPayload.settings.reminderSettings = nil
            var oldArchive = try BackupCoding.seal(oldPayload)
            oldArchive.formatVersion = 2
            let oldDecoded = try BackupCoding.decode(BackupCoding.encode(oldArchive))
            check(oldDecoded.payload.settings.hasStartedOnboarding == nil,
                  "старая копия без флага знакомства читается")
            check(oldDecoded.payload.settings.spendMetric == nil,
                  "старая копия без выбора темпа читается")
            check(oldDecoded.payload.settings.language == nil,
                  "старая копия без языка интерфейса читается")

            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("montra-selftest-\(UUID().uuidString).montra")
            try BackupService.write(archive, to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let fromDisk = try BackupService.read(from: url)
            check(fromDisk.payload == archive.payload, "файл копии читается с диска")
        } catch {
            check(false, "копия кодируется и читается: \(error.localizedDescription)")
        }

        let restoreSuite = "montra.selftest.restore"
        UserDefaults(suiteName: restoreSuite)?.removePersistentDomain(forName: restoreSuite)
        let restoredSettings = SettingsStore(defaults: UserDefaults(suiteName: restoreSuite) ?? .standard)
        restoredSettings.hasCompletedOnboarding = true
        let restoreContainer = ModelContainerFactory.make(inMemory: true)
        let restoreContext = ModelContext(restoreContainer)
        let stale = Account(
            name: "Старый", currency: .byn, initialAmount: 1,
            iconName: "banknote.fill", color: .green
        )
        restoreContext.insert(stale)
        try? restoreContext.save()

        do {
            let archiveToRestore = try BackupCoding.decode(backupData)
            let report = try BackupService.restore(
                archiveToRestore, context: restoreContext, settings: restoredSettings
            )
            check(report.summary == archive.summary, "отчёт о восстановлении совпадает с копией")

            let accounts = (try? restoreContext.fetch(FetchDescriptor<Account>())) ?? []
            check(
                accounts.count == 2 && !accounts.contains { $0.id == stale.id },
                "восстановление заменяет текущие счета"
            )
            check(
                accounts.first { $0.id == cash.id }?.balance == decimal("4376.20"),
                "баланс счёта восстановлен с переводами"
            )
            check(
                accounts.first { $0.id == crypto.id }?.balance == decimal("0.0129"),
                "дробный баланс восстановлен точно"
            )
            check(
                accounts.first { $0.id == crypto.id }?.isHiddenFromOverview == true,
                "флаг скрытия счёта восстановлен"
            )
            check(
                accounts.first { $0.id == crypto.id }?.iconName == "💰",
                "эмодзи-иконка счёта переживает копию"
            )

            let categories = (try? restoreContext.fetch(FetchDescriptor<Category>())) ?? []
            check(
                categories.first { $0.id == repair.id }?.parent?.id == home.id,
                "подкатегория восстановлена вместе с родителем"
            )
            check(
                categories.first { $0.id == salaryCategory.id }?.isSystem == true,
                "системная категория осталась системной"
            )

            let operations = (try? restoreContext.fetch(FetchDescriptor<Operation>())) ?? []
            let restoredExpense = operations.first { $0.id == backupExpense.id }
            check(operations.count == 4, "все операции восстановлены")
            check(restoredExpense?.amount == decimal("214.30"), "сумма операции восстановлена точно")
            check(
                restoredExpense?.category?.id == repair.id && restoredExpense?.place == "Green",
                "категория, место и детали операции восстановлены"
            )
            check(restoredExpense?.latitude == 53.9, "координаты операции восстановлены")
            check(
                operations.filter { $0.transferID == backupTransferID }.count == 2,
                "обе части перевода восстановлены"
            )

            let plans = (try? restoreContext.fetch(FetchDescriptor<PlannedOperation>())) ?? []
            check(plans.count == 1 && plans[0].weekdayMask == PlanWeekday.mask(for: [1, 3, 5]),
                  "плановый платёж и дни недели восстановлены")
            check(plans.first?.linkedOperationID == backupExpense.id, "связь плана с фактом восстановлена")

            let periods = (try? restoreContext.fetch(FetchDescriptor<Period>())) ?? []
            check(
                periods.contains { $0.id == manualPeriod.id && $0.isManual }
                    && periods.contains { $0.id == autoPeriod.id && !$0.isManual },
                "периоды восстановлены вместе с ручной правкой"
            )

            check(archive.payload.settings.reminderSettings == backupSettings.reminderSettings,
                  "копия содержит настройки напоминаний")
            check(restoredSettings.reminderSettings == backupSettings.reminderSettings,
                  "настройки напоминаний восстановлены из копии")
            check(restoredSettings.appearance == .dark && restoredSettings.hideBalances, "оформление и маска восстановлены")
            check(
                restoredSettings.primaryCurrency == .usd && restoredSettings.periodMode == .fixedDays
                    && restoredSettings.fixedLengthDays == 14 && restoredSettings.periodAnchor == base,
                "валюта и правило периодов восстановлены"
            )
            check(restoredSettings.hasCompletedOnboarding, "знакомство отмечено пройденным")
            check(restoredSettings.hasStartedOnboarding, "запущенное знакомство восстановлено")
            check(restoredSettings.spendMetric == .median,
                  "выбор среднего или медианы восстанавливается из копии")
            check(restoredSettings.language.rawValue == "en",
                  "язык интерфейса восстановлен")

            // An archive written before the setting existed carries no value.
            // Restoring it must leave the current choice alone rather than
            // silently falling back to the default.
            var legacyPayload = archive.payload
            legacyPayload.settings.reminderSettings = nil
            legacyPayload.settings.spendMetric = nil
            legacyPayload.settings.language = nil
            var legacyArchive = try BackupCoding.seal(legacyPayload)
            legacyArchive.formatVersion = 2
            _ = try BackupService.restore(
                legacyArchive, context: restoreContext, settings: restoredSettings
            )
            let restoredPeriods = try restoreContext.fetch(FetchDescriptor<Period>())
            if let closed = PeriodRecap.current(in: restoredPeriods, now: base.addingTimeInterval(-1)) {
                let recap = PeriodRecap(period: closed, operations: try restoreContext.fetch(FetchDescriptor<Operation>()),
                                        currency: .byn, rates: .fallback, hiddenCategories: [], now: base)
                check(recap.largest?.amount == decimal("214.30") && recap.income == 4200,
                      "история восстанавливается из старой копии с ручными границами")
            } else { check(false, "закрытый период восстановлен") }
            check(restoredSettings.reminderSettings == .init(), "старая копия выключает напоминания")
            check(restoredSettings.spendMetric == .median,
                  "старая копия без поля не сбрасывает выбранный темп")
            check(restoredSettings.language.rawValue == "en",
                  "старая копия без языка не сбрасывает выбранный язык")
            check(report.rates?.rate(for: .usd) == decimal("3.1234"), "курсы из копии доступны для установки")
            check(
                report.integration?.enabled == true && report.integration?.allowDelete == false,
                "настройки локального API восстановлены"
            )
        } catch {
            check(false, "копия восстанавливается: \(error.localizedDescription)")
        }

        // A file whose data was edited after it was written no longer matches its
        // checksum, and a file with a broken reference is rejected before any
        // current record is deleted.
        do {
            if var root = try JSONSerialization.jsonObject(with: backupData) as? [String: Any],
               var payload = root["payload"] as? [String: Any],
               var accounts = payload["accounts"] as? [[String: Any]],
               !accounts.isEmpty {
                accounts[0]["initialAmount"] = "999999"
                payload["accounts"] = accounts
                root["payload"] = payload
                let tampered = try JSONSerialization.data(withJSONObject: root)
                do {
                    _ = try BackupCoding.decode(tampered)
                    check(false, "изменённая сумма отклоняется")
                } catch {
                    check(true, "изменённая сумма отклоняется")
                }
            } else {
                check(false, "файл копии разбирается как JSON")
            }
        } catch {
            check(false, "файл копии разбирается как JSON")
        }

        do {
            _ = try BackupCoding.decode(Data("not a backup".utf8))
            check(false, "посторонний файл отклоняется")
        } catch {
            check(true, "посторонний файл отклоняется")
        }

        do {
            var brokenPayload = archive.payload
            brokenPayload.operations[0].accountID = UUID()
            let broken = try BackupCoding.seal(brokenPayload)

            let guardSuite = "montra.selftest.backup.guard"
            UserDefaults(suiteName: guardSuite)?.removePersistentDomain(forName: guardSuite)
            let guardSettings = SettingsStore(defaults: UserDefaults(suiteName: guardSuite) ?? .standard)
            let guardContainer = ModelContainerFactory.make(inMemory: true)
            let guardContext = ModelContext(guardContainer)
            let keeper = Account(
                name: "Цел", currency: .byn, initialAmount: 7,
                iconName: "banknote.fill", color: .green
            )
            guardContext.insert(keeper)
            try? guardContext.save()

            var rejected = false
            do {
                _ = try BackupService.restore(broken, context: guardContext, settings: guardSettings)
            } catch {
                rejected = true
            }
            let kept = (try? guardContext.fetch(FetchDescriptor<Account>())) ?? []
            check(
                rejected && kept.contains { $0.id == keeper.id },
                "битая ссылка в копии не стирает текущие данные"
            )
        } catch {
            check(false, "битая ссылка в копии не стирает текущие данные: \(error.localizedDescription)")
        }

        // 11. Formatting and plurals.
        check(food.displayName == (english ? "Food" : "Еда"), "старая системная категория отображается на языке приложения")
        check(MoneyFormat.number(1234.56, grouping: false) == (english ? "1234.56" : "1234,56"),
              "автозаполнение суммы перевода без разделителя тысяч")
        check(MoneyFormat.string(1234.56, currency: .byn) == (english ? "1,234.56 Br" : "1\u{202F}234,56 Br"), "локальный формат BYN")
        check(Finance.operationsCountText(1) == (english ? "1 transaction" : "1 операция"), "склонение: 1 операция")
        check(Finance.operationsCountText(3) == (english ? "3 transactions" : "3 операции"), "склонение: 3 операции")
        check(Finance.operationsCountText(11) == (english ? "11 transactions" : "11 операций"), "склонение: 11 операций")
        check(Finance.accountsCountText(2) == (english ? "2 accounts" : "2 счёта"), "склонение: 2 счёта")

        // Spotlight uses the same ledger for its actions and its balance cards.
        do {
            freshSettings.hasCompletedOnboarding = true
            freshSettings.primaryCurrency = .byn
            let spotlightRates = RateStore(preview: table)
            let ledger = SpotlightLedger(context: freshContext, settings: freshSettings, rates: spotlightRates)
            try ledger.createAccount(name: " Карта Spotlight ", currency: .byn, initialAmount: 100)
            try ledger.createAccount(name: "Доллары Spotlight", currency: .usd, initialAmount: 10)
            try ledger.createCategory(name: "Транспорт Spotlight", kind: .expense, isMandatory: true)
            try ledger.createCategory(name: "Доход Spotlight", kind: .income, isMandatory: false)
            let accounts = try ledger.accounts()
            let categories = try ledger.categories()
            let card = accounts.first { $0.name == "Карта Spotlight" }!
            let dollars = accounts.first { $0.name == "Доллары Spotlight" }!
            let transport = categories.first { $0.name == "Транспорт Spotlight" }!
            let earnings = categories.first { $0.name == "Доход Spotlight" }!

            try ledger.createSubcategory(name: "Такси Spotlight", parentID: transport.id)
            let taxi = try ledger.categories().first { $0.name == "Такси Spotlight" }!
            check(taxi.parent?.id == transport.id && taxi.kind == .expense, "Spotlight сохраняет подкатегорию")
            try ledger.createOperation(kind: .expense, amount: SpotlightLedger.parseAmount("12,50"),
                                       accountID: card.id, categoryID: taxi.id)
            try ledger.createOperation(kind: .income, amount: 5, accountID: dollars.id, categoryID: earnings.id)

            do {
                try ledger.transfer(from: card.id, to: dollars.id, sent: 30, received: nil)
                check(false, "Spotlight требует сумму зачисления в другой валюте")
            } catch SpotlightLedgerError.receivedRequired {
                check(card.balance == 87.5 && dollars.balance == 15, "неполный перевод не меняет счета")
            }
            try ledger.transfer(from: card.id, to: dollars.id, sent: 30, received: 10)

            let saved = SpotlightLedger(context: ModelContext(freshContainer), settings: freshSettings, rates: spotlightRates)
            check(try saved.balance(id: card.id).amount == (english ? "57.50 Br" : "57,50 Br"), "Spotlight читает сохранённый баланс")
            let overview = try saved.overview(currency: nil)
            check(overview.total == (english ? "132.50 Br" : "132,50 Br") && overview.accounts.count == 2, "Spotlight показывает итог и все счета")
            check(try saved.overview(currency: .usdc).missingCurrencies == ["BYN", "USD"],
                  "Spotlight отмечает неполный итог")
            freshSettings.hideBalances = true
            check(try saved.balance(id: card.id).amount == freshSettings.money(0, currency: .byn),
                  "Spotlight скрывает баланс по настройке Montra")

        } catch {
            check(false, "Spotlight: \(error.localizedDescription)")
        }

        // 12. Touch Bar: the strip fits the app area and lists every account.
        check(TouchBarLayout.stripWidth(accountCount: 3, available: 373) == 366,
              "полоса счетов занимает три ячейки, когда они влезают")
        check(TouchBarLayout.stripWidth(accountCount: 8, available: 373) == 366,
              "полоса счетов не растёт больше трёх ячеек")
        check(TouchBarLayout.stripWidth(accountCount: 3, available: 240) == 240,
              "полоса счетов ужимается до оставшегося места")
        check(TouchBarLayout.stripWidth(accountCount: 1, available: 373) == TouchBarLayout.accountWidth,
              "один счёт не растягивает полосу")

        let card = MontraTouchBarController.Account(
            id: UUID(), name: "Карта", iconName: "creditcard.fill", isSavings: false
        )
        let savingsAccount = MontraTouchBarController.Account(
            id: UUID(), name: "Копилка", iconName: "banknote.fill", isSavings: true
        )
        let exchange = MontraTouchBarController.Account(
            id: UUID(), name: "Биржа", iconName: "bitcoinsign.circle.fill", isSavings: true
        )
        let touchBar = MontraTouchBarController()
        touchBar.update(accounts: [savingsAccount, card, exchange], route: .overview, isEnabled: true, actions: .init())
        let bar = touchBar.bar
        check(bar.defaultItemIdentifiers == [
            NSTouchBarItem.Identifier("montra.touchbar.overview"),
            NSTouchBarItem.Identifier("montra.touchbar.analytics"),
            MontraTouchBarController.accountsIdentifier,
            NSTouchBarItem.Identifier("montra.touchbar.newOperation"),
        ], "тачбар: дорожки, полоса счетов и новая операция")
        let strip = bar.item(forIdentifier: MontraTouchBarController.accountsIdentifier)?.view as? NSScrubber
        check(strip?.numberOfItems == 3, "полоса тачбара показывает обычный и накопительные счета")
        check(touchBar.accounts.map(\.name) == ["Карта", "Копилка", "Биржа"],
              "накопительные счета идут после обычных")
        touchBar.update(accounts: [savingsAccount, card, exchange], route: .account(exchange.id), isEnabled: true, actions: .init())
        check(strip?.selectedIndex == 2, "открытый счёт подсвечен в полосе тачбара")
        touchBar.update(accounts: [], route: .overview, isEnabled: false, actions: .init())
        check(!bar.defaultItemIdentifiers.contains(MontraTouchBarController.accountsIdentifier),
              "без счетов полоса тачбара не занимает место")

        // 13. iCloud presents one honest state and never wakes the network.
        // Every case, plus the `nil` state that means "the first check is still
        // running", goes through the same presentation, so the sidebar, the
        // Settings row and the sheet cannot invent their own words.
        let syncCases: [(name: String, state: CloudSyncState?, connected: Bool, attention: Bool)] = [
            ("nil", nil, false, false),
            ("notConfigured", .notConfigured, false, true),
            ("noAccount", .noAccount, false, true),
            ("restricted", .restricted, false, true),
            ("unknown", .unknown, false, false),
            ("active", .active(lastPull: nil), true, false),
            ("active+date", .active(lastPull: date(year: 2026, month: 11, day: 13)), true, false),
            ("failed", .failed("boom"), false, true),
        ]
        let syncAppearances = syncCases.map { ($0.name, SyncService.appearance(for: $0.state)) }
        check(syncAppearances.allSatisfy {
            !$0.1.symbol.isEmpty && !$0.1.badge.isEmpty
                && !$0.1.sentence.isEmpty && !$0.1.compact.isEmpty
        }, "у каждого состояния iCloud есть символ, бейдж и два текста")
        check(syncAppearances.allSatisfy {
            NSImage(systemSymbolName: $0.1.symbol, accessibilityDescription: nil) != nil
        }, "иконки состояний iCloud доступны")
        check(syncAppearances.allSatisfy { $0.1.action == nil || $0.1.action?.isEmpty == false },
              "действие состояния либо есть, либо его нет")
        check(syncAppearances.filter { $0.1.action != nil }.map(\.0)
                == ["noAccount", "restricted", "unknown", "failed"],
              "действие предлагается только для исправимых состояний")

        check(syncCases.map { $0.state?.isConnected ?? false } == syncCases.map(\.connected),
              "isConnected верен в каждом состоянии iCloud")
        check(syncCases.filter { $0.state?.isConnected ?? false }.map(\.name)
                == ["active", "active+date"],
              "подключённым считается только active")
        check(syncCases.map { SyncService.appearance(for: $0.state).needsAttention }
                == syncCases.map(\.attention),
              "needsAttention верен в каждом состоянии iCloud")
        check(syncAppearances.allSatisfy { ($0.1.tone == .safe) == ($0.0 == "active" || $0.0 == "active+date") },
              "зелёный тон бывает только у подключённого iCloud")
        check(!CloudSyncState.notConfigured.isConnected
              && !CloudSyncState.noAccount.isConnected
              && !CloudSyncState.restricted.isConnected
              && !CloudSyncState.unknown.isConnected
              && !CloudSyncState.failed("boom").isConnected,
              "остальные состояния не выдают себя за подключённые")

        // The compact form is the row under the sidebar list, so it must stay
        // one short line. 20 characters is what the 172 pt card fits at 12 pt
        // Onest before it wraps; measured when the row was introduced.
        let sidebarLabelBudget = 20
        check(syncAppearances.allSatisfy {
            $0.1.compact.count < 30 && !$0.1.compact.contains("\n") && $0.1.compact.count <= sidebarLabelBudget
        }, "короткая подпись iCloud влезает в строку сайдбара")
        check(SyncService.appearance(for: .active(lastPull: nil)).compact
                != SyncService.appearance(for: .active(lastPull: .now)).compact,
              "подпись со временем отличается от подписи без него")

        // Language is a per-device preference. Persistence stays in a suite so
        // the check cannot change the language this Mac will use next launch.
        // The catalog check asks the bundle for one language at a time: that is
        // the same choice the next launch makes from AppleLanguages.
        let appleLanguagesBefore = UserDefaults.standard.stringArray(forKey: AppLocalization.appleLanguagesKey)
        let languageSuite = "montra.selftest.language"
        UserDefaults(suiteName: languageSuite)?.removePersistentDomain(forName: languageSuite)
        if let languageDefaults = UserDefaults(suiteName: languageSuite), languageDefaults !== UserDefaults.standard {
            let languageSettings = SettingsStore(defaults: languageDefaults)
            func pinnedLanguages() -> [String]? {
                languageDefaults.persistentDomain(forName: languageSuite)?[AppLocalization.appleLanguagesKey] as? [String]
            }
            check(languageSettings.language == .system, "язык по умолчанию — как в системе")
            check(pinnedLanguages() == nil, "системный язык не пишет переопределение")
            languageSettings.language = SettingsStore.InterfaceLanguage(rawValue: "en")
            let reloadedLanguage = SettingsStore(defaults: languageDefaults)
            check(reloadedLanguage.language.rawValue == "en", "выбранный язык сохраняется")
            AppLocalization.writeOverride(for: "en", defaults: languageDefaults)
            check(pinnedLanguages() == ["en"], "английский выбор задаёт каталог en на следующий запуск")
            AppLocalization.writeOverride(for: "ru", defaults: languageDefaults)
            check(pinnedLanguages() == ["ru"], "русский выбор задаёт каталог ru на следующий запуск")
            AppLocalization.writeOverride(for: "system", defaults: languageDefaults)
            check(pinnedLanguages() == nil, "системный выбор убирает переопределение языка")
        } else {
            check(false, "язык по умолчанию — как в системе")
            check(false, "системный язык не пишет переопределение")
            check(false, "выбранный язык сохраняется")
            check(false, "английский выбор задаёт каталог en на следующий запуск")
            check(false, "русский выбор задаёт каталог ru на следующий запуск")
            check(false, "системный выбор убирает переопределение языка")
        }
        check(UserDefaults.standard.stringArray(forKey: AppLocalization.appleLanguagesKey) == appleLanguagesBefore,
              "проверка языка не меняет язык этого Mac")
        check(AppLocalization.shippedLanguageCodes.contains("ru")
              && AppLocalization.shippedLanguageCodes.contains("en")
              && !AppLocalization.shippedLanguageCodes.contains("Base"),
              "переключатель предлагает каталоги ru и en")
        check(AppLocalization.catalogCode(for: "en") == "en" && AppLocalization.catalogCode(for: "ru") == "ru",
              "явный язык указывает на свой каталог")
        check(AppLocalization.shippedLanguageCodes.contains(AppLocalization.catalogCode(for: "system")),
              "системный язык сводится к каталогу приложения")
        check(SettingsStore.InterfaceLanguage.options.map(\.rawValue) == ["system"] + AppLocalization.shippedLanguageCodes,
              "в списке сначала система, затем каталоги сборки")

        func selectedCatalog(_ language: String, _ key: String) -> String {
            if #available(macOS 15.4, *) {
                return Bundle.main.localizedString(
                    forKey: key,
                    value: key,
                    table: nil,
                    localizations: [Locale.Language(identifier: language)]
                )
            }
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
                  let bundle = Bundle(path: path),
                  let url = bundle.url(forResource: "Localizable", withExtension: "strings"),
                  let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            else { return key }
            return plist[key] ?? key
        }
        check(selectedCatalog(AppLocalization.catalogCode(for: "en"), "navigation.settings") == "Settings",
              "выбор en читает английский каталог")
        check(selectedCatalog(AppLocalization.catalogCode(for: "ru"), "navigation.settings") == "Настройки",
              "выбор ru читает русский каталог")

        // Both shipped catalogs must carry every iCloud string, and the English
        // one must actually be English: the source language is Russian.
        func catalog(_ language: String) -> [String: String]? {
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
                  let bundle = Bundle(path: path),
                  let url = bundle.url(forResource: "Localizable", withExtension: "strings"),
                  let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
            else { return nil }
            return plist as? [String: String]
        }
        func hasCyrillic(_ text: String) -> Bool {
            text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        }
        let englishCatalog = catalog("en")
        let russianCatalog = catalog("ru")
        check(englishCatalog != nil && russianCatalog != nil, "каталоги en и ru читаются")
        let iCloudKeys = (englishCatalog ?? [:]).keys.filter { $0.hasPrefix("sync.") }
        check(!iCloudKeys.isEmpty && iCloudKeys.allSatisfy { russianCatalog?[$0]?.isEmpty == false },
              "каждый ключ sync.* переведён на ru")
        check(iCloudKeys.allSatisfy { (englishCatalog?[$0] ?? "").count > 0 },
              "каждый ключ sync.* переведён на en")
        check(iCloudKeys.allSatisfy { !hasCyrillic(englishCatalog?[$0] ?? "") },
              "английские строки iCloud не содержат русского текста")

        // The sidebar clock is the last successful import, not the newest
        // transaction. An empty pull still moves it. A failed pull does not.
        // An in-memory run must not write this Mac's defaults.
        let syncContainer = ModelContainerFactory.make(inMemory: true)
        let pullKey = SyncService.lastSuccessfulImportDefaultsKey
        let pullBefore = UserDefaults.standard.object(forKey: pullKey) as? Date

        // An in-memory store must keep the whole service dormant: no timer, no
        // CKContainer request, no status claim.
        let offlineSync = SyncService.shared
        if !SyncService.supportsCloudKit {
            offlineSync.start(container: syncContainer, inMemory: false)
            offlineSync.refresh()
            offlineSync.requestSync(userInitiated: true)
            check(offlineSync.state == .notConfigured && !offlineSync.importMayBePending
                  && !offlineSync.isRequestingSync, "без прав CloudKit запуск и обновление остаются локальными")
        }
        offlineSync.start(container: syncContainer, inMemory: true)
        check(offlineSync.state == .notConfigured && !offlineSync.isConnected,
              "в памяти iCloud выключен")
        check(!offlineSync.importMayBePending && !offlineSync.importDidFinish,
              "в памяти первый импорт не ожидается")
        offlineSync.noteImportFinished()
        check(offlineSync.importDidFinish && !offlineSync.importMayBePending,
              "завершённый импорт больше не ожидается")
        check(offlineSync.lastSuccessfulPull == nil,
              "простое завершение импорта не считает подтягивание успешным")
        let failedPull = date(year: 2026, month: 12, day: 9)
        offlineSync.noteImportFinished(succeeded: false, at: failedPull)
        check(offlineSync.lastSuccessfulPull == nil,
              "неуспешный импорт не ставит время подтягивания")
        let firstPull = failedPull.addingTimeInterval(60)
        offlineSync.noteImportFinished(succeeded: true, at: firstPull)
        check(offlineSync.lastSuccessfulPull == firstPull,
              "успешный импорт запоминает время окончания")
        let emptyPull = firstPull.addingTimeInterval(120)
        offlineSync.noteImportFinished(succeeded: true, at: emptyPull)
        check(offlineSync.lastSuccessfulPull == emptyPull,
              "пустой успешный импорт всё равно двигает время")
        offlineSync.noteImportFinished(succeeded: false, at: emptyPull.addingTimeInterval(30))
        check(offlineSync.lastSuccessfulPull == emptyPull,
              "ошибка после успеха оставляет прежнее время")
        check(UserDefaults.standard.object(forKey: pullKey) as? Date == pullBefore,
              "прогон в памяти не записывает время подтягивания")
        check(SyncService.appearance(for: offlineSync.state).needsAttention,
              "выключенный в памяти iCloud не выглядит подключённым")
        offlineSync.refresh()
        check(offlineSync.state == .notConfigured,
              "refresh в памяти не трогает сеть и не меняет состояние")
        offlineSync.flush()
        check(offlineSync.state == .notConfigured, "flush в памяти ничего не включает")
        offlineSync.requestSync(userInitiated: true)
        check(!offlineSync.isRequestingSync && offlineSync.state == .notConfigured,
              "запрос синхронизации в памяти ничего не включает")
        offlineSync.stop()
        offlineSync.requestSync(userInitiated: true)
        check(!offlineSync.isRequestingSync, "запрос синхронизации после stop молчит")
        offlineSync.stop()
        check(offlineSync.state == .notConfigured && !offlineSync.isConnected,
              "stop переводит iCloud в честное «выключено»")
        check(!offlineSync.importDidFinish && !offlineSync.importMayBePending
                && offlineSync.lastSuccessfulPull == nil,
              "stop забывает состояние импорта")

        let inMemoryConfiguration = ModelContainerFactory.make(inMemory: true).configurations
        check(inMemoryConfiguration.allSatisfy { $0.isStoredInMemoryOnly },
              "контейнер самотеста целиком в памяти")
        check(inMemoryConfiguration.allSatisfy { $0.cloudKitContainerIdentifier == nil },
              "у контейнера в памяти нет идентификатора CloudKit")

        // CloudKit refuses a schema with a missing inverse, a `.deny` rule or a
        // unique constraint, so the mirroring build would fail to open at all.
        let syncEntities = ModelContainerFactory.schema.entities
        let syncRelationships = syncEntities.flatMap { $0.relationships }
        check(syncRelationships.count >= 8, "схема объявляет связи всех моделей")
        check(syncRelationships.allSatisfy { $0.inverseName != nil },
              "у каждой связи есть обратная")
        check(syncRelationships.allSatisfy { $0.deleteRule != .deny },
              "ни одна связь не запрещает удаление")
        check(syncEntities.allSatisfy { $0.uniquenessConstraints.isEmpty },
              "в схеме нет уникальных ограничений")
        check(syncEntities.allSatisfy { entity in entity.attributes.allSatisfy { !$0.isUnique } },
              "у полей нет уникальных атрибутов")
        check(syncEntities.count == 5, "в схеме пять моделей книги")

        // A second Mac seeds its own starter rows before CloudKit delivers the
        // ledger, so the same category arrives twice with different identities.
        let reconcileContainer = ModelContainerFactory.make(inMemory: true)
        let reconcileContext = reconcileContainer.mainContext
        let firstCategory = Category(name: "food", kind: .expense, color: .green,
                                      iconName: "cart.fill", isSystem: true)
        let secondCategory = Category(name: "food", kind: .expense, color: .green,
                                      iconName: "cart.fill", isSystem: true)
        reconcileContext.insert(firstCategory)
        secondCategory.createdAt = firstCategory.createdAt.addingTimeInterval(60)
        reconcileContext.insert(secondCategory)

        let userCategoryA = Category(name: "food", kind: .expense, color: .red,
                                      iconName: "tag.fill", isSystem: false)
        let userCategoryB = Category(name: "food", kind: .expense, color: .red,
                                      iconName: "tag.fill", isSystem: false)
        reconcileContext.insert(userCategoryA)
        reconcileContext.insert(userCategoryB)

        let reconcileAccount = Account(name: "Cash", currency: .byn, initialAmount: 0,
                                        iconName: "creditcard.fill", color: .blue)
        reconcileContext.insert(reconcileAccount)
        let movedOperation = Operation(kind: .expense, amount: 10, currency: .byn, date: .now,
                                       account: reconcileAccount, category: secondCategory)
        reconcileContext.insert(movedOperation)

        let periodStart = date(year: 2026, month: 11, day: 1)
        let periodEnd = date(year: 2026, month: 11, day: 30)
        reconcileContext.insert(Period(start: periodStart, end: periodEnd))
        reconcileContext.insert(Period(start: periodStart, end: periodEnd, isManual: true))

        let reconcileResult = LedgerReconcile.run(context: reconcileContext)
        check(reconcileResult.categories == 1, "reconcile сливает дубли системных категорий")
        check(reconcileResult.periods == 1, "reconcile сливает дубли периодов")
        check(movedOperation.category?.id == firstCategory.id,
              "операция переезжает на оставшуюся категорию")

        let remainingCategories = (try? reconcileContext.fetch(FetchDescriptor<Category>())) ?? []
        check(remainingCategories.filter { $0.isSystem }.count == 1,
              "системная категория осталась одна")
        check(remainingCategories.filter { !$0.isSystem }.count == 2,
              "пользовательские категории с тем же именем не тронуты")

        let remainingPeriods = (try? reconcileContext.fetch(FetchDescriptor<Period>())) ?? []
        check(remainingPeriods.count == 1 && remainingPeriods[0].isManual,
              "из дублей периодов остаётся ручной")
        check(LedgerReconcile.run(context: reconcileContext).isEmpty,
              "повторный reconcile ничего не меняет")

        // The same model id uploaded under two CloudKit record names. The older
        // row wins when the store has no record names, and a transaction that
        // exists only on the copy moves across instead of being deleted.
        let mirrorContainer = ModelContainerFactory.make(inMemory: true)
        let mirror = mirrorContainer.mainContext
        let sharedAccountID = UUID()
        let mirrorAccount = Account(name: "signature", currency: .byn, initialAmount: 10,
                                     iconName: "creditcard.fill", color: .blue)
        mirrorAccount.id = sharedAccountID
        mirrorAccount.createdAt = Date(timeIntervalSince1970: 10)
        let mirrorCopy = Account(name: "signature", currency: .byn, initialAmount: 10,
                                  iconName: "creditcard.fill", color: .blue)
        mirrorCopy.id = sharedAccountID
        mirrorCopy.createdAt = Date(timeIntervalSince1970: 20)
        mirror.insert(mirrorAccount)
        mirror.insert(mirrorCopy)
        let sharedOperationID = UUID()
        let mirrorOperation = Operation(kind: .expense, amount: 11, currency: .byn,
                                        date: Date(timeIntervalSince1970: 30),
                                        account: mirrorAccount, category: nil)
        mirrorOperation.id = sharedOperationID
        let mirrorTwin = Operation(kind: .expense, amount: 11, currency: .byn,
                                   date: Date(timeIntervalSince1970: 30),
                                   account: mirrorCopy, category: nil)
        mirrorTwin.id = sharedOperationID
        let mirrorSolo = Operation(kind: .expense, amount: 4, currency: .byn,
                                   date: Date(timeIntervalSince1970: 40),
                                   place: "only-on-copy",
                                   account: mirrorCopy, category: nil)
        mirror.insert(mirrorOperation)
        mirror.insert(mirrorTwin)
        mirror.insert(mirrorSolo)
        let sharedCategoryID = UUID()
        let mirrorCategory = Category(name: "Продукты", kind: .expense, color: .green,
                                       iconName: "cart.fill")
        mirrorCategory.id = sharedCategoryID
        mirrorCategory.createdAt = Date(timeIntervalSince1970: 10)
        let mirrorCategoryCopy = Category(name: "Продукты", kind: .expense, color: .green,
                                           iconName: "cart.fill")
        mirrorCategoryCopy.id = sharedCategoryID
        mirrorCategoryCopy.createdAt = Date(timeIntervalSince1970: 20)
        mirror.insert(mirrorCategory)
        mirror.insert(mirrorCategoryCopy)
        mirrorOperation.category = mirrorCategory
        mirrorTwin.category = mirrorCategoryCopy
        mirrorTwin.createdAt = mirrorOperation.createdAt.addingTimeInterval(1)
        try? mirror.save()

        let mirrorResult = LedgerReconcile.run(context: mirror)
        let mirrorAccounts = (try? mirror.fetch(FetchDescriptor<Account>())) ?? []
        let mirrorOperations = (try? mirror.fetch(FetchDescriptor<Operation>())) ?? []
        let mirrorCategories = (try? mirror.fetch(FetchDescriptor<Category>())) ?? []
        check(mirrorResult.accounts == 1 && mirrorAccounts.count == 1
                && mirrorAccounts.first === mirrorAccount,
              "один и тот же счёт из двух копий остаётся старшим")
        check(mirrorOperations.count == 2
                && mirrorOperations.allSatisfy { $0.account === mirrorAccount }
                && mirrorOperations.contains { $0.id == sharedOperationID }
                && mirrorOperations.contains { $0.place == "only-on-copy" },
              "повтор операции удаляется, а единственная переезжает на оставшийся счёт")
        check(mirrorResult.categories == 1 && mirrorCategories.count == 1
                && mirrorOperation.category === mirrorCategory,
              "одна и та же категория из двух копий остаётся старшей")
        check(CloudRecordNames.primaryKey(of: mirrorAccount) != nil,
              "у сохранённой строки читается ключ")

        let conflictingOperation = Operation(
            kind: .expense, amount: 19, currency: .byn, date: mirrorOperation.date,
            account: mirrorAccount, category: mirrorCategory
        )
        conflictingOperation.id = sharedOperationID
        mirror.insert(conflictingOperation)
        try? mirror.save()
        let conflictingResult = LedgerReconcile.run(context: mirror)
        let retainedAmounts = (try? mirror.fetch(FetchDescriptor<Operation>()))?
            .filter { $0.id == sharedOperationID }.map(\.amount).sorted()
        check(conflictingResult.hasConflicts && conflictingResult.isEmpty && retainedAmounts == [11, 19],
              "разные суммы одного ID сохраняются без удаления какой-либо версии")

        let choice = try? OperationConflict.list(in: mirror).first?.versions.first { $0.amount == 19 }
        check(choice?.balances.first?.before == -24 && choice?.balances.first?.after == -13,
              "предпросмотр конфликта показывает баланс до и после выбора")
        if let choice {
            conflictingOperation.transferID = UUID()
            try? mirror.save()
            let protected = try? OperationConflict.list(in: mirror).first
            check(protected?.canResolve == false, "конфликт перевода защищён от удаления одной стороны")
            conflictingOperation.transferID = nil
            conflictingOperation.note = "Changed after preview"
            try? mirror.save()
            let stale = try? OperationConflict.resolve(id: sharedOperationID, keeping: choice.id, token: choice.token, in: mirror)
            check(stale == nil && !mirror.hasChanges, "устаревший выбор не удаляет копии")
            let fresh = try? OperationConflict.list(in: mirror).first?.versions.first { $0.amount == 19 }
            let removed = fresh.flatMap {
                try? OperationConflict.resolve(id: sharedOperationID, keeping: $0.id, token: $0.token, in: mirror)
            }
            try? mirror.save()
            check(removed == 1 && mirrorAccount.balance == -13
                    && (try? mirror.fetchCount(FetchDescriptor<Account>())) == 1
                    && (try? OperationConflict.list(in: mirror).isEmpty) == true,
                  "выбранная операция остаётся, копия удаляется и счёт сохраняется")
        }

        let recordError = NSError(domain: CKErrorDomain, code: CKError.Code.serverRecordChanged.rawValue)
        let mirrorError = NSError(domain: CKErrorDomain, code: CKError.Code.partialFailure.rawValue, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: "CKInternalErrorDomain", code: 1011, userInfo: [
                CKPartialErrorsByItemIDKey: ["private-record": recordError],
            ]),
            CKPartialErrorsByItemIDKey: ["private-record": recordError],
        ])
        check(SyncService.nestedMirrorErrorCodes(mirrorError) == ["CKErrorDomain 14", "CKInternalErrorDomain 1011"],
              "диагностика CloudKit показывает вложенные коды без идентификаторов записей")

        let failedExport = SyncService.previewWithExportFailure()
        let deferredMirror = NSError(domain: NSCocoaErrorDomain, code: 134419)
        let duplicateRequest = NSError(domain: NSCocoaErrorDomain, code: 134417)
        failedExport.noteMirrorEvent(.import, succeeded: false, at: failedPull, error: deferredMirror)
        check(!failedExport.importDidFinish && !failedExport.importFailed && failedExport.lastSuccessfulPull == nil,
              "отложенный первый импорт не завершает загрузку и не показывает ошибку")
        failedExport.noteMirrorEvent(.export, succeeded: false, at: failedPull, error: duplicateRequest)
        check(failedExport.exportFailed, "дублирующий запрос не скрывает предыдущую ошибку отправки")
        failedExport.noteImportFinished(succeeded: true, at: firstPull)
        check(failedExport.isConnected && failedExport.appearance.needsAttention,
              "успешный импорт не скрывает ошибку отправки и позволяет повторить синхронизацию")
        failedExport.noteExportFinished(succeeded: true)
        check(!failedExport.appearance.needsAttention && failedExport.lastSuccessfulPull == firstPull,
              "успешная отправка убирает свою ошибку и не меняет время импорта")
        failedExport.noteMirrorEvent(.export, succeeded: false, at: emptyPull, error: deferredMirror)
        failedExport.noteMirrorEvent(.import, succeeded: false, at: emptyPull, error: duplicateRequest)
        check(!failedExport.appearance.needsAttention && failedExport.lastSuccessfulPull == firstPull
              && failedExport.importEpoch == 1,
              "системная отсрочка не меняет статус, время импорта и эпоху сверки")
        failedExport.noteMirrorEvent(.import, succeeded: false, at: emptyPull,
                                     error: NSError(domain: NSCocoaErrorDomain, code: 134410))
        check(failedExport.appearance.needsAttention && failedExport.importEpoch == 1,
              "ошибка загрузки видима и не запускает сверку записей")

        let info = Bundle.main.infoDictionary ?? [:]
        check(Bundle.main.bundleIdentifier == "app.finance.montra", "bundle id остаётся app.finance.montra")
        check(SyncService.containerIdentifier == "iCloud.app.finance.montra", "контейнер iCloud остаётся прежним")
        check(info["SUFeedURL"] as? String == MontraUpdater.feedURL, "лента обновлений указывает на appcast")
        check(info["SUPublicEDKey"] as? String == MontraUpdater.publicKey, "публичный ключ Sparkle вшит в приложение")
        check((info["SUEnableAutomaticChecks"] as? Bool) == true, "проверка обновлений включена")
        check((info["SUEnableSystemProfiling"] as? Bool) == false, "профиль компьютера в проверку не уходит")
        let interval = (info["SUScheduledCheckInterval"] as? NSNumber)?.intValue
            ?? (info["SUScheduledCheckInterval"] as? Int)
        check(interval == 86400, "плановый интервал Sparkle остаётся суточным, запуск проверяет сразу")
        check(MontraUpdater.launchUpdate(arguments: []) == .background, "обычный запуск проверяет обновления в фоне")
        check(MontraUpdater.launchUpdate(arguments: ["-selftest"]) == .skip, "selftest не проверяет обновления при запуске")
        check(MontraUpdater.launchUpdate(arguments: ["-snapshot"]) == .skip, "снимки не проверяют обновления при запуске")
        check(MontraUpdater.launchUpdate(arguments: ["-preview-onboarding"]) == .skip, "превью не проверяет обновления при запуске")
        check(
            MontraUpdater.launchUpdate(arguments: [], environment: ["MONTRA_DISABLE_UPDATES": "1"]) == .skip,
            "флаг не проверяет обновления при запуске"
        )
        check(
            MontraUpdater.launchUpdate(arguments: [], environment: ["MONTRA_ANALYTICS_SHOT": "1"]) == .skip,
            "снимок аналитики не проверяет обновления при запуске"
        )
        check(
            MontraUpdater.launchUpdate(arguments: ["-check-for-updates"]) == .userInitiated,
            "явный запрос открывает окно Sparkle"
        )
        let wider = AppWindowLayout.resizedSize(proposed: CGSize(width: 1400, height: 900))
        check(wider.width == AppWindowLayout.width && wider.height == 900, "окно не становится шире 980")
        let narrower = AppWindowLayout.resizedSize(proposed: CGSize(width: 640, height: 820))
        check(narrower.width == AppWindowLayout.width && narrower.height == 820, "окно не становится уже 980")
        let shorter = AppWindowLayout.resizedSize(proposed: CGSize(width: 1100, height: 400))
        check(
            shorter.width == AppWindowLayout.width && shorter.height == AppWindowLayout.minHeight,
            "минимальная высота окна сохраняется"
        )
        let zoomed = AppWindowLayout.standardFrame(
            current: CGRect(x: 40, y: 80, width: AppWindowLayout.width, height: AppWindowLayout.defaultHeight),
            proposed: CGRect(x: 0, y: 0, width: 1600, height: 1100)
        )
        check(
            zoomed.width == AppWindowLayout.width && zoomed.height == 1100 && zoomed.origin.x == 40,
            "зум меняет только высоту окна"
        )
        check(!MontraUpdater.shouldStart(arguments: ["-selftest"]), "selftest не запускает Sparkle")
        check(!MontraUpdater.shouldStart(arguments: ["-snapshot"]), "снимки не запускают Sparkle")
        check(!MontraUpdater.shouldStart(arguments: [], environment: ["MONTRA_DISABLE_UPDATES": "1"]), "флаг отключает Sparkle")
        check(MontraUpdater.shouldStart(arguments: []), "обычный запуск включает Sparkle")
        check(MontraUpdater.shouldStart(arguments: ["-check-for-updates"]), "запрос обновления запускает Sparkle")
        var prompt = UpdatePrompt()
        prompt.noteWillShow(handleShowingUpdate: false, displayVersion: " 1.3.0 ")
        check(prompt.offer?.displayVersion == "1.3.0", "плановая проверка показывает кнопку с версией")
        prompt.noteWillShow(handleShowingUpdate: true, displayVersion: "9.0")
        check(prompt.offer == nil, "окно Sparkle заменяет кнопку")
        prompt.noteWillShow(handleShowingUpdate: false, displayVersion: "1.3.1")
        check(prompt.offer?.displayVersion == "1.3.1", "следующая плановая проверка снова показывает кнопку")
        var blank = UpdatePrompt()
        blank.noteWillShow(handleShowingUpdate: false, displayVersion: "   ")
        check(blank.offer == nil, "пустая версия не показывает кнопку")
        prompt.noteDismissed()
        check(prompt.offer == nil, "закрытие сессии прячет кнопку")
        check(
            !UpdatePrompt.sparkleShowsScheduledUpdate(inImmediateFocus: true)
                && !UpdatePrompt.sparkleShowsScheduledUpdate(inImmediateFocus: false),
            "плановое обновление не открывает окно Sparkle"
        )
        check(
            UpdatePrompt.previewOffer(environment: ["MONTRA_PREVIEW_UPDATE": "1"])?.displayVersion == "1.3.0"
                && UpdatePrompt.previewOffer(environment: [:]) == nil,
            "превью кнопки включается только флагом"
        )
        check(
            MontraUpdater.shouldStart(arguments: [], environment: ["MONTRA_PREVIEW_UPDATE": "1"]),
            "превью кнопки не отключает Sparkle"
        )
        let updateButton = String(localized: "update.now")
        check(
            updateButton == "Обновить сейчас" || updateButton == "Update now",
            "кнопка обновления локализована: \(updateButton)"
        )

        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 14, minute: 30))!
        let previousDay = calendar.date(byAdding: .day, value: -1, to: now)!
        let fiveDaysAgo = calendar.date(byAdding: .day, value: -5, to: now)!
        let tenDaysAgo = calendar.date(byAdding: .day, value: -10, to: now)!
        let earlierToday = calendar.date(byAdding: .hour, value: -2, to: now)!
        check(
            NewOperationDate.initial(
                operations: [datedOperation(date: fiveDaysAgo, createdAt: previousDay)],
                now: now,
                calendar: calendar
            ) == now,
            "новая транзакция без операций за сегодня открывается на сейчас"
        )
        check(
            NewOperationDate.initial(
                operations: [datedOperation(date: earlierToday, createdAt: earlierToday)],
                now: now,
                calendar: calendar
            ) == now,
            "последняя транзакция за сегодня на сегодня открывает форму на сейчас"
        )
        check(
            NewOperationDate.initial(
                operations: [datedOperation(date: fiveDaysAgo, createdAt: earlierToday)],
                now: now,
                calendar: calendar
            ) == fiveDaysAgo,
            "последняя транзакция за сегодня на другой день повторяет её дату и время"
        )
        check(
            NewOperationDate.initial(
                operations: [
                    datedOperation(date: tenDaysAgo, createdAt: earlierToday),
                    datedOperation(date: fiveDaysAgo, createdAt: now.addingTimeInterval(-60))
                ],
                now: now,
                calendar: calendar
            ) == fiveDaysAgo,
            "более ранняя сегодняшняя операция не перебивает более позднюю"
        )
        check(BalanceRevealGate.needsSystemUnlock(isMac: true, currentlyHidden: true, willHide: false),
              "на Mac показ сумм просит системную разблокировку")
        check(!BalanceRevealGate.needsSystemUnlock(isMac: true, currentlyHidden: true, willHide: true),
              "на Mac скрытие сумм не просит разблокировку")
        check(!BalanceRevealGate.needsSystemUnlock(isMac: true, currentlyHidden: false, willHide: true),
              "скрытие уже видимых сумм не просит разблокировку")
        check(!BalanceRevealGate.needsSystemUnlock(isMac: false, currentlyHidden: true, willHide: false),
              "на iPhone и iPad показ сумм не просит разблокировку")

        print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - Helpers

    private static func datedOperation(date: Date, createdAt: Date) -> Operation {
        let operation = Operation(
            kind: .expense,
            amount: 1,
            currency: .byn,
            date: date,
            account: nil,
            category: nil
        )
        operation.createdAt = createdAt
        return operation
    }

    private static func date(year: Int, month: Int, day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .now
    }

    private static func day(of date: Date?) -> Int {
        guard let date else { return -1 }
        return Calendar.current.component(.day, from: date)
    }

    private static func month(of date: Date?) -> Int {
        guard let date else { return -1 }
        return Calendar.current.component(.month, from: date)
    }

    private static func year(of date: Date?) -> Int {
        guard let date else { return -1 }
        return Calendar.current.component(.year, from: date)
    }
}
#endif
