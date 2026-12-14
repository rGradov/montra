import SwiftUI

extension Operation {
    /// Transfers and balance adjustments have their own title, icon and color.
    var displayTitle: String {
        if kind == .adjustment { return String(localized: "transaction.adjustment_title") }
        return isTransfer ? String(localized: "transaction.transfer") : (category?.displayName ?? String(localized: "common.uncategorized"))
    }

    var displayIcon: String {
        if kind == .adjustment { return "slider.horizontal.3" }
        return isTransfer ? "arrow.left.arrow.right" : (category?.iconName ?? "questionmark")
    }

    var displayColor: Color {
        if kind == .adjustment { return AppColors.textSecondary }
        return isTransfer ? PaletteColor.sky.tileColor : (category?.color.color ?? AppColors.textTertiary)
    }
}
