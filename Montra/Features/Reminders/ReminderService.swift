#if os(macOS)
import AppKit
import Combine
import os
import SwiftData
import UserNotifications

extension Notification.Name {
    static let montraReminderPermissionChanged = Notification.Name("montra.reminderPermissionChanged")
}

@MainActor
final class ReminderService: NSObject, UNUserNotificationCenterDelegate {
    private let container: ModelContainer
    private let settings: SettingsStore
    private let center = UNUserNotificationCenter.current()
    private let logger = Logger(subsystem: "app.finance.montra", category: "reminders")
    private var subscriptions = Set<AnyCancellable>()
    private var refreshTimer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var needsRefresh = false
    private let prefix = "montra.reminder."

    init(container: ModelContainer, settings: SettingsStore) {
        self.container = container
        self.settings = settings
    }

    func start() {
        center.delegate = self
        settings.$reminderSettings.dropFirst().sink { [weak self] _ in
            self?.refresh()
        }.store(in: &subscriptions)
        SyncService.shared.$importEpoch.dropFirst().sink { [weak self] _ in
            self?.refresh()
        }.store(in: &subscriptions)

        for name in [.montraReminderPermissionChanged, ModelContext.didSave, .NSCalendarDayChanged, .NSSystemTimeZoneDidChange,
                     NSApplication.didBecomeActiveNotification, NSNotification.Name.NSSystemClockDidChange] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &subscriptions)
        }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        refresh()
    }

    private func refresh() {
        needsRefresh = true
        guard refreshTask == nil else { return }
        refreshTask = Task {
            while needsRefresh {
                needsRefresh = false
                do {
                    try await reconcile()
                } catch {
                    scheduleRefresh(at: .now.addingTimeInterval(60))
                    logger.error("Could not update local reminders: \(error.localizedDescription, privacy: .private)")
                }
            }
            refreshTask = nil
        }
    }

    private func reconcile() async throws {
        let pending = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(prefix) }
        let authorization = await center.notificationSettings().authorizationStatus
        let allowed = authorization == .authorized || authorization == .provisional
        let calendar = Calendar.current
        let now = Date.now
        let desired = allowed ? try requests(now: now, calendar: calendar) : []
        let desiredIDs = Set(desired.map(\.identifier))
        let obsolete = pending.filter { !desiredIDs.contains($0.identifier) }
        if !obsolete.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: obsolete.map(\.identifier))
        }
        let existing = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })
        for request in desired {
            let previous = existing[request.identifier]
            let nextDate = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
            guard let nextDate, nextDate > .now else { continue }
            if previous?.content.title == request.content.title,
               previous?.content.body == request.content.body,
               (previous?.trigger as? UNCalendarNotificationTrigger)?.dateComponents ==
                    (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents { continue }
            try await center.add(request)
        }

        let preferences = settings.reminderSettings
        if allowed && (preferences.overdueEnabled || preferences.inactivityEnabled) {
            let tomorrow = calendar.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(3600)
            let inactivity = desired.first { $0.identifier.hasPrefix(prefix + "inactivity.") }
            let dailyFire = (inactivity?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
            let nextRefresh = min(tomorrow, dailyFire ?? tomorrow)
            scheduleRefresh(at: nextRefresh.addingTimeInterval(2))
        } else {
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
    }

    private func scheduleRefresh(at date: Date) {
        refreshTimer?.invalidate()
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func requests(now: Date, calendar: Calendar) throws -> [UNNotificationRequest] {
        let preferences = settings.reminderSettings
        let context = ModelContext(container)
        var scheduled: [ReminderSchedule.Request] = []
        if preferences.overdueEnabled {
            let expense = OperationKind.expense.rawValue
            let plans = try context.fetch(FetchDescriptor<PlannedOperation>(
                predicate: #Predicate { $0.linkedOperationID == nil && $0.kindRaw == expense }
            ))
            scheduled = ReminderSchedule.overdue(
                dueDates: plans.map(\.date), time: preferences.overdueTime, now: now, calendar: calendar
            )
        }
        if preferences.inactivityEnabled {
            let today = calendar.startOfDay(for: now)
            if let end = calendar.date(byAdding: .day, value: 2, to: today) {
                let operations = try context.fetch(FetchDescriptor<Operation>(
                    predicate: #Predicate { $0.date >= today && $0.date < end }
                ))
                if let reminder = ReminderSchedule.inactivity(
                    operationDates: operations.map(\.date), time: preferences.inactivityTime,
                    now: now, calendar: calendar
                ) {
                    scheduled.append(reminder)
                }
            }
        }
        return scheduled.map { reminder in
            let content = UNMutableNotificationContent()
            let identifier: String
            switch reminder.kind {
            case .overdue(let count):
                content.title = String(localized: "reminders.overdue.title")
                content.body = String(localized: "reminders.overdue.body \(count)")
                identifier = "overdue"
            case .inactivity:
                content.title = String(localized: "reminders.inactivity.title")
                content.body = String(localized: "reminders.inactivity.body")
                identifier = "inactivity"
            }
            content.sound = .default
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
            components.calendar = calendar
            components.timeZone = calendar.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            return UNNotificationRequest(
                identifier: prefix + identifier + "." + String(Int(reminder.date.timeIntervalSince1970)),
                content: content, trigger: trigger
            )
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
#endif
