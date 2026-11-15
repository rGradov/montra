import SwiftUI

struct ICloudSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var sync = SyncService.shared
    @AppStorage("montra.icloudSyncEnabled") private var syncEnabled = false

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                title: String(localized: "common.icloud_sync"),
                subtitle: syncSubtitle,
                onClose: { dismiss() }
            )

            ScrollView {
                VStack(alignment: .leading, spacing: AppStyle.Spacing.medium) {
                    InsetCard {
                        statusRow
                        InsetCardDivider()
                        valueRow(title: String(localized: "common.container"), value: SyncService.containerIdentifier)
                        InsetCardDivider()
                        valueRow(title: String(localized: "common.storage"), value: String(localized: "common.swiftdata"))
                    }

                    InsetCard {
                        HStack(alignment: .center, spacing: AppStyle.Spacing.small) {
                            VStack(alignment: .leading, spacing: AppStyle.Spacing.xxxSmall) {
                                Text(String(localized: "sync.enable_title"))
                                    .font(AppStyle.Typography.headline)
                                Text(String(localized: "sync.enable_detail"))
                                    .font(AppStyle.Typography.callout)
                                    .foregroundStyle(AppColors.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: AppStyle.Spacing.small)
                            Toggle("", isOn: $syncEnabled)
                                .labelsHidden()
                                .toggleStyle(.montraSwitch)
                        }
                        .padding(.horizontal, AppStyle.Spacing.medium)
                        .padding(.vertical, AppStyle.Spacing.small)
                    }

                    if syncEnabled,
                       ModelContainerFactory.cloudSyncAvailable,
                       !ModelContainerFactory.isUsingCloudKit,
                       !ModelContainerFactory.cloudInitFailed {
                        Text(String(localized: "sync.relaunch_hint"))
                            .font(AppStyle.Typography.callout)
                            .foregroundStyle(AppColors.statusCheckText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, AppStyle.Spacing.xxSmall)
                    }

                    Text(String(localized: "sync.settings_not_synced"))
                        .font(AppStyle.Typography.metadata)
                        .foregroundStyle(AppColors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, AppStyle.Spacing.xxSmall)
                }
                .padding(.horizontal, AppStyle.Spacing.large)
                .padding(.bottom, AppStyle.Spacing.medium)
            }
            .sheetScrollHeight(480)
            .sheetKeyboardScrolling()

            SheetFooter {
                #if os(iOS)
                SheetActionButton(title: String(localized: "common.ok")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
                #else
                Spacer(minLength: AppStyle.Spacing.small)
                Button(String(localized: "common.ok")) { dismiss() }
                    .buttonStyle(.montra(.primary))
                    .keyboardShortcut(.defaultAction)
                #endif
            }
        }
        .sheetContentFrame(width: 470, height: 580)
        .background(AppColors.surfaceBase)
        .task {
            guard ModelContainerFactory.isUsingCloudKit else { return }
            await SyncService.shared.startIfNeeded(
                provider: CloudKitProvider(identifier: SyncService.containerIdentifier)
            )
        }
    }

    private var syncSubtitle: String {
        guard syncEnabled else { return String(localized: "sync.subtitle_disabled") }
        guard ModelContainerFactory.cloudSyncAvailable else {
            return String(localized: "sync.subtitle_unavailable")
        }
        switch sync.state {
        case .ready: return String(localized: "sync.subtitle_connected")
        case .syncing: return String(localized: "sync.subtitle_checking")
        case .failed: return String(localized: "sync.subtitle_unavailable")
        case .notConfigured: return String(localized: "sync.subtitle_pending")
        }
    }

    private var syncDetail: String {
        sync.isConnected
            ? String(localized: "sync.detail_connected")
            : String(localized: "sync.detail_local")
    }

    private var syncTone: AppBadge.Tone {
        switch sync.state {
        case .ready: .accent
        case .syncing: .neutral
        case .failed: .danger
        case .notConfigured: .warning
        }
    }

    private var statusRow: some View {
        HStack(spacing: AppStyle.Spacing.small) {
            IconTile(
                symbol: sync.isConnected ? "icloud" : "icloud.slash",
                color: sync.isConnected ? AppColors.accent : AppColors.Chart.neutralTile
            )
            VStack(alignment: .leading, spacing: AppStyle.Spacing.xxxSmall) {
                Text(String(localized: "common.icloud"))
                    .font(AppStyle.Typography.headline)
                Text(syncDetail)
                    .font(AppStyle.Typography.callout)
                    .foregroundStyle(AppColors.textSecondary)
            }
            Spacer(minLength: AppStyle.Spacing.small)
            AppBadge(text: sync.state.title, tone: syncTone)
        }
        .padding(.horizontal, AppStyle.Spacing.medium)
        .padding(.vertical, AppStyle.Spacing.small)
    }

    private func valueRow(title: String, value: String) -> some View {
        HStack(spacing: AppStyle.Spacing.small) {
            Text(title)
                .font(AppStyle.Typography.body)
            Spacer(minLength: AppStyle.Spacing.small)
            Text(value)
                .font(AppStyle.Typography.callout)
                .foregroundStyle(AppColors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, AppStyle.Spacing.medium)
        .padding(.vertical, AppStyle.Spacing.small)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: AppStyle.Spacing.xSmall) {
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(AppColors.statusSafeText)
                .padding(.top, 2)
            Text(text)
                .font(AppStyle.Typography.callout)
                .foregroundStyle(AppColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, AppStyle.Spacing.medium)
        .padding(.vertical, AppStyle.Spacing.small)
    }
}
