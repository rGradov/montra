#if os(macOS)
import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct PeriodStoryEntry: View {
    @Query(sort: \Period.end, order: .reverse) private var periods: [Period]
    @Query private var operations: [Operation]
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var rates: RateStore
    @EnvironmentObject private var viewedPeriods: ViewedPeriodStore
    @AppStorage("analytics.hiddenCategoryIDs") private var hiddenRaw = ""
    @State private var now = Date.now
    @State private var showing = false

    /// The month on the Overview. A closed month is recapped through its last day.
    private var shown: Period? {
        viewedPeriods.period(in: periods, now: now)
    }

    private var calendarPeriod: Period? {
        PeriodRecap.current(in: periods, now: now)
    }

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("story.title").font(.headline)
                    if let shown {
                        Text(AppDate.range(shown.start, shown.end))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AppColors.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppColors.textSecondary)
            }
            .foregroundStyle(AppColors.textPrimary)
            .padding(12)
            .background(AppColors.fillSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(shown == nil)
        .accessibilityLabel(String(localized: "story.title"))
        .sheet(isPresented: $showing) {
            if let shown {
                TimelineView(.everyMinute) { timeline in
                    let recapNow = PeriodRecap.clock(for: shown, now: timeline.date)
                    PeriodStoryViewer(
                        recap: PeriodRecap(
                            period: shown,
                            operations: operations,
                            currency: settings.primaryCurrency,
                            rates: rates.rates,
                            hiddenCategories: PeriodRecap.hiddenCategories(hiddenRaw),
                            now: recapNow
                        ),
                        masked: settings.hideBalances
                    )
                }
                .id(shown.id)
            }
        }
        .task(id: calendarPeriod?.end) {
            now = .now
            guard let end = calendarPeriod?.end else { return }
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow + 1)))
            if !Task.isCancelled { now = .now }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            now = .now
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            now = .now
        }
    }
}

struct PeriodStoryViewer: View {
    let recap: PeriodRecap
    let masked: Bool
    /// A still for snapshots. Playback, the key monitor, and the clock stay off.
    var settledScene: StoryScene?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var index = 0
    @State private var reveal = 0.0
    @State private var direction = 1
    @State private var started = Date()
    @State private var pausedAt: Date?
    @State private var panelOpen = false
    @State private var pausedForPanel = false
    @State private var selected: StoryScene = .income
    @State private var error: String?
    @State private var keyMonitor: Any?
    @State private var anchor = NSView()
    @State private var shareDelegate = StoryShareDelegate()

    private var scenes: [StoryScene] { StorySequence.scenes(for: recap) }
    private var scene: StoryScene { scenes.indices.contains(index) ? scenes[index] : .cover }
    private var playing: Bool {
        settledScene == nil && !reduceMotion && pausedAt == nil && !panelOpen && scene != .share
    }

    init(recap: PeriodRecap, masked: Bool, settledScene: StoryScene? = nil) {
        self.recap = recap
        self.masked = masked
        self.settledScene = settledScene
        let scenes = StorySequence.scenes(for: recap)
        let initial = settledScene.flatMap { scenes.firstIndex(of: $0) } ?? 0
        _index = State(initialValue: initial)
        _reveal = State(initialValue: settledScene == nil ? 0 : 1)
        let exportable = StorySequence.exportable(scenes)
        _selected = State(initialValue: exportable.first { $0 != .cover && $0 != .empty } ?? exportable.first ?? .cover)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !playing)) { timeline in
            sheet(progress: fraction(at: timeline.date))
        }
        .frame(width: 1040, height: 680)
        .task(id: index) { await revealScene() }
        .task(id: autoplayID) { await autoplay() }
        .onAppear(perform: installKeys)
        .onDisappear(perform: removeKeys)
        .onChange(of: scenes.map(\.rawValue).joined(separator: ",")) { _, _ in
            if index >= scenes.count { index = max(0, scenes.count - 1) }
            let exportable = StorySequence.exportable(scenes)
            if !exportable.contains(selected) { selected = exportable.first ?? .cover }
        }
        .alert(String(localized: "story.export_error"), isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private var autoplayID: String {
        "\(index)-\(playing)-\(reduceMotion)-\(settledScene == nil)"
    }

    private func sheet(progress: Double) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                progressBar(progress)
                closeButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
            ZStack {
                ZStack {
                    sceneBody
                        .id(index)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(x: CGFloat(direction) * 72)),
                            removal: .opacity.combined(with: .offset(x: CGFloat(direction) * -56))
                        ))
                }
                .animation(motion(0.42), value: index)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                if scene != .share { tapZones }
            }
            if scene != .share {
                footer
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
            }
        }
        .background(AppColors.surfaceCard)
    }

    private func progressBar(_ progress: Double) -> some View {
        HStack(spacing: 5) {
            ForEach(Array(scenes.enumerated()), id: \.offset) { offset, _ in
                Capsule(style: .continuous)
                    .fill(AppColors.textPrimary.opacity(0.28))
                    .overlay(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(AppColors.textPrimary)
                            .scaleEffect(x: max(0.001, segment(offset, progress: progress)), anchor: .leading)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 3)
            }
        }
        .accessibilityHidden(true)
    }

    private func segment(_ offset: Int, progress: Double) -> Double {
        if offset < index { return 1 }
        if offset > index { return 0 }
        if settledScene != nil || reduceMotion { return 1 }
        return progress
    }

    @ViewBuilder
    private var sceneBody: some View {
        if scene == .share {
            PeriodStoryShare(
                recap: recap,
                masked: masked,
                scenes: StorySequence.exportable(scenes),
                selected: selected,
                anchor: anchor,
                onSelect: { selected = $0 },
                onShare: share,
                onCopy: copyImage,
                onSave: save,
                onReplay: { move(to: 0) }
            )
        } else {
            PeriodStoryPoster(
                recap: recap,
                scene: scene,
                masked: masked,
                reveal: reveal,
                layout: .stage,
                onAdvance: scene == .cover ? { move(to: index + 1) } : nil
            )
        }
    }

    private var tapZones: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: proxy.size.width * 0.25)
                    .onTapGesture { move(by: -1) }
                    .accessibilityLabel(String(localized: "story.previous"))
                Spacer(minLength: 0)
                    .allowsHitTesting(false)
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: proxy.size.width * 0.25)
                    .onTapGesture { move(by: 1) }
                    .accessibilityLabel(String(localized: "story.next"))
            }
        }
        .padding(.bottom, 8)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: 28, height: 28)
                .background(AppColors.fillSecondary, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "story.close"))
    }

    private var footer: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Text(AppDate.range(recap.period.start, recap.period.end))
                Text("·")
                Text("story.by_mori")
                MontraArtwork(size: 16)
                Text("common.montra")
            }
            .font(AppFonts.onest(size: 13, weight: .medium))
            .foregroundStyle(AppColors.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 12)
            HStack(spacing: 2) {
                transport("chevron.left", "story.previous", enabled: index > 0) { move(by: -1) }
                transport(pausedAt == nil ? "pause.fill" : "play.fill", pausedAt == nil ? "story.pause" : "story.play", enabled: !reduceMotion) {
                    togglePause()
                }
                transport("chevron.right", "story.next", enabled: index < scenes.count - 1) { move(by: 1) }
            }
        }
    }

    private func transport(_ symbol: String, _ label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? AppColors.textPrimary : AppColors.textTertiary)
        .disabled(!enabled)
        .accessibilityLabel(Text(label))
    }

    private func fraction(at now: Date) -> Double {
        guard playing else { return scene == .share ? 1 : (reduceMotion || settledScene != nil ? 1 : min(1, elapsed(at: pausedAt ?? now) / StorySequence.duration(scene))) }
        let duration = StorySequence.duration(scene)
        guard duration.isFinite, duration > 0 else { return 1 }
        return min(1, elapsed(at: now) / duration)
    }

    private func elapsed(at now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince(started))
    }

    private func revealScene() async {
        guard settledScene == nil, !reduceMotion else {
            reveal = 1
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { reveal = 0 }
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(AppMotion.heroFlight(duration: 1.55)) {
            reveal = 1
        }
    }

    private func autoplay() async {
        guard playing else { return }
        let remaining = StorySequence.duration(scene) - elapsed(at: .now)
        if remaining > 0 {
            do { try await Task.sleep(for: .seconds(remaining)) }
            catch { return }
        }
        guard !Task.isCancelled, playing else { return }
        move(by: 1)
    }

    private func move(by delta: Int) {
        move(to: index + delta)
    }

    private func move(to next: Int) {
        guard scenes.indices.contains(next), next != index else { return }
        direction = next > index ? 1 : -1
        withAnimation(motion(0.42)) { index = next }
        started = .now
        if pausedAt != nil { pausedAt = .now }
    }

    private func togglePause() {
        guard !reduceMotion, scene != .share else { return }
        if let pausedAt {
            started = started.addingTimeInterval(Date().timeIntervalSince(pausedAt))
            self.pausedAt = nil
        } else {
            pausedAt = .now
        }
    }

    private func pauseForPanel() {
        panelOpen = true
        guard pausedAt == nil else { return }
        pausedAt = .now
        pausedForPanel = true
    }

    private func resumeAfterPanel() {
        panelOpen = false
        guard pausedForPanel, let pausedAt else {
            pausedForPanel = false
            return
        }
        started = started.addingTimeInterval(Date().timeIntervalSince(pausedAt))
        self.pausedAt = nil
        pausedForPanel = false
    }

    private func poster(_ scene: StoryScene) -> PeriodStoryPoster {
        PeriodStoryPoster(recap: recap, scene: scene, masked: masked, reveal: 1, layout: .card)
    }

    private func share() {
        guard let data = poster(selected).pngData(scheme: scheme), let image = NSImage(data: data) else {
            error = String(localized: "story.export_error")
            return
        }
        pauseForPanel()
        let picker = NSSharingServicePicker(items: [image])
        shareDelegate.onFinish = { resumeAfterPanel() }
        picker.delegate = shareDelegate
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    private func copyImage() {
        guard let data = poster(selected).pngData(scheme: scheme) else {
            error = String(localized: "story.export_error")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
    }

    private func save() {
        pauseForPanel()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let day = recap.period.start.formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "Montra-\(day)-\(selected.rawValue).png"
        let poster = poster(selected)
        let scheme = scheme
        panel.begin { response in
            defer { resumeAfterPanel() }
            guard response == .OK, let url = panel.url else { return }
            do {
                guard let data = poster.pngData(scheme: scheme) else {
                    error = String(localized: "story.export_error")
                    return
                }
                try data.write(to: url, options: .atomic)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func installKeys() {
        guard settledScene == nil, keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !event.isARepeat, !panelOpen else { return event }
            switch event.keyCode {
            case 123:
                move(by: -1)
                return nil
            case 124:
                move(by: 1)
                return nil
            case 49:
                togglePause()
                return nil
            case 53:
                dismiss()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeys() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func motion(_ duration: TimeInterval) -> Animation? {
        reduceMotion || settledScene != nil ? nil : AppMotion.heroFlight(duration: duration)
    }
}

private struct PeriodStoryShare: View {
    let recap: PeriodRecap
    let masked: Bool
    let scenes: [StoryScene]
    let selected: StoryScene
    let anchor: NSView
    let onSelect: (StoryScene) -> Void
    let onShare: () -> Void
    let onCopy: () -> Void
    let onSave: () -> Void
    let onReplay: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 36) {
            PeriodStoryPoster(recap: recap, scene: selected, masked: masked, reveal: 1, layout: .card)
                .frame(width: 300, height: 375)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 18, y: 10)
                .id(selected)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            VStack(alignment: .leading, spacing: 16) {
                Text("story.share.title")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(AppColors.textPrimary)
                Text("story.share.body")
                    .font(AppFonts.onest(size: 14))
                    .foregroundStyle(AppColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(scenes, id: \.self) { scene in
                            Button { onSelect(scene) } label: {
                                thumbnail(scene)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(sceneTitle(scene)))
                        }
                    }
                    .padding(.vertical, 2)
                }
                HStack(spacing: 8) {
                    Button(action: onShare) {
                        Label("story.share.action", systemImage: "square.and.arrow.up")
                            .font(AppFonts.onest(size: 13, weight: .semibold))
                            .foregroundStyle(AppColors.onActionPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(AppColors.actionPrimary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .background(StoryShareAnchor(view: anchor))
                    Button(action: onCopy) {
                        Text("story.copy")
                            .font(AppFonts.onest(size: 13, weight: .semibold))
                            .foregroundStyle(AppColors.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(AppColors.fillSecondary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Button(action: onSave) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppColors.textPrimary)
                            .frame(width: 36, height: 32)
                            .background(AppColors.fillSecondary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "story.export"))
                }
                Button(action: onReplay) {
                    Label("story.replay", systemImage: "arrow.counterclockwise")
                        .font(AppFonts.onest(size: 13, weight: .medium))
                        .foregroundStyle(AppColors.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 420, alignment: .leading)
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func thumbnail(_ scene: StoryScene) -> some View {
        let scale = 72.0 / 360.0
        return PeriodStoryPoster(recap: recap, scene: scene, masked: masked, reveal: 1, layout: .card)
            .frame(width: 360, height: 450)
            .scaleEffect(scale)
            .frame(width: 360 * scale, height: 450 * scale)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(scene == selected ? AppColors.textPrimary : AppColors.borderSubtle, lineWidth: scene == selected ? 2 : 1)
            }
            .padding(2)
    }

    private func sceneTitle(_ scene: StoryScene) -> LocalizedStringKey {
        switch scene {
        case .cover: "story.title"
        case .income: "story.income"
        case .expenses: "story.expenses"
        case .largest: "story.largest"
        case .savings: "story.saved"
        case .empty: "story.empty"
        case .share: "story.share.title"
        }
    }
}

private struct StoryShareAnchor: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class StoryShareDelegate: NSObject, NSSharingServicePickerDelegate {
    var onFinish: () -> Void = {}

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        onFinish()
    }
}
#endif
