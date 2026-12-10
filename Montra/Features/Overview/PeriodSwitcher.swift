import SwiftData
import SwiftUI

/// Chevrons step the month on screen. The date opens a list of months that
/// already have something in them, then a second step that edits that month's
/// bounds. The payday rule stays in Settings.
struct PeriodSwitcher: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var viewedPeriods: ViewedPeriodStore

    @Query(sort: [SortDescriptor(\Period.start, order: .forward)]) private var periods: [Period]
    @Query private var operations: [Operation]
    @Query private var plans: [PlannedOperation]

    @State private var draftStart = Date()
    @State private var draftEnd = Date()
    /// One calendar, drawn inside the menu. A second popover would close it.
    @State private var pickingStart = true
    @State private var menuHover: MenuHover?

    private enum MenuHover: Hashable {
        case period(UUID)
        case bounds
        case current
        case back
    }

    private var now: Date { .now }

    private var recordDates: [Date] {
        operations.map(\.date) + plans.map(\.date)
    }

    private var browsable: [Period] {
        let pinned = viewedPeriods.selectedID.flatMap { id in periods.first { $0.id == id } }
        return PeriodService.browsablePeriods(
            in: periods,
            recordDates: recordDates,
            now: now,
            including: pinned
        )
    }

    /// The selected month, even after a boundary edit takes it out of the short list.
    private var shown: Period? {
        viewedPeriods.period(in: periods, now: now)
    }

    private var calendarPeriod: Period? {
        PeriodService.currentPeriod(in: periods, at: now)
    }

    private var shownIndex: Int? {
        guard let shown else { return nil }
        return browsable.firstIndex { $0.id == shown.id }
    }

    private var canStepBack: Bool {
        guard !viewedPeriods.editingBounds, let shownIndex else { return false }
        return shownIndex > 0
    }

    private var canStepForward: Bool {
        guard !viewedPeriods.editingBounds, let shownIndex else { return false }
        return shownIndex + 1 < browsable.count
    }

    var body: some View {
        periodCapsule
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
            .onAppear(perform: loadDrafts)
            .onChange(of: shown?.id) { _, _ in
                if !isDirty { loadDrafts() }
            }
            .onChange(of: periods.map(\.id)) { _, _ in
                viewedPeriods.clamp(toExisting: periods)
            }
    }

    /// The Analytics period capsule: one quiet fill, a hairline rim, and
    /// chevrons around the full range. The date keeps its natural width, and
    /// there is no calendar glyph beside it.
    private var periodCapsule: some View {
        HStack(spacing: 0) {
            stepButton(systemImage: "chevron.left", enabled: canStepBack, label: String(localized: "period.previous_period")) {
                viewedPeriods.step(by: -1, through: browsable, now: now)
            }

            Button {
                loadDrafts()
                viewedPeriods.editingBounds = false
                menuHover = nil
                viewedPeriods.menuPresented = true
            } label: {
                Text(figures: shown?.title ?? String(localized: "common.period"), style: AppStyle.Typography.metadata)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.plain)
            .pointingHandOnHover()
            .padding(.horizontal, AppStyle.Spacing.xSmall)
            .frame(height: 22)
            .accessibilityLabel(String(localized: "period.open_period_menu"))
            .accessibilityValue(shown?.title ?? String(localized: "common.not_set"))

            stepButton(systemImage: "chevron.right", enabled: canStepForward, label: String(localized: "period.next_period")) {
                viewedPeriods.step(by: 1, through: browsable, now: now)
            }
        }
        .foregroundStyle(AppColors.textSecondary)
        .padding(.horizontal, 2)
        .background {
            Capsule(style: .continuous).fill(AppColors.fillSecondary)
        }
        .overlay {
            Capsule(style: .continuous).strokeBorder(AppColors.borderSubtle, lineWidth: 0.5)
        }
        .popover(isPresented: menuPresented, arrowEdge: .bottom) {
            menu
                .environmentObject(settings)
                .environmentObject(viewedPeriods)
                .foregroundStyle(AppColors.textPrimary)
                .frame(width: 360)
                .background(AppColors.surfaceRaised)
                .montraPopoverContent()
        }
    }

    private var menuPresented: Binding<Bool> {
        Binding(
            get: { viewedPeriods.menuPresented },
            set: { viewedPeriods.menuPresented = $0 }
        )
    }

    @ViewBuilder
    private var menu: some View {
        if viewedPeriods.editingBounds {
            boundsPage
        } else {
            listPage
        }
    }

    private var listPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(String(localized: "period.show_on_overview"))
                    .font(AppStyle.Typography.metadataEmphasis)
                    .foregroundStyle(AppColors.textSecondary)
                    .padding(.horizontal, AppStyle.Spacing.xSmall)
                    .padding(.top, AppStyle.Spacing.xxSmall)
                    .padding(.bottom, AppStyle.Spacing.xxSmall)

                if let confirmation = viewedPeriods.confirmation {
                    Text(confirmation)
                        .font(AppStyle.Typography.callout)
                        .foregroundStyle(AppColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, AppStyle.Spacing.xSmall)
                        .padding(.bottom, AppStyle.Spacing.xSmall)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(browsable, id: \.id) { period in
                                periodRow(period)
                                    .id(period.id)
                            }
                        }
                        .padding(.bottom, AppStyle.Spacing.xxSmall)
                    }
                    .frame(maxHeight: 320)
                    .onAppear {
                        if let shown {
                            proxy.scrollTo(shown.id, anchor: .center)
                        }
                    }
                }
            }
            .padding(AppStyle.Spacing.xxSmallPlus)

            menuHairline

            VStack(spacing: 1) {
                menuButton(
                    String(localized: "period.bounds_of_this"),
                    hover: .bounds,
                    enabled: shown != nil
                ) {
                    loadDrafts()
                    viewedPeriods.editingBounds = true
                }

                if shown?.id != calendarPeriod?.id {
                    menuButton(String(localized: "period.go_to_current"), hover: .current) {
                        viewedPeriods.showCurrent()
                        viewedPeriods.menuPresented = false
                    }
                }
            }
            .padding(AppStyle.Spacing.xxSmallPlus)
        }
    }

    private func periodRow(_ period: Period) -> some View {
        let isShown = period.id == shown?.id
        let count = operations.filter { period.contains($0.date) }.count
        let hover = MenuHover.period(period.id)
        let titleStyle = isShown ? AppStyle.Typography.body.weight(.semibold) : AppStyle.Typography.body
        return Button {
            viewedPeriods.show(period, among: periods, now: now)
            viewedPeriods.menuPresented = false
        } label: {
            HStack(spacing: AppStyle.Spacing.xSmall) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(figures: period.title, style: titleStyle)
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(1)
                    Text(figures: "\(Finance.daysText(period.days)) · \(Finance.operationsCountText(count))",
                         style: AppStyle.Typography.metadata)
                        .foregroundStyle(AppColors.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: AppStyle.Spacing.xSmall)

                if period.contains(now) {
                    AppBadge(text: String(localized: "common.current"), tone: .safe)
                }
                if PeriodService.isShifted(period, rule: settings.rule) {
                    AppBadge(text: String(localized: "period.shifted"), tone: .accent)
                }
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(AppColors.textPrimary)
                    .frame(width: 12)
                    .opacity(isShown ? 1 : 0)
                    .accessibilityHidden(!isShown)
            }
            .padding(.horizontal, AppStyle.Spacing.xSmall)
            .padding(.vertical, AppStyle.Spacing.xxSmallPlus)
            .background {
                RoundedRectangle(cornerRadius: AppStyle.Radius.sm, style: .continuous)
                    .fill(rowFill(selected: isShown, hovered: menuHover == hover))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
        .onHover { hovering in
            menuHover = hovering ? hover : (menuHover == hover ? nil : menuHover)
        }
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }

    private func menuButton(
        _ title: String,
        systemImage: String? = nil,
        hover: MenuHover,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: AppStyle.Spacing.xxSmall) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(AppStyle.Typography.body)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(enabled ? AppColors.textSecondary : AppColors.textTertiary)
            .padding(.horizontal, AppStyle.Spacing.xSmall)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: AppPlatform.isMac ? 24 : 44)
            .background {
                RoundedRectangle(cornerRadius: AppStyle.Radius.sm, style: .continuous)
                    .fill(menuHover == hover && enabled ? AppColors.fillSecondary : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandOnHover(enabled)
        .disabled(!enabled)
        .onHover { hovering in
            menuHover = hovering ? hover : (menuHover == hover ? nil : menuHover)
        }
    }

    private func rowFill(selected: Bool, hovered: Bool) -> Color {
        if selected { return AppColors.fillSecondary }
        if hovered { return AppColors.fillSecondary.opacity(0.5) }
        return .clear
    }

    private var menuHairline: some View {
        Rectangle()
            .fill(AppColors.borderSubtle)
            .frame(height: 0.5)
    }

    private var boundsPage: some View {
        VStack(alignment: .leading, spacing: AppStyle.Spacing.medium) {
            menuButton(
                String(localized: "period.back_to_list"),
                systemImage: "chevron.left",
                hover: .back
            ) {
                viewedPeriods.editingBounds = false
            }

            VStack(alignment: .leading, spacing: AppStyle.Spacing.medium) {
                Text(String(localized: "period.bounds_of_this"))
                    .font(AppStyle.Typography.headline)
                    .foregroundStyle(AppColors.textPrimary)

                VStack(alignment: .leading, spacing: AppStyle.Spacing.xSmall) {
                    boundChoice(String(localized: "common.start"), date: draftStart, isStart: true)
                    boundChoice(String(localized: "common.end"), date: draftEnd, isStart: false)
                    if pickingStart {
                        MontraDateTimePicker(date: $draftStart, showsTime: false, range: editableRange, showsFooter: false)
                    } else {
                        MontraDateTimePicker(date: $draftEnd, showsTime: false, range: editableRange, showsFooter: false)
                    }
                }

                if isDirty {
                    Text(figures: boundsHint, style: AppStyle.Typography.callout)
                        .foregroundStyle(AppColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: AppStyle.Spacing.xSmall) {
                    Button(String(localized: "period.return_to_rule")) {
                        resetToRule()
                    }
                    .buttonStyle(.montra(.secondary))
                    .disabled(shown == nil || (!isDirty && shown.map { !PeriodService.isShifted($0, rule: settings.rule) } ?? true))

                    Spacer(minLength: AppStyle.Spacing.xSmall)

                    Button(String(localized: "common.save_period")) {
                        saveBounds()
                    }
                    .buttonStyle(.montra(.primary))
                    .disabled(!isDirty)
                }
            }
            .padding(.horizontal, AppStyle.Spacing.xSmall)
        }
        .padding(AppStyle.Spacing.xxSmallPlus)
    }

    private var neighbours: (previous: Period?, next: Period?) {
        guard let shown, let index = periods.firstIndex(where: { $0.id == shown.id }) else {
            return (nil, nil)
        }
        let previous = index > 0 ? periods[index - 1] : nil
        let next = index + 1 < periods.count ? periods[index + 1] : nil
        return (previous, next)
    }

    private var editableRange: ClosedRange<Date> {
        let calendar = Calendar.current
        let minDate = neighbours.previous.map { calendar.startOfDay(for: $0.start).addingTimeInterval(86_400) }
            ?? calendar.date(byAdding: .day, value: -62, to: now)!
        let maxDate = neighbours.next.flatMap { calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: $0.end)) }
            ?? calendar.date(byAdding: .day, value: 62, to: now)!
        if minDate > maxDate { return maxDate...maxDate }
        return minDate...maxDate
    }

    private var isDirty: Bool {
        guard let shown else { return false }
        let calendar = Calendar.current
        return !calendar.isDate(draftStart, inSameDayAs: shown.start)
            || !calendar.isDate(draftEnd, inSameDayAs: shown.end)
    }

    private var boundsHint: String {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: min(draftStart, draftEnd))
        let endDay = calendar.startOfDay(for: max(draftStart, draftEnd))
        let end = calendar.date(byAdding: .day, value: 1, to: endDay)?.addingTimeInterval(-1) ?? endDay
        var parts = [
            String(localized: "period.bounds_becomes \(AppDate.range(start, end))"),
            Finance.daysText(AppDate.daysBetween(start, end)) + "."
        ]
        if let previous = neighbours.previous {
            let previousEnd = start.addingTimeInterval(-1)
            if previousEnd > previous.start {
                parts.append(String(localized: "period.bounds_left \(AppDate.range(previous.start, previousEnd))"))
            }
        }
        if let next = neighbours.next {
            let nextStart = end.addingTimeInterval(1)
            if nextStart < next.end {
                parts.append(String(localized: "period.bounds_right \(AppDate.range(nextStart, next.end))"))
            }
        }
        return parts.joined(separator: " ")
    }

    private func boundChoice(_ title: String, date: Date, isStart: Bool) -> some View {
        let selected = pickingStart == isStart
        return Button {
            pickingStart = isStart
        } label: {
            HStack(spacing: AppStyle.Spacing.xSmall) {
                Text(title)
                    .font(AppStyle.Typography.callout)
                    .foregroundStyle(AppColors.textSecondary)
                Spacer(minLength: AppStyle.Spacing.xSmall)
                Text(figures: AppDate.short(date) + " " + String(Calendar.current.component(.year, from: date)),
                     style: AppStyle.Typography.body)
                    .monospacedDigit()
                    .foregroundStyle(AppColors.textPrimary)
            }
            .padding(.horizontal, AppStyle.Spacing.small)
            .frame(height: AppPlatform.isMac ? 32 : 44)
            .background(selected ? AppColors.fillSecondary : AppColors.surfaceRaised, in: RoundedRectangle(cornerRadius: AppStyle.Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AppStyle.Radius.md, style: .continuous)
                    .strokeBorder(selected ? AppColors.accent : AppColors.borderSubtle, lineWidth: selected ? 1 : 0.5)
            }
        }
        .buttonStyle(.plain)
    }

    private func stepButton(systemImage: String, enabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 9, weight: .semibold))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandOnHover(enabled)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private func loadDrafts() {
        guard let shown else { return }
        draftStart = shown.start
        draftEnd = shown.end
    }

    /// Keeps the month the person just edited on screen when the new bounds no
    /// longer contain today. Otherwise Overview would jump to the neighbour
    /// that received today.
    private func pinIfMonthLeavesToday(start: Date, end: Date, period: Period) {
        let containsToday = now >= start && now <= end
        if containsToday {
            if period.id == calendarPeriod?.id {
                viewedPeriods.selectedID = nil
            }
        } else if viewedPeriods.selectedID == nil {
            viewedPeriods.selectedID = period.id
        }
    }

    private func saveBounds() {
        guard let shown else { return }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: min(draftStart, draftEnd))
        let endDay = calendar.startOfDay(for: max(draftStart, draftEnd))
        let end = calendar.date(byAdding: .day, value: 1, to: endDay)?.addingTimeInterval(-1) ?? endDay
        pinIfMonthLeavesToday(start: start, end: end, period: shown)
        withAnimation(AppMotion.row) {
            PeriodService.update(period: shown, startDay: draftStart, endDay: draftEnd, context: context)
        }
        draftStart = shown.start
        draftEnd = shown.end
        viewedPeriods.editingBounds = false
        viewedPeriods.confirmation = String(localized: "period.saved_bounds")
    }

    private func resetToRule() {
        guard let shown, let window = PeriodService.ruleWindow(for: shown, rule: settings.rule) else { return }
        pinIfMonthLeavesToday(start: window.start, end: window.end, period: shown)
        withAnimation(AppMotion.row) {
            PeriodService.update(
                period: shown,
                startDay: window.start,
                endDay: window.end,
                context: context,
                marksManual: false
            )
        }
        draftStart = shown.start
        draftEnd = shown.end
        viewedPeriods.editingBounds = false
        viewedPeriods.confirmation = resetConfirmation
    }

    private var resetConfirmation: String {
        switch settings.periodMode {
        case .payday:
            let day = String(localized: "period.payday_ordinal \(settings.paydayDay)")
            return String(localized: "period.reset_done_payday \(day)")
        case .fixedDays:
            return String(localized: "period.reset_done_length \(Finance.daysText(settings.fixedLengthDays))")
        }
    }
}
