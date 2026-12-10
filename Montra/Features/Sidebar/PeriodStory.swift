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
    @AppStorage("analytics.hiddenCategoryIDs") private var hiddenRaw = ""
    @State private var now = Date.now
    @State private var showing = false

    var body: some View {
        let latest = PeriodRecap.latest(in: periods, now: now)
        let current = periods.first { $0.contains(now) }
        let hidden = PeriodRecap.hiddenCategories(hiddenRaw)
        let visible = operations.filter { op in op.category.map { !hidden.contains($0.id) } ?? true }
        let hasHistory = latest.map { last in visible.contains { $0.date <= last.end && $0.date >= (periods.last?.start ?? last.start) } } ?? false
        let available = latest.map { last in visible.contains { last.contains($0.date) } } ?? false
        Button { showing = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("story.title").font(.headline)
                    if hasHistory, let latest {
                        Text(AppDate.range(latest.start, latest.end))
                        if !available { Text("story.empty") }
                    } else if let current {
                        Text(String(format: String(localized: "story.ends"), AppDate.short(current.end)))
                    }
                }
                .font(.caption)
                Spacer()
                Image(systemName: "play.rectangle.on.rectangle")
            }
            .foregroundStyle(AppColors.textPrimary)
            .padding(12)
            .background(AppColors.fillSecondary, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .sheet(isPresented: $showing) {
            if let latest, available {
                PeriodStoryViewer(recap: PeriodRecap(period: latest, operations: operations,
                    currency: settings.primaryCurrency, rates: rates.rates, hiddenCategories: hidden),
                    masked: settings.hideBalances)
                    .id(latest.id)
            }
        }
        .onChange(of: available) { if !available { showing = false } }
        .task(id: current?.end) {
            now = .now
            guard let end = current?.end else { return }
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow + 1)))
            if !Task.isCancelled { now = .now }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in now = .now }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in now = .now }
    }
}

enum StorySlide: String {
    case flow, expense, savings
}

struct PeriodStoryFrame: View {
    let recap: PeriodRecap
    let slide: StorySlide
    let masked: Bool
    var revealed = true

    private func money(_ amount: Decimal) -> String {
        MoneyFormat.string(amount, currency: recap.currency, masked: masked)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(verbatim: "Montra").font(.headline)
                Spacer()
                Text(AppDate.range(recap.period.start, recap.period.end)).font(.subheadline)
            }
            .foregroundStyle(AppColors.textSecondary)
            Spacer()
            switch slide {
            case .flow:
                Text("story.flow").font(.largeTitle.bold())
                flowRow(String(localized: "story.income"), recap.income, AppColors.Chart.teal)
                flowRow(String(localized: "story.expenses"), recap.expenses, AppColors.Chart.amber)
            case .expense:
                if let largest = recap.largest {
                    let category = largest.operation.category
                    IconTile(symbol: category?.iconName ?? "tag.fill", color: category?.color.color ?? AppColors.accent, size: 48)
                    Text("story.largest").font(.title.bold())
                    amount(money(largest.amount))
                    Text(category?.displayName ?? String(localized: "analytics.uncategorized"))
                    Text(AppDate.fullDay.string(from: largest.operation.date)).foregroundStyle(AppColors.textSecondary)
                }
            case .savings:
                Image(systemName: "tray.full.fill").font(.largeTitle).foregroundStyle(AppColors.Chart.teal)
                Text(recap.saved < 0 ? String(localized: "story.withdrew") : String(localized: "story.saved")).font(.title.bold())
                amount(money(abs(recap.saved)))
                if recap.savingsIn == 0 && recap.savingsOut == 0 {
                    Text("story.no_savings")
                } else {
                    LabeledContent(String(localized: "story.deposited"), value: money(recap.savingsIn))
                    LabeledContent(String(localized: "story.withdrawn"), value: money(recap.savingsOut))
                }
            }
            Spacer()
        }
        .padding(28)
        .frame(width: 360, height: 450, alignment: .leading)
        .foregroundStyle(AppColors.textPrimary)
        .background(AppColors.surfaceCard)
    }

    private func amount(_ text: String) -> some View {
        Text(text).font(.system(size: 44, weight: .bold, design: .rounded)).lineLimit(1)
            .minimumScaleFactor(0.45).opacity(revealed ? 1 : 0).offset(y: revealed ? 0 : 10)
    }

    private func flowRow(_ title: String, _ value: Decimal, _ color: Color) -> some View {
        let maximum = max(recap.income, recap.expenses)
        let fraction = maximum > 0 ? NSDecimalNumber(decimal: value / maximum).doubleValue : 0
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).foregroundStyle(AppColors.textSecondary)
            amount(money(value))
            Capsule().fill(AppColors.fillSecondary).frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(color).frame(width: proxy.size.width * (revealed && !masked ? fraction : 0))
                    }
                }
        }
    }

    @MainActor
    func png(scheme: ColorScheme) throws -> Data {
        let renderer = ImageRenderer(content: environment(\.colorScheme, scheme))
        renderer.scale = 3
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }
}

struct PeriodStoryViewer: View {
    let recap: PeriodRecap
    let masked: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var index = 0
    @State private var paused = false
    @State private var saving = false
    @State private var revealed = false
    @State private var progress = 0.0
    @State private var error: String?

    private var slides: [StorySlide] { recap.largest == nil ? [.flow, .savings] : [.flow, .expense, .savings] }
    private var slide: StorySlide { slides[min(index, slides.count - 1)] }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                ForEach(slides.indices, id: \.self) { i in
                    ProgressView(value: i < index || (i == index && slide == .savings) ? 1 : i == index ? progress : 0)
                        .progressViewStyle(.linear)
                }
                Button { dismiss() } label: { Label("story.close", systemImage: "xmark") }.labelStyle(.iconOnly)
                    .keyboardShortcut(.cancelAction)
            }
            PeriodStoryFrame(recap: recap, slide: slide, masked: masked, revealed: revealed || reduceMotion)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            HStack {
                Button { move(to: index - 1) } label: { Label("story.previous", systemImage: "chevron.left") }
                    .labelStyle(.iconOnly).disabled(index == 0).keyboardShortcut(.leftArrow, modifiers: [])
                if slide == .savings {
                    Button {
                        paused = false
                        move(to: 0)
                    } label: { Label("story.replay", systemImage: "arrow.counterclockwise") }
                } else {
                    Button { paused.toggle() } label: {
                        Label(paused ? String(localized: "story.play") : String(localized: "story.pause"),
                              systemImage: paused ? "play.fill" : "pause.fill")
                    }.labelStyle(.iconOnly).disabled(reduceMotion).keyboardShortcut(.space, modifiers: [])
                }
                Button { move(to: index + 1) } label: { Label("story.next", systemImage: "chevron.right") }
                    .labelStyle(.iconOnly).disabled(slide == .savings).keyboardShortcut(.rightArrow, modifiers: [])
                Spacer()
                Button("story.export") { save() }
            }
        }
        .padding(16)
        .disabled(saving)
        .task(id: slide) {
            if !reduceMotion {
                revealed = false
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.55)) { revealed = true }
            }
        }
        .task(id: slide.rawValue + String(paused || saving || reduceMotion)) {
            guard !paused, !saving, !reduceMotion, slide != .savings else { return }
            while progress < 1 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                progress = min(1, progress + 0.02)
            }
            move(to: index + 1)
        }
        .onChange(of: slides.count) { move(to: min(index, slides.count - 1)) }
        .alert(String(localized: "story.export_error"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func move(to newIndex: Int) {
        progress = 0
        index = min(max(0, newIndex), slides.count - 1)
    }

    private func save() {
        saving = true
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Montra-\(recap.period.start.formatted(.iso8601.year().month().day()))-\(slide.rawValue).png"
        let frame = PeriodStoryFrame(recap: recap, slide: slide, masked: masked)
        panel.begin { response in
            defer { saving = false }
            guard response == .OK, let url = panel.url else { return }
            do { try frame.png(scheme: scheme).write(to: url, options: .atomic) }
            catch { self.error = error.localizedDescription }
        }
    }
}
#endif
