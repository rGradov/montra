import SwiftUI

/// Keep the stored SF Symbol identifiers stable for backups and integrations.
/// Only data glyphs use Phosphor Bold. Unmapped system symbols retain their native style.
struct LedgerGlyph: View {
    let symbol: String
    let size: CGFloat

    // Match the optical size of system symbols without moving neighboring labels.
    private var vectorSize: CGFloat { size * 1.25 }

    private static let assets = [
        "airplane": "ph-airplane",
        "arrow.left.arrow.right": "ph-arrows-left-right",
        "bag.fill": "ph-shopping-bag",
        "banknote.fill": "ph-money",
        "basket.fill": "ph-basket",
        "bicycle": "ph-bicycle",
        "bitcoinsign.circle.fill": "ph-currency-btc",
        "book.fill": "ph-book",
        "briefcase.fill": "ph-briefcase",
        "building.columns.fill": "ph-bank",
        "bus.fill": "ph-bus",
        "car.fill": "ph-car",
        "car.side.fill": "ph-taxi",
        "cart.fill": "ph-shopping-cart",
        "cat.fill": "ph-cat",
        "chart.line.uptrend.xyaxis": "ph-chart-line-up",
        "clipboard": "ph-clipboard",
        "clipboard.fill": "ph-clipboard",
        "creditcard.fill": "ph-credit-card",
        "cross.case.fill": "ph-first-aid-kit",
        "cup.and.saucer.fill": "ph-coffee",
        "doc.text.fill": "ph-file-text",
        "dog.fill": "ph-dog",
        "dollarsign.circle.fill": "ph-currency-circle-dollar",
        "drop.fill": "ph-drop",
        "dumbbell.fill": "ph-barbell",
        "ellipsis.circle.fill": "ph-dots-three-circle",
        "eurosign.circle.fill": "ph-currency-eur",
        "fork.knife": "ph-fork-knife",
        "fuelpump.fill": "ph-gas-pump",
        "gamecontroller.fill": "ph-game-controller",
        "gift.fill": "ph-gift",
        "globe.europe.africa.fill": "ph-globe-hemisphere-east",
        "graduationcap.fill": "ph-graduation-cap",
        "heart.circle.fill": "ph-hand-heart",
        "heart.fill": "ph-heart",
        "house.fill": "ph-house",
        "laptopcomputer": "ph-laptop",
        "lightbulb.fill": "ph-lightbulb",
        "list.bullet.rectangle.fill": "ph-list-bullets",
        "lock.fill": "ph-lock",
        "pawprint.fill": "ph-paw-print",
        "pills.fill": "ph-pill",
        "questionmark": "ph-question",
        "receipt": "ph-receipt",
        "receipt.fill": "ph-receipt",
        "repeat.circle.fill": "ph-arrows-clockwise",
        "scissors": "ph-scissors",
        "shield.fill": "ph-shield",
        "slider.horizontal.3": "ph-sliders-horizontal",
        "smoke.fill": "ph-cigarette",
        "sparkles": "ph-sparkle",
        "star.fill": "ph-star",
        "tag.fill": "ph-tag",
        "ticket.fill": "ph-ticket",
        "tram.fill": "ph-tram",
        "tshirt.fill": "ph-t-shirt",
        "wallet.pass.fill": "ph-wallet",
        "wifi": "ph-wifi-high",
    ]

    static func assetName(for symbol: String) -> String? {
        let key = AppIconSymbol.resolved(symbol)
        return assets[key] ?? assets[key + ".fill"]
    }

    var body: some View {
        if let name = Self.assetName(for: symbol) {
            Image(decorative: name)
                .resizable()
                .renderingMode(.template)
                .scaledToFit()
                .frame(width: vectorSize, height: vectorSize)
                .frame(width: size, height: size)
        } else {
            Image(systemName: AppIconSymbol.resolved(symbol))
        }
    }
}
