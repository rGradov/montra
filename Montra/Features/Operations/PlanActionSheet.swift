import SwiftUI
import SwiftData

/// The single place where a planned occurrence can be acted on: link an
/// existing fact, save it as a new fact, delete just this date, or drop the
/// whole series. The plan itself never touches balances.
struct PlanActionSheet: View {
    let planID: UUID
    let onSaveAsFact: (PlannedOperation) -> Void

    private enum Mode {
        case actions
        case link
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var settings: SettingsStore

    @Query private var plans: [PlannedOperation]
    @Query(sort: [SortDescriptor(\Operation.date, order: .reverse)]) private var operations: [Operation]

    @State private var mode: Mode = .actions
    @State private var searchText = ""
    @State private var management: PlanManagement?

    private var plan: PlannedOperation? {
        plans.first { $0.id == planID }
    }

    private var seriesCount: Int {
        guard let plan else { return 0 }
        return plans.filter { $0.seriesID == plan.seriesID }.count
    }

    private var linkedOperationIDs: Set<UUID> {
        Set(plans.compactMap(\.linkedOperationID))
    }

    private var searchTokens: [String] {
        searchText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    private var linkCandidates: [Operation] {
        guard let plan else { return [] }
        return operations
            .filter { operation in
                operation.kind == plan.kind
                    && !linkedOperationIDs.contains(operation.id)
                    && matchesSearch(operation)
            }
            .sorted { left, right in
                abs(left.date.timeIntervalSince(plan.date)) < abs(right.date.timeIntervalSince(plan.date))
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let plan {
                SheetHeader(
                    title: mode == .actions ? String(localized: "common.scheduled") : String(localized: "schedule.link_to_transaction"),
                    subtitle: mode == .actions
                        ? (plan.isMissed ? String(localized: "common.missed_payment") : String(localized: "common.scheduled_payment"))
                        : String(localized: "schedule.choose_a_transaction_youve_already"),
                    onClose: { dismiss() }
                )

                ScrollView {
                    if mode == .actions {
                        actionsContent(plan)
                    } else {
                        linkContent(plan)
                    }
                }
                .sheetScrollHeight(500)
                .sheetKeyboardScrolling()

                footer(plan)
            } else {
                SheetHeader(title: String(localized: "common.scheduled"), onClose: { dismiss() })
                Text(String(localized: "schedule.payment_not_found"))
                    .font(AppStyle.Typography.body)
                    .foregroundStyle(AppColors.textSecondary)
                    .padding()
                Spacer()
            }
        }
        .sheetContentFrame(width: 470)
        .background(AppColors.surfaceBase)
        .sheet(item: $management) { action in
            if let plan {
                PlanManagementSheet(plan: plan, action: action) { dismiss() }
            }
        }
    }

    // MARK: - Actions

    private func actionsContent(_ plan: PlannedOperation) -> some View {
        VStack(alignment: .leading, spacing: AppStyle.Spacing.medium) {
            VStack(alignment: .leading, spacing: AppStyle.Spacing.xxSmall) {
                Text(settings.money(
                    plan.amount,
                    currency: plan.currency,
                    sign: plan.kind == .income ? .always : .none
                ))
                .font(AppStyle.Typography.display)
                .monospacedDigit()
                .foregroundStyle(plan.kind == .income ? AppColors.statusSafeText : AppColors.textPrimary)

                HStack(spacing: AppStyle.Spacing.xSmall) {
                    Text(plan.category?.displayName ?? String(localized: "common.uncategorized"))
                        .font(AppStyle.Typography.headline)
                    Text("·")
                        .foregroundStyle(AppColors.textTertiary)
                    Text(plan.kind.title)
                        .font(AppStyle.Typography.callout)
                        .foregroundStyle(AppColors.textSecondary)
                    Spacer(minLength: AppStyle.Spacing.small)
                    statusBadge(plan)
                }
            }

            VStack(spacing: AppStyle.Spacing.xSmall) {
                detailRow(String(localized: "common.account"), plan.account?.name ?? String(localized: "common.account_deleted"))
                detailRow(String(localized: "common.payment"), AppDate.dayMonthTime.string(from: plan.date))
                detailRow(String(localized: "common.recurrence"), recurrenceText(plan))
                detailRow(String(localized: "common.repeat_until"), dateText(plan.seriesEnd))
                detailRow(String(localized: "schedule.in_this_series"), "\(seriesCount)")
                if !plan.place.isEmpty {
                    detailRow(String(localized: "common.location"), plan.place)
                }
                if !plan.note.isEmpty {
                    detailRow(String(localized: "common.note"), plan.note)
                }
            }
            .padding(AppStyle.Spacing.small)
            .background(
                AppColors.surfaceRaised,
                in: RoundedRectangle(cornerRadius: AppStyle.Radius.md, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: AppStyle.Radius.md, style: .continuous)
                    .strokeBorder(AppColors.borderSubtle, lineWidth: 0.5)
            }

            if plan.isMissed {
                Text(String(localized: "schedule.this_payment_is_overdue_link"))
                    .font(AppStyle.Typography.metadata)
                    .foregroundStyle(AppColors.statusCheckText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button { management = .edit } label: {
                    Label(String(localized: "common.edit"), systemImage: "pencil")
                }
                .buttonStyle(.montra(.secondary))
                Button(role: .destructive) { management = .delete } label: {
                    Label(String(localized: "common.delete"), systemImage: "trash")
                }
                .buttonStyle(.montra(.quiet))
                .foregroundStyle(AppColors.statusDangerText)
            }
        }
        .padding(.horizontal, AppStyle.Spacing.large)
        .padding(.bottom, AppStyle.Spacing.medium)
    }

    private func recurrenceText(_ plan: PlannedOperation) -> String {
        var text = plan.frequency.adverb
        if plan.frequency == .week, !plan.weekdaySummary.isEmpty {
            text += " · \(plan.weekdaySummary)"
        }
        if plan.frequency == .month {
            let day = Calendar.current.component(.day, from: plan.seriesStart)
            text += String(localized: "schedule.day_of_month_suffix \(day)")
        }
        if plan.frequency == .year {
            text += " · \(AppDate.short(plan.seriesStart))"
        }
        return text
    }

    private func dateText(_ date: Date) -> String {
        "\(AppDate.short(date)) \(Calendar.current.component(.year, from: date))"
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppStyle.Spacing.small) {
            Text(title)
                .font(AppStyle.Typography.metadata)
                .foregroundStyle(AppColors.textTertiary)
                .frame(width: 100, alignment: .leading)
            Text(value)
                .font(AppStyle.Typography.callout)
                .foregroundStyle(AppColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func statusBadge(_ plan: PlannedOperation) -> some View {
        let title = plan.isMissed ? String(localized: "common.missed_2") : (plan.isDueToday ? String(localized: "date.today") : String(localized: "common.scheduled"))
        let color = plan.isMissed ? AppColors.statusCheckText : (plan.isDueToday ? AppColors.actionPrimary : AppColors.textTertiary)
        return Text(title)
            .font(AppStyle.Typography.micro)
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule(style: .continuous))
    }

    // MARK: - Link mode

    private func linkContent(_ plan: PlannedOperation) -> some View {
        VStack(alignment: .leading, spacing: AppStyle.Spacing.small) {
            HStack {
                Text(String(localized: "schedule.scheduled \(settings.money(plan.amount, currency: plan.currency))"))
                    .font(AppStyle.Typography.callout.weight(.medium))
                Spacer()
                CapsuleSearchField(query: $searchText, width: 220)
            }

            if linkCandidates.isEmpty {
                VStack(alignment: .leading, spacing: AppStyle.Spacing.xSmall) {
                    Text(searchTokens.isEmpty ? String(localized: "schedule.no_matching_transactions") : String(localized: "common.no_results"))
                        .font(AppStyle.Typography.headline)
                    Text(String(localized: "schedule.add_a_transaction_of_this"))
                        .font(AppStyle.Typography.callout)
                        .foregroundStyle(AppColors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, AppStyle.Spacing.large)
            } else {
                LazyVStack(spacing: AppStyle.Spacing.xSmall) {
                    ForEach(linkCandidates) { operation in
                        Button {
                            PlanRepository(context: context).link(plan, to: operation)
                            dismiss()
                        } label: {
                            HStack(spacing: AppStyle.Spacing.small) {
                                ListRowIcon(symbol: operation.displayIcon, color: operation.displayColor)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(operation.displayTitle)
                                        .font(AppStyle.Typography.headline)
                                        .lineLimit(1)
                                    Text(candidateDetail(operation))
                                        .font(AppStyle.Typography.metadata)
                                        .foregroundStyle(AppColors.textTertiary)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: AppStyle.Spacing.small)

                                Text(operation.amountText(masked: settings.hideBalances))
                                    .font(AppStyle.Typography.rowTitle.numbers)
                                    .monospacedDigit()
                                    .foregroundStyle(operation.kind == .income ? AppColors.statusSafeText : AppColors.textPrimary)
                            }
                            .padding(AppStyle.Spacing.small)
                            .background(
                                AppColors.surfaceRaised,
                                in: RoundedRectangle(cornerRadius: AppStyle.Radius.md, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: AppStyle.Radius.md, style: .continuous)
                                    .strokeBorder(AppColors.borderSubtle, lineWidth: 0.5)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHandOnHover()
                    }
                }
            }
        }
        .padding(.horizontal, AppStyle.Spacing.large)
        .padding(.bottom, AppStyle.Spacing.medium)
    }

    private func candidateDetail(_ operation: Operation) -> String {
        var parts = [AppDate.dayMonthTime.string(from: operation.date)]
        if let account = operation.account { parts.append(account.name) }
        if let category = operation.category { parts.append(category.displayName) }
        return parts.joined(separator: " · ")
    }

    private func matchesSearch(_ operation: Operation) -> Bool {
        guard !searchTokens.isEmpty else { return true }
        let haystack = [
            operation.category?.displayName ?? "",
            operation.account?.name ?? "",
            operation.place,
            operation.note,
            operation.kind.title,
            MoneyFormat.string(operation.amount, currency: operation.currency),
            "\(operation.amount)",
            AppDate.short(operation.date),
        ].joined(separator: " ")
        return searchTokens.allSatisfy { haystack.localizedStandardContains($0) }
    }

    // MARK: - Footer

    private func footer(_ plan: PlannedOperation) -> some View {
        SheetFooter {
            #if os(iOS)
            VStack(spacing: AppStyle.Spacing.xSmall) {
                if mode == .link {
                    SheetActionButton(title: String(localized: "common.back"), role: .quiet) {
                        mode = .actions
                    }
                }
                if mode == .actions {
                    SheetActionButton(title: String(localized: "schedule.link_to_transaction"), role: .secondary) {
                        mode = .link
                    }
                    .disabled(operations.isEmpty)
                    SheetActionButton(title: String(localized: "schedule.record_as_transaction")) {
                        onSaveAsFact(plan)
                    }
                } else {
                    SheetActionButton(title: String(localized: "schedule.record_as_transaction")) {
                        onSaveAsFact(plan)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            #else
            if mode == .link {
                Button(String(localized: "common.back")) { mode = .actions }
                    .buttonStyle(.montra(.quiet))
            }
            Spacer(minLength: AppStyle.Spacing.small)
            if mode == .actions {
                Button(String(localized: "schedule.link_to_transaction")) { mode = .link }
                    .buttonStyle(.montra(.secondary))
                    .disabled(operations.isEmpty)
                Button(String(localized: "schedule.record_as_transaction")) { onSaveAsFact(plan) }
                    .buttonStyle(.montra(.primary))
            } else {
                Button(String(localized: "schedule.record_as_transaction")) { onSaveAsFact(plan) }
                    .buttonStyle(.montra(.primary))
            }
            #endif
        }
    }

}

enum PlanManagement: String, Identifiable {
    case edit, delete
    var id: String { rawValue }
}

struct PlanManagementSheet: View {
    let plan: PlannedOperation
    let action: PlanManagement
    let onCompletion: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var plans: [PlannedOperation]
    @Query private var categories: [Category]
    @State private var series = false
    @State private var amount: String
    @State private var categoryID: UUID?
    @State private var place: String
    @State private var note: String
    @State private var date: Date
    @State private var failed = false

    init(plan: PlannedOperation, action: PlanManagement, initialSeries: Bool = false, onCompletion: @escaping () -> Void = {}) {
        self.plan = plan
        self.action = action
        _series = State(initialValue: initialSeries)
        self.onCompletion = onCompletion
        _amount = State(initialValue: NSDecimalNumber(decimal: plan.amount).stringValue)
        _categoryID = State(initialValue: plan.category?.id)
        _place = State(initialValue: plan.place)
        _note = State(initialValue: plan.note)
        _date = State(initialValue: plan.date)
    }

    private var deleting: Bool { action == .delete }

    private var members: [PlannedOperation] {
        plans.filter { $0.seriesID == plan.seriesID && (deleting || !$0.isLinked) }
    }

    private var options: [Category] {
        categories.filter { $0.kind == plan.kind }.sorted { $0.displayName < $1.displayName }
    }

    private func categoryName(_ id: UUID?) -> String {
        options.first { $0.id == id }?.displayName ?? String(localized: "common.uncategorized")
    }

    private var value: Decimal? {
        let text = amount.replacingOccurrences(of: ",", with: ".")
        guard text.range(of: #"^[0-9]{1,18}(\.[0-9]{1,\#(plan.currency.fractionDigits)})?$"#,
                         options: .regularExpression) != nil,
              let result = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
              result > 0 else { return nil }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                title: deleting ? String(localized: "plan.edit.delete") : String(localized: "plan.edit.edit"),
                subtitle: categoryName(plan.category?.id) + " · " + AppDate.dayMonthTime.string(from: plan.date),
                onClose: { dismiss() }
            )
            ScrollView {
                VStack(alignment: .leading, spacing: AppStyle.Spacing.medium) {
                    if members.count > 1 {
                        Picker(String(localized: "plan.edit.actions"), selection: $series) {
                            Text(String(localized: "plan.edit.one")).tag(false)
                            Text(deleting ? String(localized: "plan.edit.series") : String(localized: "plan.edit.pending")).tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                    if series || deleting {
                        let label = deleting ? String(localized: "plan.edit.details") : String(localized: "plan.edit.count")
                        Text(label + " · " + String(series ? members.count : 1))
                            .font(AppStyle.Typography.headline)
                        Text(deleting ? String(localized: "schedule.linked_transactions_will_stay_in") : String(localized: "plan.edit.explain"))
                            .font(AppStyle.Typography.callout)
                            .foregroundStyle(AppColors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !deleting { fields }
                    if failed {
                        Text(String(localized: "plan.edit.error")).foregroundStyle(AppColors.statusDangerText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AppStyle.Spacing.large)
                .padding(.bottom, AppStyle.Spacing.medium)
            }
            .sheetScrollHeight(deleting ? 155 : 450)
            .sheetKeyboardScrolling()
            SheetFooter {
                Button(String(localized: "common.cancel")) { dismiss() }.buttonStyle(.montra(.quiet))
                Spacer()
                SheetActionButton(title: deleting ? String(localized: "common.delete") : String(localized: "common.save"),
                                  role: deleting ? .destructive : .primary, action: apply)
                    .disabled(plan.isLinked || (!deleting && (value == nil || place.count > 250 || note.count > 500)))
            }
        }
        .sheetContentFrame(width: 470)
        .background(AppColors.surfaceBase)
    }

    @ViewBuilder private var fields: some View {
        FormField(title: String(localized: "common.amount"), trailing: plan.currency.code) {
            MontraTextField(placeholder: "0", text: $amount)
            if value == nil {
                Text(String(localized: "plan.edit.invalid")).foregroundStyle(AppColors.statusDangerText)
            }
        }
        FormField(title: String(localized: "common.category")) {
            DropdownMenu(options: [nil] + options.map { Optional($0.id) }, selection: categoryID,
                         selectionLabel: categoryName(categoryID), optionLabel: categoryName,
                         fillsWidth: true) { categoryID = $0 }
        }
        if !series {
            FormField(title: String(localized: "common.date")) {
                DatePickerField(date: $date)
            }
        }
        FormField(title: String(localized: "plan.edit.place"), trailing: "\(place.count)/250") {
            MontraTextField(placeholder: "", text: $place)
        }
        FormField(title: String(localized: "common.note"), trailing: "\(note.count)/500") {
            MontraTextField(placeholder: "", text: $note)
        }
    }

    private func apply() {
        do {
            guard !plan.isLinked, members.contains(where: { $0.id == plan.id }) else {
                failed = true
                return
            }
            if deleting {
                for item in series ? members : [plan] { context.delete(item) }
            } else {
                let changes = PlanRepository.Changes(
                    amount: value == plan.amount ? nil : value,
                    category: categoryID == plan.category?.id ? nil : options.first { $0.id == categoryID },
                    clearCategory: categoryID == nil && plan.category != nil,
                    place: place == plan.place ? nil : place.trimmingCharacters(in: .whitespacesAndNewlines),
                    note: note == plan.note ? nil : note.trimmingCharacters(in: .whitespacesAndNewlines),
                    date: series || date == plan.date ? nil : date
                )
                try PlanRepository(context: context).update(plan, series: series, changes: changes)
            }
            try context.save()
            dismiss()
            onCompletion()
        } catch {
            context.rollback()
            failed = true
        }
    }
}
