#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum YearScene: String, Equatable, Hashable, CaseIterable {
    case cover, top, heaviest, largest, richest, typical, saved, share
}

enum YearSequence {
    /// Cover first, share last. A frame with nothing to say is left out.
    /// An empty year has no story at all, so the plaque stays hidden.
    static func scenes(for recap: YearRecap) -> [YearScene] {
        var scenes: [YearScene] = []
        if !recap.categories.isEmpty { scenes.append(.top) }
        if recap.heaviest != nil { scenes.append(.heaviest) }
        if recap.largest != nil { scenes.append(.largest) }
        if recap.richest != nil { scenes.append(.richest) }
        if recap.typical > 0, let heaviest = recap.heaviest, heaviest.amount > 0 {
            scenes.append(.typical)
        }
        if recap.saved != 0 { scenes.append(.saved) }
        guard !scenes.isEmpty else { return [] }
        return [.cover] + scenes + [.share]
    }

    static func exportable(_ scenes: [YearScene]) -> [YearScene] {
        scenes.filter { $0 != .share }
    }

    static func duration(_ scene: YearScene) -> TimeInterval {
        switch scene {
        case .cover: 3.2
        case .share: .infinity
        default: 5.5
        }
    }
}

/// A money figure that counts in place. Digit columns, grouping marks, and the
/// currency symbol stay on the characters of the final string. Leading zeros
/// are invisible, so the row never grows while the number arrives.
enum YearFigures {
    struct Glyph: Equatable {
        let text: String
        let visible: Bool
        let isDigit: Bool
    }

    static func moneyGlyphs(amount: Decimal, progress: Double, currency: Currency) -> [Glyph] {
        let final = MoneyFormat.string(abs(amount), currency: currency, masked: false)
        let shown = MoneyFormat.string(abs(amount) * Decimal(smooth(progress)), currency: currency, masked: false)
        return glyphs(final: final, shownDigits: Array(shown.filter(\.isNumber)))
    }

    /// The year on the cover. Same column rule as a money figure, without a currency.
    static func yearGlyphs(year: Int, progress: Double) -> [Glyph] {
        let final = String(year)
        let shown = String(Int((Double(year) * smooth(progress)).rounded(.down)))
        return glyphs(final: final, shownDigits: Array(shown.filter(\.isNumber)))
    }

    static func glyphs(final: String, shownDigits: [Character]) -> [Glyph] {
        let chars = Array(final)
        let digitCount = chars.filter(\.isNumber).count
        var digits = Array(shownDigits)
        if digits.count < digitCount {
            digits = Array(repeating: "0", count: digitCount - digits.count) + digits
        } else if digits.count > digitCount {
            digits = Array(digits.suffix(digitCount))
        }
        var index = 0
        var stillLeading = true
        return chars.map { char in
            if char.isNumber, index < digits.count {
                let glyph = digits[index]
                index += 1
                let visible = !(stillLeading && glyph == "0")
                if glyph != "0" { stillLeading = false }
                return Glyph(text: String(glyph), visible: visible, isDigit: true)
            }
            return Glyph(text: String(char), visible: true, isDigit: false)
        }
    }

    private static func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

struct YearStoryViewer: View {
    let recap: YearRecap
    let masked: Bool
    var settledScene: YearScene?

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
    @State private var selected: YearScene = .cover
    @State private var error: String?
    @State private var keyMonitor: Any?
    @State private var anchor = NSView()
    @State private var shareDelegate = StoryShareDelegate()

    private var scenes: [YearScene] { YearSequence.scenes(for: recap) }
    private var scene: YearScene { scenes.indices.contains(index) ? scenes[index] : .cover }
    private var playing: Bool {
        settledScene == nil && !reduceMotion && pausedAt == nil && !panelOpen && scene != .share
    }

    init(recap: YearRecap, masked: Bool, settledScene: YearScene? = nil) {
        self.recap = recap
        self.masked = masked
        self.settledScene = settledScene
        let scenes = YearSequence.scenes(for: recap)
        let initial = settledScene.flatMap { scenes.firstIndex(of: $0) } ?? 0
        _index = State(initialValue: initial)
        _reveal = State(initialValue: settledScene == nil ? 0 : 1)
        let exportable = YearSequence.exportable(scenes)
        _selected = State(initialValue: exportable.first { $0 != .cover } ?? exportable.first ?? .cover)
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
            .overlay { if scene != .share { tapZones } }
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
            YearStoryShare(
                recap: recap,
                masked: masked,
                scenes: YearSequence.exportable(scenes),
                selected: selected,
                anchor: anchor,
                onSelect: { selected = $0 },
                onShare: share,
                onCopy: copyImage,
                onSave: save,
                onReplay: { move(to: 0) }
            )
        } else {
            YearStoryPoster(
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
                Text(AppDate.range(recap.rangeStart, recap.rangeEnd))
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
        guard playing else {
            return scene == .share ? 1 : (reduceMotion || settledScene != nil ? 1 : min(1, elapsed(at: pausedAt ?? now) / YearSequence.duration(scene)))
        }
        let duration = YearSequence.duration(scene)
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
        withAnimation(AppMotion.heroFlight(duration: 1.55)) { reveal = 1 }
    }

    private func autoplay() async {
        guard playing else { return }
        let remaining = YearSequence.duration(scene) - elapsed(at: .now)
        if remaining > 0 {
            do { try await Task.sleep(for: .seconds(remaining)) }
            catch { return }
        }
        guard !Task.isCancelled, playing else { return }
        move(by: 1)
    }

    private func move(by delta: Int) { move(to: index + delta) }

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

    private func poster(_ scene: YearScene) -> YearStoryPoster {
        YearStoryPoster(recap: recap, scene: scene, masked: masked, reveal: 1, layout: .card)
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
        panel.nameFieldStringValue = "Montra-\(recap.year)-\(selected.rawValue).png"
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

struct YearStoryPoster: View, Animatable {
    let recap: YearRecap
    let scene: YearScene
    let masked: Bool
    var reveal: Double
    var layout: StoryLayout
    var onAdvance: (() -> Void)? = nil

    var animatableData: Double {
        get { reveal }
        set { reveal = newValue }
    }

    private static let posterSize = CGSize(width: 360, height: 450)
    /// `AppMotion.number` is 0.45s. The scene reveal runs for 1.55s.
    private static let countSpan = 0.45 / 1.55

    @MainActor
    func pngData(scheme: ColorScheme) -> Data? {
        let previous = NSApp.appearance
        NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        defer { NSApp.appearance = previous }
        let content = YearStoryPoster(recap: recap, scene: scene, masked: masked, reveal: 1, layout: .card)
            .environment(\.colorScheme, scheme)
            .frame(width: Self.posterSize.width, height: Self.posterSize.height)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        renderer.proposedSize = ProposedViewSize(Self.posterSize)
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                AppColors.surfaceCard
                if scene == .cover {
                    cover(in: size)
                } else if scene != .share {
                    stat(in: size)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func stat(in size: CGSize) -> some View {
        let card = layout == .card
        return Group {
            if card {
                VStack(spacing: 0) {
                    mosaic(in: CGSize(width: size.width, height: size.height * 0.42))
                        .frame(height: size.height * 0.42)
                        .clipped()
                    VStack(alignment: .leading, spacing: size.height * 0.02) {
                        copy(width: size.width)
                        Spacer(minLength: 0)
                        attribution(compact: true)
                    }
                    .padding(.horizontal, size.width * 0.07)
                    .padding(.vertical, size.height * 0.045)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                HStack(spacing: 28) {
                    mosaic(in: CGSize(width: size.width * 0.46, height: size.height))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    copy(width: size.width * 0.42)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 8)
            }
        }
    }

    private func cover(in size: CGSize) -> some View {
        ZStack {
            mosaic(in: size)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                coverCard(width: min(size.width * 0.72, 460))
                    .scaleEffect(0.94 + 0.06 * smooth(reveal / 0.7))
                    .opacity(smooth(reveal / 0.55))
                Spacer(minLength: 0)
                if layout == .card {
                    attribution(compact: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 16)
                        .opacity(smooth((reveal - 0.35) / 0.4))
                }
            }
        }
    }

    private func coverCard(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                MoriStillLayer(size: layout == .card ? 44 : 58)
                VStack(alignment: .leading, spacing: 2) {
                    Text("year.cover.eyebrow")
                        .font(AppFonts.onest(size: 12, weight: .semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(AppColors.Chart.teal)
                    Text("common.montra")
                        .font(AppFonts.onest(size: 13, weight: .medium))
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
            Text("year.plaque.title")
                .font(.system(size: min(width * 0.1, 36), weight: .bold, design: .rounded))
                .foregroundStyle(AppColors.textPrimary)
            yearDigits(size: min(width * 0.16, 64))
            Text("year.cover.subtitle")
                .font(AppFonts.onest(size: 14))
                .foregroundStyle(AppColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(smooth((reveal - 0.4) / 0.3))
            if onAdvance != nil {
                Button { onAdvance?() } label: {
                    HStack(spacing: 6) {
                        Text("story.cover.start")
                        Image(systemName: "arrow.right")
                    }
                    .font(AppFonts.onest(size: 14, weight: .semibold))
                    .foregroundStyle(AppColors.onActionPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(AppColors.actionPrimary, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: width, alignment: .leading)
        .background(AppColors.surfaceCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 24, y: 12)
    }

    @ViewBuilder
    private func copy(width: CGFloat) -> some View {
        let numberSize = min(max(width * 0.16, 32), layout == .card ? 44 : 68)
        VStack(alignment: .leading, spacing: layout == .card ? 8 : 12) {
            switch scene {
            case .top:
                topCopy(numberSize: numberSize * 0.62)
            case .heaviest:
                dayCopy(
                    eyebrow: String(localized: "year.heaviest"),
                    fact: recap.heaviest,
                    tone: .expense,
                    numberSize: numberSize,
                    showsCategory: true
                )
            case .largest:
                largestCopy(numberSize: numberSize)
            case .richest:
                dayCopy(
                    eyebrow: String(localized: "year.richest"),
                    fact: recap.richest,
                    tone: .income,
                    numberSize: numberSize
                )
            case .typical:
                typicalCopy(numberSize: numberSize * 0.72)
            case .saved:
                savedCopy(numberSize: numberSize)
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func topCopy(numberSize: CGFloat) -> some View {
        let title = recap.categories.count >= 3
            ? String(localized: "year.top")
            : String(localized: "year.top.short")
        return VStack(alignment: .leading, spacing: 10) {
            eyebrow(title, delay: 0.08)
            ForEach(Array(recap.categories.enumerated()), id: \.offset) { index, category in
                HStack(spacing: 10) {
                    IconTile(symbol: category.symbol, color: category.color, size: layout == .card ? 28 : 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(category.name)
                            .font(AppFonts.onest(size: layout == .card ? 13 : 16, weight: .medium))
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(1)
                        counted(category.amount, size: numberSize, tone: .expense, start: 0.12 + Double(index) * 0.08)
                    }
                    Spacer(minLength: 0)
                }
                .opacity(smooth((reveal - 0.12 - Double(index) * 0.08) / 0.25))
            }
        }
    }

    @ViewBuilder
    private func dayCopy(
        eyebrow title: String,
        fact: YearDayFact?,
        tone: YearAmountTone,
        numberSize: CGFloat,
        showsCategory: Bool = false
    ) -> some View {
        if let fact {
            VStack(alignment: .leading, spacing: 8) {
                if showsCategory, !fact.symbol.isEmpty {
                    factIcon(fact.symbol, color: fact.color)
                }
                eyebrow(title, delay: 0.2)
                counted(fact.amount, size: numberSize, tone: tone, start: 0.08)
                Text(AppDate.fullDay.string(from: fact.date))
                    .font(AppFonts.onest(size: layout == .card ? 15 : 20, weight: .medium))
                    .foregroundStyle(AppColors.textPrimary)
                    .opacity(smooth((reveal - 0.55) / 0.3))
            }
        }
    }

    private func largestCopy(numberSize: CGFloat) -> some View {
        Group {
            if let largest = recap.largest {
                VStack(alignment: .leading, spacing: 10) {
                    factIcon(largest.symbol, color: largest.color)
                    eyebrow(String(localized: "year.largest"), delay: 0.22)
                    counted(largest.amount, size: numberSize, tone: .expense, start: 0.16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(largest.name)
                        Text(AppDate.fullDay.string(from: largest.date))
                            .foregroundStyle(AppColors.textSecondary)
                    }
                    .font(AppFonts.onest(size: layout == .card ? 14 : 18, weight: .medium))
                    .opacity(smooth((reveal - 0.55) / 0.28))
                }
            }
        }
    }

    private func typicalCopy(numberSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            eyebrow(String(localized: "year.typical"), delay: 0.16)
            counted(recap.typical, size: numberSize, tone: .expense, start: 0.08)
            eyebrow(String(localized: "year.typical.heavy"), delay: 0.42)
            counted(recap.heaviest?.amount ?? 0, size: numberSize, tone: .expense, start: 0.34)
        }
    }

    private func savedCopy(numberSize: CGFloat) -> some View {
        let withdrawn = recap.saved < 0
        return VStack(alignment: .leading, spacing: 8) {
            eyebrow(String(localized: withdrawn ? "year.withdrew" : "year.saved"), delay: 0.2)
            HStack(alignment: .center, spacing: 12) {
                if recap.includesInvestments {
                    factIcon("chart.line.uptrend.xyaxis", color: AppColors.Chart.amber)
                }
                counted(abs(recap.saved), size: numberSize, tone: withdrawn ? .expense : .income, start: 0.08)
            }
        }
    }

    private func factIcon(_ symbol: String, color: Color) -> some View {
        let icon = smooth(reveal / 0.32)
        return IconTile(symbol: symbol, color: color, size: layout == .card ? 40 : 52)
            .scaleEffect(0.7 + 0.3 * icon)
            .opacity(icon)
    }

    private func eyebrow(_ title: String, delay: Double) -> some View {
        Text(title)
            .font(AppFonts.onest(size: layout == .card ? 14 : 18, weight: .semibold))
            .foregroundStyle(AppColors.textSecondary)
            .opacity(smooth((reveal - delay) / 0.24))
    }

    private func yearDigits(size: CGFloat) -> some View {
        let progress = min(1, max(0, (reveal - 0.05) / Self.countSpan))
        let glyphs = YearFigures.yearGlyphs(year: recap.year, progress: progress)
        return HStack(spacing: 0) {
            ForEach(Array(glyphs.enumerated()), id: \.offset) { _, glyph in
                Text(verbatim: glyph.text)
                    .opacity(glyph.visible ? 1 : 0)
            }
        }
        .font(.system(size: size, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(AppColors.textPrimary)
        .opacity(smooth((reveal - 0.05) / 0.18))
    }

    private func counted(_ amount: Decimal, size: CGFloat, tone: YearAmountTone, start: Double) -> some View {
        let progress = min(1, max(0, (reveal - start) / Self.countSpan))
        let glyphs = YearFigures.moneyGlyphs(amount: amount, progress: masked ? 1 : progress, currency: recap.currency)
        return HStack(spacing: 0) {
            if masked {
                Text(MoneyFormat.string(amount, currency: recap.currency, masked: true))
            } else {
                ForEach(Array(glyphs.enumerated()), id: \.offset) { _, glyph in
                    Text(verbatim: glyph.text)
                        .opacity(glyph.visible ? 1 : 0)
                }
            }
        }
        .font(.system(size: size, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(tone.color)
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .opacity(masked ? 1 : smooth((reveal - start) / 0.18))
    }

    private func attribution(compact: Bool) -> some View {
        HStack(spacing: 6) {
            Text(AppDate.range(recap.rangeStart, recap.rangeEnd))
            Text("·")
            Text("story.by_mori")
            MontraArtwork(size: compact ? 14 : 16)
            Text("common.montra")
        }
        .font(AppFonts.onest(size: compact ? 11 : 13, weight: .medium))
        .foregroundStyle(AppColors.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func mosaic(in size: CGSize) -> some View {
        let blocks = blocks(for: scene)
        let frames = StoryMosaic.frames(for: blocks.map(\.weight))
        return ZStack {
            AppColors.surfaceBase
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                let rect = index < frames.count ? frames[index] : .zero
                let appear = blockAppear(index: index, count: blocks.count)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(block.color)
                    .overlay(alignment: .topLeading) {
                        if let symbol = block.symbol, rect.width > 0.16, rect.height > 0.12 {
                            IconTile(
                                symbol: symbol,
                                color: block.color,
                                size: min(52, max(28, min(rect.width * size.width, rect.height * size.height) * 0.34))
                            )
                            .padding(layout == .card ? 8 : 14)
                            .opacity(appear)
                        } else if block.labeled, rect.width > 0.16, rect.height > 0.12 {
                            Text(block.title)
                                .font(AppFonts.onest(size: max(11, min(rect.width, rect.height) * min(size.width, size.height) * 0.08), weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                                .lineLimit(2)
                                .padding(8)
                                .opacity(appear)
                        }
                    }
                    .frame(width: max(0, rect.width * size.width - 6), height: max(0, rect.height * size.height - 6))
                    .position(x: rect.midX * size.width, y: rect.midY * size.height)
                    .opacity(appear)
                    .scaleEffect(0.92 + 0.08 * appear)
            }
        }
    }

    private func blocks(for scene: YearScene) -> [YearBlock] {
        switch scene {
        case .cover, .top:
            let source = recap.categories
            if source.isEmpty { return palette }
            return source.enumerated().map { index, category in
                YearBlock(
                    id: "cat-\(index)",
                    title: category.name,
                    weight: max(NSDecimalNumber(decimal: category.amount).doubleValue, 1),
                    color: category.color,
                    labeled: true
                )
            }
        case .heaviest:
            return labeled(recap.heaviest?.color ?? AppColors.Chart.vermillion, title: "", symbol: mosaicSymbol(recap.heaviest?.symbol)) + companions
        case .largest:
            return labeled(recap.largest?.color ?? AppColors.Chart.vermillion, title: "", symbol: mosaicSymbol(recap.largest?.symbol)) + companions
        case .typical:
            return labeled(AppColors.Chart.vermillion, title: "") + companions
        case .richest:
            return labeled(AppColors.Chart.green, title: "") + companions
        case .saved:
            return labeled(recap.saved < 0 ? AppColors.Chart.vermillion : AppColors.Chart.green, title: "") + companions
        case .share:
            return []
        }
    }

    private var palette: [YearBlock] {
        [
            YearBlock(id: "teal", title: "", weight: 0.34, color: AppColors.Chart.teal, labeled: false),
            YearBlock(id: "sky", title: "", weight: 0.22, color: AppColors.Chart.sky, labeled: false),
            YearBlock(id: "amber", title: "", weight: 0.18, color: AppColors.Chart.amber, labeled: false),
            YearBlock(id: "blue", title: "", weight: 0.14, color: AppColors.Chart.blue, labeled: false),
            YearBlock(id: "purple", title: "", weight: 0.12, color: AppColors.Chart.purple, labeled: false),
        ]
    }

    private var companions: [YearBlock] {
        [
            YearBlock(id: "sky", title: "", weight: 0.22, color: AppColors.Chart.sky, labeled: false),
            YearBlock(id: "amber", title: "", weight: 0.14, color: AppColors.Chart.amber, labeled: false),
            YearBlock(id: "teal", title: "", weight: 0.1, color: AppColors.Chart.teal, labeled: false),
        ]
    }

    private func labeled(_ color: Color, title: String, symbol: String? = nil) -> [YearBlock] {
        [YearBlock(id: "lead", title: title, weight: 0.54, color: color, labeled: !title.isEmpty && symbol == nil, symbol: symbol)]
    }

    private func mosaicSymbol(_ symbol: String?) -> String? {
        guard let symbol, !symbol.isEmpty else { return nil }
        return symbol
    }

    private func blockAppear(index: Int, count: Int) -> Double {
        let start = 0.04 + (0.45 * Double(index) / Double(max(count, 1)))
        return smooth((reveal - start) / 0.28)
    }

    private func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

private struct YearBlock: Identifiable {
    let id: String
    let title: String
    let weight: Double
    let color: Color
    let labeled: Bool
    var symbol: String? = nil
}

private enum YearAmountTone {
    case income, expense

    var color: Color {
        switch self {
        case .income: AppColors.statusSafeText
        case .expense: AppColors.statusDangerText
        }
    }
}

private struct YearStoryShare: View {
    let recap: YearRecap
    let masked: Bool
    let scenes: [YearScene]
    let selected: YearScene
    let anchor: NSView
    let onSelect: (YearScene) -> Void
    let onShare: () -> Void
    let onCopy: () -> Void
    let onSave: () -> Void
    let onReplay: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 36) {
            YearStoryPoster(recap: recap, scene: selected, masked: masked, reveal: 1, layout: .card)
                .frame(width: 300, height: 375)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 18, y: 10)
            VStack(alignment: .leading, spacing: 16) {
                Text("year.share.title")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(AppColors.textPrimary)
                Text("year.share.body")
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
                    .background(YearShareAnchor(view: anchor))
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

    private func thumbnail(_ scene: YearScene) -> some View {
        let scale = 72.0 / 360.0
        return YearStoryPoster(recap: recap, scene: scene, masked: masked, reveal: 1, layout: .card)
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

    private func sceneTitle(_ scene: YearScene) -> LocalizedStringKey {
        switch scene {
        case .cover: "year.plaque.title"
        case .top: "year.top"
        case .heaviest: "year.heaviest"
        case .largest: "year.largest"
        case .richest: "year.richest"
        case .typical: "year.typical"
        case .saved: "year.saved"
        case .share: "year.share.title"
        }
    }
}

private struct YearShareAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// A short teal pass across the year plaque. Reduce Motion leaves the card still.
struct YearPlaqueSheen: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let cycle = 3.6
            let travel = 0.75
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
            GeometryReader { geo in
                let progress = min(1, max(0, t / travel))
                LinearGradient(
                    colors: [.clear, AppColors.Chart.teal.opacity(0.28), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geo.size.width * 0.32)
                .offset(x: -geo.size.width * 0.32 + (geo.size.width * 1.32) * progress)
                .opacity(t < travel ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
