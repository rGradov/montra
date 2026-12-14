import SwiftData
import SwiftUI

struct OperationConflictSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var sync: SyncService
    @EnvironmentObject private var settings: SettingsStore

    @State private var conflicts: [OperationConflict.Group]

    init(initialConflicts: [OperationConflict.Group] = []) {
        _conflicts = State(initialValue: initialConflicts)
    }
    @State private var choice: Choice?
    @State private var failure = false

    private struct Choice {
        let group: OperationConflict.Group
        let version: OperationConflict.Version
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                title: String(localized: "sync.resolve_title"),
                subtitle: String(localized: "sync.resolve_help"),
                onClose: { dismiss() }
            )
            ScrollView {
                VStack(alignment: .leading, spacing: AppStyle.Spacing.medium) {
                    if failure {
                        Text("sync.resolve_refresh").foregroundStyle(AppColors.statusCheckText)
                    } else if conflicts.isEmpty {
                        Text("sync.resolve_no_operations").foregroundStyle(AppColors.textSecondary)
                    }
                    ForEach(conflicts) { group in
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top) { versions(group) }
                            VStack(alignment: .leading) { versions(group) }
                        }
                        if !group.canResolve {
                            Text("sync.resolve_protected").foregroundStyle(AppColors.textSecondary)
                        }
                    }
                }
                .padding(.horizontal, AppStyle.Spacing.large)
                .padding(.bottom, AppStyle.Spacing.medium)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            SheetFooter {
                Spacer()
                Button(String(localized: "common.done")) { dismiss() }
                    .buttonStyle(.montra(.primary))
            }
        }
        .sheetContentFrame(width: 640, height: 500)
        .background(AppColors.surfaceBase)
        .onAppear(perform: reload)
        .onChange(of: sync.importEpoch) { _, _ in reload() }
        .confirmationDialog(
            String(localized: "sync.resolve_confirm_title"),
            isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }),
            titleVisibility: .visible,
            presenting: choice
        ) { selected in
            Button(String(localized: "sync.resolve_confirm"), role: .destructive) { resolve(selected) }
        } message: { _ in
            Text("sync.resolve_confirm_message")
        }
    }

    @ViewBuilder
    private func versions(_ group: OperationConflict.Group) -> some View {
        ForEach(Array(group.versions.enumerated()), id: \.element.id) { index, version in
            VStack(alignment: .leading, spacing: AppStyle.Spacing.small) {
                Text("sync.resolve_version \(index + 1)").font(AppStyle.Typography.headline)
                if version.kind == .adjustment { Text("transaction.adjustment_title") }
                Text(MoneyFormat.string(version.kind == .expense ? -version.amount : version.amount,
                                        currency: version.currency, sign: .always, masked: settings.hideBalances))
                    .font(AppStyle.Typography.headline)
                Text(version.date.formatted(date: .abbreviated, time: .shortened))
                if !version.account.isEmpty { Text(version.account) }
                if !version.category.isEmpty { Text(version.category) }
                if !version.place.isEmpty { Text(version.place) }
                if !version.note.isEmpty { Text(version.note).textSelection(.enabled) }
                if let latitude = version.latitude, let longitude = version.longitude {
                    Text("\(latitude.formatted()), \(longitude.formatted())")
                }
                Divider()
                ForEach(version.balances, id: \.accountID) { balance in
                    let before = MoneyFormat.string(balance.before, currency: balance.currency, masked: settings.hideBalances)
                    let after = MoneyFormat.string(balance.after, currency: balance.currency, masked: settings.hideBalances)
                    Text("sync.resolve_balance \(balance.name) \(before) \(after)")
                }
                Button(String(localized: "sync.resolve_keep")) { choice = Choice(group: group, version: version) }
                    .buttonStyle(.montra(.secondary))
                    .disabled(!group.canResolve)
            }
            .font(AppStyle.Typography.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 240, maxWidth: .infinity, alignment: .leading)
            .padding(AppStyle.Spacing.medium)
            .background(AppColors.surfaceRaised, in: RoundedRectangle(cornerRadius: AppStyle.Radius.lg))
        }
    }

    private func reload() {
        do {
            conflicts = try OperationConflict.list(in: context)
            failure = false
        } catch {
            failure = true
        }
    }

    private func resolve(_ selected: Choice) {
        guard !context.hasChanges else { failure = true; return }
        do {
            try OperationConflict.resolve(
                id: selected.group.id, keeping: selected.version.id, token: selected.version.token, in: context
            )
            try context.save()
            sync.hasLedgerConflicts = (try? LedgerReconcile.hasConflicts(in: context)) ?? true
            reload()
            sync.requestSync(userInitiated: true)
        } catch {
            context.rollback()
            reload()
            failure = true
        }
    }
}
