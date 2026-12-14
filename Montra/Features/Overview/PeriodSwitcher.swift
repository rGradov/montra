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
    @Query(sort: \Operation.date) private var operations: [Operation]
    @Query(sort: \PlannedOperation.date) private var plans: [PlannedOperation]

    @State private var draftStart = Date()
    @State private var draftEnd = Date()
    /// One calendar, drawn inside the menu. A second popover would close it.
    @State private var pickingStart = true
    @State private var menuPresented = false
    @State private var editingBounds = false

    private var now: Date { .now }
    private let controlHeight = MontraButtonStyle.Size.regular.height

    private var browsable: [Period] {
        let operations = operations
        let plans = plans
        let earliest = [operations.first?.date, plans.first?.date].compactMap { $0 }.min()
        let pinned = viewedPeriods.selectedID.flatMap { id in periods.first { $0.id == id } }
        return PeriodService.browsablePeriods(in: periods, firstDate: earliest, now: now, including: pinned) {
            PeriodService.recordCount(in: $0, sortedRecords: operations, date: \.date) > 0
                || PeriodService.recordCount(in: $0, sortedRecords: plans, date: \.date) > 0
        }
    }

    /// The selected month, even after a boundary edit takes it out of the short list.
    private var shown: Period? {
        viewedPeriods.period(in: periods, now: now)
    }

    private var calendarPeriod: Period? {
        PeriodService.currentPeriod(in: periods, at: now)
    }

    var previewsMenu = false

    var body: some View {
        if previewsMenu {
            menu(periods: browsable).frame(width: 360).background(AppColors.surfaceCard)
        } else {
            capsuleBody
        }
    }

    private var capsuleBody: some View {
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
        let choices = browsable
        let selectedID = shown?.id
        let index = choices.firstIndex { $0.id == selectedID }
        let editing = menuPresented && editingBounds
        let canStepBack = !editing && index.map { $0 > 0 } == true
        let canStepForward = !editing && index.map { $0 + 1 < choices.count } == true
        return HStack(spacing: 0) {
            stepButton(systemImage: "chevron.left", enabled: canStepBack, label: String(localized: "period.previous_period")) {
                viewedPeriods.step(by: -1, through: choices, now: now)
            }

            Button {
                loadDrafts()
                editingBounds = false
                menuPresented = true
            } label: {
                Text(figures: shown?.title ?? String(localized: "common.period"), style: AppStyle.Typography.metadata)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, AppStyle.Spacing.xSmall)
                    .frame(height: controlHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandOnHover()
            .accessibilityLabel(String(localized: "period.open_period_menu"))
            .accessibilityValue(shown?.title ?? String(localized: "common.not_set"))

            stepButton(systemImage: "chevron.right", enabled: canStepForward, label: String(localized: "period.next_period")) {
                viewedPeriods.step(by: 1, through: choices, now: now)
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
        .popover(isPresented: $menuPresented, arrowEdge: .bottom) {
            menu(periods: choices)
                .environmentObject(settings)
                .environmentObject(viewedPeriods)
                .foregroundStyle(AppColors.textPrimary)
                .frame(width: 360)
                .background(AppColors.surfaceCard)
                .montraPopoverContent()
        }
    }

    @ViewBuilder
    private func menu(periods choices: [Period]) -> some View {
        if editingBounds {
            boundsPage
        } else {
            listPage(choices)
        }
    }

    private func listPage(_ choices: [Period]) -> some View {
        let selectedID = shown?.id
        let operations = operations
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(String(localized: "period.show_on_overview"))
                    .font(AppStyle.Typography.headline)
                    .foregroundStyle(AppColors.textSecondary)
                    .padding(.horizontal, AppStyle.Spacing.xSmall)
                    .padding(.top, AppStyle.Spacing.xSmall)
                    .padding(.bottom, AppStyle.Spacing.xSmall)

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
                            ForEach(choices, id: \.id) { period in
                                periodRow(period, isShown: period.id == selectedID, count: PeriodService.recordCount(in: period, sortedRecords: operations, date: \.date))
                                    .id(period.id)
                            }
                        }
                        .padding(.bottom, AppStyle.Spacing.xxSmall)
                    }
                    .frame(maxHeight: min(304, CGFloat(choices.count) * 46 + AppStyle.Spacing.xxSmall))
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
                    systemImage: "slider.horizontal.3",
                    enabled: shown != nil
                ) {
                    loadDrafts()
                    editingBounds = true
                }

                if shown?.id != calendarPeriod?.id {
                    menuButton(String(localized: "period.go_to_current"), systemImage: "arrow.uturn.backward") {
                        viewedPeriods.showCurrent()
                        menuPresented = false
                    }
                }
            }
            .padding(AppStyle.Spacing.xxSmallPlus)
        }
    }

    private func periodRow(_ period: Period, isShown: Bool, count: Int) -> some View {
        var details = [Finance.daysText(period.days), Finance.operationsCountText(count)]
        if PeriodService.isShifted(period, rule: settings.rule) {
            details.append(String(localized: "period.shifted"))
        }
        let titleStyle = isShown ? AppStyle.Typography.body.weight(.semibold) : AppStyle.Typography.body
        return Button {
            viewedPeriods.show(period, among: periods, now: now)
            menuPresented = false
        } label: {
            HStack(spacing: AppStyle.Spacing.xSmall) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: AppStyle.Spacing.xSmall) {
                        Text(figures: period.title, style: titleStyle)
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(1)
                        if period.contains(now) {
                            Text(String(localized: "common.current"))
                                .font(AppStyle.Typography.metadata)
                                .foregroundStyle(AppColors.textSecondary)
                        }
                    }
                    Text(figures: details.joined(separator: " · "),
                         style: AppStyle.Typography.metadata)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: AppStyle.Spacing.xSmall)

                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(AppColors.textPrimary)
                    .frame(width: 12)
                    .opacity(isShown ? 1 : 0)
                    .accessibilityHidden(!isShown)
            }
            .padding(.horizontal, AppStyle.Spacing.xSmall)
            .frame(height: 45)
            .contentShape(Rectangle())
        }
        .buttonStyle(PeriodMenuButtonStyle(selected: isShown))
        .focusEffectDisabled()
        .pointingHandOnHover()
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }

    private func menuButton(
        _ title: String,
        systemImage: String? = nil,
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
            .frame(height: AppPlatform.isMac ? 32 : 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PeriodMenuButtonStyle())
        .focusEffectDisabled()
        .pointingHandOnHover(enabled)
        .disabled(!enabled)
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
                systemImage: "chevron.left"
            ) {
                editingBounds = false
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
                    .strokeBorder(selected ? AppColors.textSecondary : AppColors.borderSubtle, lineWidth: selected ? 1 : 0.5)
            }
        }
        .buttonStyle(.plain)
    }

    private func stepButton(systemImage: String, enabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 9, weight: .semibold))
                .frame(width: 22, height: controlHeight)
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
        editingBounds = false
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
        editingBounds = false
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

/// Pointer movement and keyboard focus affect only the individual button.
private struct PeriodMenuButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        LabelContent(configuration: configuration, selected: selected)
    }

    private struct LabelContent: View {
        let configuration: ButtonStyle.Configuration
        let selected: Bool
        @State private var hovering = false
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: AppStyle.Radius.md, style: .continuous)
            configuration.label
                .background(fill, in: shape)
                .overlay { shape.strokeBorder(focused ? AppColors.textSecondary : .clear, lineWidth: 1) }
                .onHover { hovering = $0 }
        }

        private var fill: Color {
            if configuration.isPressed { return AppColors.fillSecondaryPressed }
            if hovering && enabled { return AppColors.fillSecondaryHover }
            return selected ? AppColors.fillSecondary : .clear
        }
    }
}
