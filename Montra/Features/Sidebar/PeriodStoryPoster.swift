#if os(macOS)
import AppKit
import SwiftUI

enum StoryScene: String, Equatable, Hashable, CaseIterable {
    case cover, income, expenses, largest, savings, empty, share
}

enum StoryLayout {
    /// Wide sheet: mosaic on the left, the figure on the right.
    case stage
    /// Portrait card shared by the share screen and the PNG.
    case card
}

enum StorySequence {
    static func scenes(hasActivity: Bool, hasLargest: Bool) -> [StoryScene] {
        guard hasActivity else { return [.cover, .empty, .share] }
        var scenes: [StoryScene] = [.cover, .income, .expenses]
        if hasLargest { scenes.append(.largest) }
        scenes.append(contentsOf: [.savings, .share])
        return scenes
    }

    static func scenes(for recap: PeriodRecap) -> [StoryScene] {
        let active = recap.income > 0 || recap.expenses > 0 || !recap.savingsByCurrency.isEmpty
        return scenes(hasActivity: active, hasLargest: recap.largest != nil)
    }

    static func exportable(_ scenes: [StoryScene]) -> [StoryScene] {
        scenes.filter { $0 != .share }
    }

    static func duration(_ scene: StoryScene) -> TimeInterval {
        switch scene {
        case .cover: 3.2
        case .share: .infinity
        default: 5.5
        }
    }
}

enum StoryMosaic {
    /// Unit-square rectangles in the same order as `weights`.
    static func frames(for weights: [Double]) -> [CGRect] {
        let values = weights.map { max($0, 0.0001) }
        guard !values.isEmpty else { return [] }
        var placed = Array(repeating: CGRect(x: 0, y: 0, width: 1, height: 1), count: values.count)
        var pending = values.enumerated().sorted { $0.element > $1.element }
        var canvas = CGRect(x: 0, y: 0, width: 1, height: 1)
        while !pending.isEmpty {
            if canvas.width < 0.001 || canvas.height < 0.001 {
                for item in pending { placed[item.offset] = canvas }
                break
            }
            let total = pending.reduce(0) { $0 + $1.element }
            let short = Double(min(canvas.width, canvas.height))
            let area = Double(canvas.width * canvas.height)
            var row: [(offset: Int, element: Double)] = []
            var best = Double.greatestFiniteMagnitude
            var consumed = 0.0
            for item in pending {
                let trialSum = consumed + item.element
                let score = worst(row.map(\.element) + [item.element], sum: trialSum, total: total, area: area, length: short)
                if row.isEmpty || score <= best {
                    row.append(item)
                    consumed = trialSum
                    best = score
                } else {
                    break
                }
            }
            let rowSum = row.reduce(0) { $0 + $1.element }
            let span = CGFloat(rowSum / total)
            if canvas.width >= canvas.height {
                let width = canvas.width * span
                var y = canvas.minY
                for item in row {
                    let height = canvas.height * CGFloat(item.element / rowSum)
                    placed[item.offset] = CGRect(x: canvas.minX, y: y, width: width, height: height)
                    y += height
                }
                canvas = CGRect(x: canvas.minX + width, y: canvas.minY, width: canvas.width - width, height: canvas.height)
            } else {
                let height = canvas.height * span
                var x = canvas.minX
                for item in row {
                    let width = canvas.width * CGFloat(item.element / rowSum)
                    placed[item.offset] = CGRect(x: x, y: canvas.minY, width: width, height: height)
                    x += width
                }
                canvas = CGRect(x: canvas.minX, y: canvas.minY + height, width: canvas.width, height: canvas.height - height)
            }
            pending.removeFirst(row.count)
        }
        return placed
    }

    static func double(_ value: Decimal) -> Double {
        max(NSDecimalNumber(decimal: value).doubleValue, 0)
    }

    private static func worst(_ row: [Double], sum: Double, total: Double, area: Double, length: Double) -> Double {
        guard sum > 0, total > 0, length > 0, area > 0 else { return .greatestFiniteMagnitude }
        let rowArea = area * sum / total
        let thickness = rowArea / length
        guard thickness > 0 else { return .greatestFiniteMagnitude }
        var worst = 0.0
        for value in row {
            let edge = (rowArea * value / sum) / thickness
            guard edge > 0 else { continue }
            worst = max(worst, max(thickness / edge, edge / thickness))
        }
        return worst
    }
}

private struct StoryBlock: Identifiable {
    let id: String
    let title: String
    let weight: Double
    let color: Color
    let labeled: Bool
}

struct PeriodStoryPoster: View, Animatable {
    let recap: PeriodRecap
    let scene: StoryScene
    let masked: Bool
    var reveal: Double = 1
    var layout: StoryLayout = .card
    var onAdvance: (() -> Void)?

    var animatableData: Double {
        get { reveal }
        set { reveal = newValue }
    }

    private static let posterSize = CGSize(width: 360, height: 450)

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                AppColors.surfaceCard
                switch scene {
                case .cover:
                    cover(in: size)
                case .empty:
                    empty(in: size)
                case .share:
                    EmptyView()
                default:
                    stat(in: size)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @MainActor
    func pngData(scheme: ColorScheme) -> Data? {
        let previous = NSApp.appearance
        NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        defer { NSApp.appearance = previous }
        let content = PeriodStoryPoster(recap: recap, scene: scene, masked: masked, reveal: 1, layout: .card)
            .environment(\.colorScheme, scheme)
            .frame(width: Self.posterSize.width, height: Self.posterSize.height)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        renderer.proposedSize = ProposedViewSize(Self.posterSize)
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private func stat(in size: CGSize) -> some View {
        let card = layout == .card
        return Group {
            if card {
                VStack(spacing: 0) {
                    mosaic(in: CGSize(width: size.width, height: size.height * 0.46))
                        .frame(height: size.height * 0.46)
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

    private func empty(in size: CGSize) -> some View {
        ZStack {
            mosaic(in: size).opacity(0.55)
            VStack(alignment: .leading, spacing: 14) {
                Text("story.title")
                    .font(AppFonts.onest(size: layout == .card ? 13 : 16, weight: .semibold))
                    .foregroundStyle(AppColors.textSecondary)
                    .opacity(smooth(reveal / 0.4))
                Text("story.empty")
                    .font(AppFonts.onest(size: min(size.width * 0.07, 34), weight: .semibold))
                    .foregroundStyle(AppColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .offset(y: (1 - smooth((reveal - 0.2) / 0.45)) * 16)
                    .opacity(smooth((reveal - 0.2) / 0.45))
                if layout == .card { attribution(compact: true).padding(.top, 8) }
            }
            .padding(layout == .card ? 28 : 40)
            .frame(maxWidth: layout == .card ? .infinity : 460, alignment: .leading)
            .background(AppColors.surfaceCard.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(layout == .card ? 22 : 48)
        }
    }

    private func coverCard(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                MoriStillLayer(size: 58)
                VStack(alignment: .leading, spacing: 2) {
                    Text("story.cover.eyebrow")
                        .font(AppFonts.onest(size: 12, weight: .semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(AppColors.Chart.teal)
                    Text("common.montra")
                        .font(AppFonts.onest(size: 13, weight: .medium))
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
            Text("story.title")
                .font(.system(size: min(width * 0.11, 40), weight: .bold, design: .rounded))
                .foregroundStyle(AppColors.textPrimary)
            Text(AppDate.range(recap.period.start, recap.period.end))
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundStyle(AppColors.textSecondary)
            Text("story.cover.subtitle")
                .font(AppFonts.onest(size: 14))
                .foregroundStyle(AppColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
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
        let numberSize = min(max(width * 0.16, 36), layout == .card ? 52 : 76)
        VStack(alignment: .leading, spacing: layout == .card ? 8 : 12) {
            switch scene {
            case .income:
                hero(
                    eyebrow: String(localized: "story.income"),
                    amount: recap.income,
                    detail: String(localized: "story.income_detail"),
                    numberSize: numberSize
                )
            case .expenses:
                hero(
                    eyebrow: String(localized: "story.expenses"),
                    amount: recap.expenses,
                    detail: String(localized: "story.expenses_detail"),
                    numberSize: numberSize
                )
            case .largest:
                largestCopy(numberSize: numberSize)
            case .savings:
                savingsCopy(numberSize: numberSize)
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hero(eyebrow: String, amount: Decimal, detail: String, numberSize: CGFloat) -> some View {
        let caption = smooth((reveal - 0.55) / 0.3)
        return VStack(alignment: .leading, spacing: 8) {
            Text(eyebrow)
                .font(AppFonts.onest(size: layout == .card ? 14 : 18, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary)
                .opacity(smooth((reveal - 0.34) / 0.25))
            amountText(amount, size: numberSize, start: 0.08, span: 0.5)
            Text(detail)
                .font(AppFonts.onest(size: layout == .card ? 15 : 20, weight: .medium))
                .foregroundStyle(AppColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .offset(y: (1 - caption) * 14)
                .opacity(caption)
        }
    }

    @ViewBuilder
    private func largestCopy(numberSize: CGFloat) -> some View {
        if let largest = recap.largest {
            let operation = largest.operation
            let category = operation.category
            let isAdjustment = operation.kind == .adjustment
            let icon = smooth(reveal / 0.32)
            let caption = smooth((reveal - 0.58) / 0.28)
            VStack(alignment: .leading, spacing: 10) {
                IconTile(
                    symbol: isAdjustment ? operation.displayIcon : (category?.iconName ?? "tag.fill"),
                    color: isAdjustment ? operation.displayColor : (category?.color.color ?? AppColors.accent),
                    size: layout == .card ? 44 : 56
                )
                .scaleEffect(0.7 + 0.3 * icon)
                .opacity(icon)
                Text("story.largest")
                    .font(AppFonts.onest(size: layout == .card ? 14 : 18, weight: .semibold))
                    .foregroundStyle(AppColors.textSecondary)
                    .opacity(smooth((reveal - 0.28) / 0.24))
                amountText(largest.amount, size: numberSize, start: 0.22, span: 0.42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isAdjustment ? operation.displayTitle : (category?.displayName ?? String(localized: "analytics.uncategorized")))
                    Text(AppDate.fullDay.string(from: largest.operation.date))
                        .foregroundStyle(AppColors.textSecondary)
                }
                .font(AppFonts.onest(size: layout == .card ? 14 : 18, weight: .medium))
                .offset(y: (1 - caption) * 12)
                .opacity(caption)
            }
        }
    }

    private func savingsCopy(numberSize: CGFloat) -> some View {
        let quiet = recap.savingsByCurrency.isEmpty
        let withdrawn = !quiet && recap.savingsByCurrency.values.allSatisfy { $0.net < 0 }
        let lines = smooth((reveal - 0.05) / 0.28)
        let caption = smooth((reveal - 0.62) / 0.28)
        return VStack(alignment: .leading, spacing: 8) {
            Text(withdrawn ? String(localized: "story.withdrew") : String(localized: "story.saved"))
                .font(AppFonts.onest(size: layout == .card ? 14 : 18, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary)
                .opacity(quiet ? caption : smooth((reveal - 0.3) / 0.22))
            if quiet {
                Text("story.no_savings")
                    .font(AppFonts.onest(size: layout == .card ? 20 : 28, weight: .semibold))
                    .foregroundStyle(AppColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .offset(y: (1 - caption) * 14)
                    .opacity(caption)
            } else {
                ForEach(Currency.allCases.filter { recap.savingsByCurrency[$0] != nil }) { source in
                    if let flow = recap.savingsByCurrency[source] {
                        if recap.savingsByCurrency.count == 1 || flow.deposited > 0 {
                            savingsLine("story.deposited", flow.deposited, currency: source)
                                .opacity(lines)
                                .offset(y: (1 - lines) * 10)
                        }
                        if recap.savingsByCurrency.count == 1 || flow.withdrawn > 0 {
                            savingsLine("story.withdrawn", flow.withdrawn, currency: source)
                                .opacity(lines)
                                .offset(y: (1 - lines) * 10)
                        }
                        amountText(withdrawn ? abs(flow.net) : flow.net,
                                   size: numberSize / CGFloat(recap.savingsByCurrency.count),
                                   start: 0.38, span: 0.4, currency: source)
                            .padding(.top, 4)
                    }
                }
            }
        }
    }

    private func savingsLine(_ title: LocalizedStringKey, _ amount: Decimal, currency: Currency) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Text(MoneyFormat.string(amount, currency: currency, masked: masked))
        }
        .font(AppFonts.onest(size: layout == .card ? 13 : 16, weight: .medium))
        .foregroundStyle(AppColors.textSecondary)
    }

    private func amountText(_ amount: Decimal, size: CGFloat, start: Double, span: Double, currency: Currency? = nil) -> some View {
        Text(figure(amount, start: start, span: span, currency: currency ?? recap.currency))
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(AppColors.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .scaleEffect(masked ? 1 : 0.92 + 0.08 * smooth((reveal - start) / span), anchor: .leading)
            .opacity(masked ? 1 : smooth((reveal - start) / 0.18))
    }

    private func attribution(compact: Bool) -> some View {
        HStack(spacing: 6) {
            Text(AppDate.range(recap.period.start, recap.period.end))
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
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                let rect = index < frames.count ? frames[index] : .zero
                let appear = blockAppear(index: index, count: blocks.count)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(block.color)
                    .overlay(alignment: .topLeading) {
                        if block.labeled, rect.width > 0.16, rect.height > 0.12 {
                            Text(block.title)
                                .font(AppFonts.onest(size: max(11, min(rect.width, rect.height) * min(size.width, size.height) * 0.08), weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                                .lineLimit(2)
                                .padding(8)
                                .opacity(appear)
                        }
                    }
                    .frame(
                        width: max(1, rect.width * size.width - 6),
                        height: max(1, rect.height * size.height - 6)
                    )
                    .position(x: rect.midX * size.width, y: rect.midY * size.height)
                    .scaleEffect(0.82 + 0.18 * appear)
                    .offset(y: (1 - appear) * 12)
                    .opacity(appear)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func blocks(for scene: StoryScene) -> [StoryBlock] {
        switch scene {
        case .income:
            return incomeBlocks()
        case .expenses, .largest:
            return expenseBlocks()
        case .savings:
            return savingsBlocks()
        case .cover, .empty, .share:
            return palette("cover")
        }
    }

    private func incomeBlocks() -> [StoryBlock] {
        let labeled = recap.income > 0
        let title = labeled ? String(localized: "story.income") : ""
        return [
            StoryBlock(id: "income", title: title, weight: 0.38, color: AppColors.Chart.teal, labeled: labeled),
            StoryBlock(id: "income-sky", title: "", weight: 0.18, color: AppColors.Chart.sky, labeled: false),
            StoryBlock(id: "income-amber", title: "", weight: 0.14, color: AppColors.Chart.amber, labeled: false),
            StoryBlock(id: "income-blue", title: "", weight: 0.11, color: AppColors.Chart.blue, labeled: false),
            StoryBlock(id: "income-vermillion", title: "", weight: 0.09, color: AppColors.Chart.vermillion, labeled: false),
            StoryBlock(id: "income-purple", title: "", weight: 0.06, color: AppColors.Chart.purple, labeled: false),
            StoryBlock(id: "income-indigo", title: "", weight: 0.04, color: Color(red: 0.26, green: 0.20, blue: 0.51), labeled: false),
        ]
    }

    private func expenseBlocks() -> [StoryBlock] {
        let slices = recap.categories.filter { $0.amount > 0 }
        guard !slices.isEmpty else { return palette("spent") }
        let head = slices.prefix(6)
        var blocks = head.map { slice in
            StoryBlock(
                id: slice.id.uuidString,
                title: slice.name,
                weight: max(StoryMosaic.double(slice.amount), 0.01),
                color: slice.color,
                labeled: true
            )
        }
        let rest = slices.dropFirst(6).reduce(Decimal(0)) { $0 + $1.amount }
        if rest > 0 {
            blocks.append(StoryBlock(
                id: "rest",
                title: String(localized: "story.other"),
                weight: StoryMosaic.double(rest),
                color: AppColors.Chart.neutralTile,
                labeled: true
            ))
        }
        return blocks
    }

    private func savingsBlocks() -> [StoryBlock] {
        var blocks: [StoryBlock] = []
        let flows = recap.savingsByCurrency.values
        let singleFlow = flows.count == 1 ? flows.first : nil
        if flows.contains(where: { $0.deposited > 0 }) {
            blocks.append(StoryBlock(
                id: "in",
                title: String(localized: "story.deposited"),
                weight: singleFlow.map { StoryMosaic.double($0.deposited) } ?? 1,
                color: AppColors.Chart.teal,
                labeled: true
            ))
        }
        if flows.contains(where: { $0.withdrawn > 0 }) {
            blocks.append(StoryBlock(
                id: "out",
                title: String(localized: "story.withdrawn"),
                weight: singleFlow.map { StoryMosaic.double($0.withdrawn) } ?? 1,
                color: AppColors.Chart.amber,
                labeled: true
            ))
        }
        guard !blocks.isEmpty else { return palette("saved") }
        blocks.append(StoryBlock(id: "saved-sky", title: "", weight: blocks[0].weight * 0.28, color: AppColors.Chart.sky, labeled: false))
        blocks.append(StoryBlock(id: "saved-indigo", title: "", weight: blocks[0].weight * 0.18, color: Color(red: 0.26, green: 0.20, blue: 0.51), labeled: false))
        return blocks
    }

    private func palette(_ prefix: String) -> [StoryBlock] {
        let specs: [(Color, Double)] = [
            (AppColors.Chart.teal, 0.34),
            (AppColors.Chart.sky, 0.16),
            (AppColors.Chart.amber, 0.13),
            (AppColors.Chart.blue, 0.11),
            (AppColors.Chart.vermillion, 0.09),
            (AppColors.Chart.purple, 0.07),
            (AppColors.Chart.green, 0.06),
            (Color(red: 0.26, green: 0.20, blue: 0.51), 0.04),
        ]
        return specs.enumerated().map { index, spec in
            StoryBlock(id: "\(prefix)-\(index)", title: "", weight: spec.1, color: spec.0, labeled: false)
        }
    }

    private func figure(_ amount: Decimal, start: Double, span: Double, currency: Currency) -> String {
        if masked { return MoneyFormat.string(amount, currency: currency, masked: true) }
        let shown = (amount as NSDecimalNumber)
            .multiplying(by: NSDecimalNumber(value: smooth((reveal - start) / span)))
            .decimalValue
        return MoneyFormat.string(shown, currency: currency)
    }

    private func money(_ amount: Decimal) -> String {
        MoneyFormat.string(amount, currency: recap.currency, masked: masked)
    }

    private func blockAppear(index: Int, count: Int) -> Double {
        let start = Double(index) / Double(max(count, 1)) * 0.62
        return smooth((reveal - start) / 0.26)
    }

    private func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}
#endif
