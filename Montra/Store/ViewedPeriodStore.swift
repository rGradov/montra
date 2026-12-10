import Foundation
import SwiftUI

/// Which financial month Overview, the operations list, account plans, and the
/// sidebar recap are showing. The choice lasts for this launch only: opening
/// the app again returns to the month that contains today.
@MainActor
final class ViewedPeriodStore: ObservableObject {
    /// `nil` means the month that contains today.
    @Published var selectedID: UUID?
    @Published var menuPresented = false
    @Published var editingBounds = false
    /// A one-line result of saving or resetting the month on screen.
    @Published var confirmation: String?

    func period(in periods: [Period], now: Date = .now) -> Period? {
        if let selectedID, let selected = periods.first(where: { $0.id == selectedID }) {
            return selected
        }
        return PeriodService.currentPeriod(in: periods, at: now)
    }

    func show(_ period: Period, among periods: [Period], now: Date = .now) {
        if period.id == PeriodService.currentPeriod(in: periods, at: now)?.id {
            selectedID = nil
        } else {
            selectedID = period.id
        }
        confirmation = nil
    }

    func showCurrent() {
        selectedID = nil
        confirmation = nil
    }

    func step(by delta: Int, through browsable: [Period], now: Date = .now) {
        let ordered = PeriodService.sorted(browsable)
        guard let shown = period(in: ordered, now: now),
              let index = ordered.firstIndex(where: { $0.id == shown.id })
        else { return }
        let nextIndex = index + delta
        guard ordered.indices.contains(nextIndex) else { return }
        show(ordered[nextIndex], among: ordered, now: now)
    }

    /// Drops a selection whose period was deleted. A month that merely fell out
    /// of the short menu stays on screen: the person just opened or edited it.
    func clamp(toExisting periods: [Period]) {
        guard let selectedID else { return }
        if !periods.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }
}
