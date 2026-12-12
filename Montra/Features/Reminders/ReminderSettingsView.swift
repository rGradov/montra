#if os(macOS)
import ServiceManagement
import SwiftData
import SwiftUI
import UserNotifications

struct ReminderSettingsView: View {
    var showsLoginItem = false

    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @State private var authorization: UNAuthorizationStatus = .notDetermined
    @State private var loginStatus: SMAppService.Status = .notRegistered
    @State private var loginError = false
    @State private var permissionError = false

    private var hasPersistentStore: Bool {
        context.container.configurations.allSatisfy { !$0.isStoredInMemoryOnly }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppStyle.Spacing.xxSmallPlus) {
            Text("reminders.settings.title")
                .font(AppStyle.Typography.metadataEmphasis)
                .foregroundStyle(AppColors.textSecondary)
                .padding(.horizontal, AppStyle.Spacing.xxSmall)
                .accessibilityAddTraits(.isHeader)

            InsetCard {
                reminder(
                    String(localized: "reminders.settings.overdue"),
                    caption: String(localized: "reminders.settings.overdue_caption"),
                    enabled: $settings.reminderSettings.overdueEnabled,
                    time: $settings.reminderSettings.overdueTime
                )
                InsetCardDivider()
                reminder(
                    String(localized: "reminders.settings.inactivity"),
                    caption: String(localized: "reminders.settings.inactivity_caption"),
                    enabled: $settings.reminderSettings.inactivityEnabled,
                    time: $settings.reminderSettings.inactivityTime
                )

                if settings.reminderSettings.overdueEnabled || settings.reminderSettings.inactivityEnabled {
                    if authorization == .denied {
                        InsetCardDivider()
                        row(String(localized: "reminders.settings.denied")) {
                            Button(String(localized: "reminders.settings.open_system")) {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                    openURL(url)
                                }
                            }
                            .buttonStyle(.montra(.secondary, size: .small))
                        }
                    } else if authorization == .notDetermined && hasPersistentStore {
                        InsetCardDivider()
                        row(String(localized: "reminders.settings.permission_needed")) {
                            Button(String(localized: "reminders.settings.allow")) {
                                Task { await requestPermission() }
                            }
                            .buttonStyle(.montra(.secondary, size: .small))
                        }
                    }
                }

                if showsLoginItem {
                    InsetCardDivider()
                    row(
                        String(localized: "reminders.settings.login"),
                        caption: String(localized: "reminders.settings.login_caption")
                    ) {
                        reminderSwitch(
                            String(localized: "reminders.settings.login"),
                            isOn: Binding(
                                get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                                set: updateLoginItem
                            )
                        )
                        .disabled(!hasPersistentStore)
                    }
                    if loginStatus == .requiresApproval {
                        InsetCardDivider()
                        row(String(localized: "reminders.settings.login_approval")) {
                            Button(String(localized: "reminders.settings.open_system")) {
                                SMAppService.openSystemSettingsLoginItems()
                            }
                            .buttonStyle(.montra(.secondary, size: .small))
                        }
                    }
                }
            }

            if showsLoginItem {
                Text("reminders.settings.quit_caption")
                    .font(AppStyle.Typography.callout)
                    .foregroundStyle(AppColors.textSecondary)
                    .padding(.horizontal, AppStyle.Spacing.xxSmall)
            }
        }
        .task { await refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshStatus() }
        }
        .alert("reminders.settings.login_error", isPresented: $loginError) {
            Button("common.ok", role: .cancel) {}
        }
        .alert("reminders.settings.permission_error", isPresented: $permissionError) {
            Button("common.ok", role: .cancel) {}
        }
    }

    private func reminder(_ title: String, caption: String, enabled: Binding<Bool>, time: Binding<String>) -> some View {
        row(title, caption: caption) {
            if enabled.wrappedValue {
                DatePicker(
                    String(localized: "reminders.settings.time \(title)"),
                    selection: timeBinding(time),
                    displayedComponents: .hourAndMinute
                )
                .labelsHidden()
            }
            reminderSwitch(title, isOn: Binding(
                get: { enabled.wrappedValue },
                set: { value in
                    enabled.wrappedValue = value
                    if value { Task { await requestPermission() } }
                }
            ))
        }
    }

    private func row<Control: View>(
        _ title: String, caption: String? = nil, @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: AppStyle.Spacing.medium) {
            VStack(alignment: .leading, spacing: AppStyle.Spacing.xxxSmall) {
                Text(title)
                    .font(AppStyle.Typography.body)
                if let caption {
                    Text(caption)
                        .font(AppStyle.Typography.callout)
                        .foregroundStyle(AppColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.horizontal, AppStyle.Spacing.medium)
        .padding(.vertical, AppStyle.Spacing.small)
    }

    private func reminderSwitch(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .labelsHidden()
            .toggleStyle(.montraSwitch)
            .accessibilityLabel(title)
    }

    private func timeBinding(_ time: Binding<String>) -> Binding<Date> {
        Binding {
            ReminderSchedule.fireDate(on: .now, time: time.wrappedValue, calendar: .current) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            time.wrappedValue = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
    }

    private func refreshStatus() async {
        guard hasPersistentStore else { return }
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        loginStatus = SMAppService.mainApp.status
    }

    private func requestPermission() async {
        guard hasPersistentStore else { return }
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            do {
                _ = try await center.requestAuthorization(options: [.alert, .sound])
            } catch {
                permissionError = true
            }
        }
        await refreshStatus()
        NotificationCenter.default.post(name: .montraReminderPermissionChanged, object: nil)
    }

    private func updateLoginItem(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginError = true
        }
        loginStatus = SMAppService.mainApp.status
    }
}
#endif
