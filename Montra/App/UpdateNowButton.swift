#if os(macOS)
import SwiftUI

/// The only in-window reminder that a newer build is ready.
/// The fill is the logo's night sky, drifting while the button is on screen.
struct UpdateNowButton: View {
    var version: String
    /// Snapshots pass false so the still is the resting gradient, not a mid-drift frame.
    var animates: Bool = true
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(String(localized: "update.now"))
                .font(AppStyle.Typography.headline)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 18)
                .frame(height: 34)
                .background { UpdateNowFill(animates: animates && !reduceMotion) }
                .clipShape(Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.38), .white.opacity(0.08)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.5
                        )
                }
                .shadow(color: Color(light: 0x1A1E86, dark: 0x6A48E4).opacity(isHovering ? 0.5 : 0.34), radius: 14, y: 6)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .pointingHandOnHover()
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovering)
        .help(String(localized: "update.now_help \(version)"))
        .accessibilityHint(Text(String(localized: "update.now_hint")))
    }
}

/// A short wash of the button's gradient along the bottom of the page.
/// It fades out upward, so the last row stays readable and the sidebar is untouched.
struct UpdateBottomGlow: View {
    var animates: Bool

    var body: some View {
        UpdateNowFill(animates: animates)
            .frame(maxWidth: .infinity)
            .frame(height: 72)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.18), location: 0.34),
                        .init(color: .black.opacity(0.78), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Logo blues, from the artwork's navy corner to its indigo edge.
/// The band eases across the capsule and back. Reduce Motion holds one frame.
struct UpdateNowFill: View {
    var animates: Bool

    private static let colors: [Color] = [
        Color(light: 0x0B0E4E, dark: 0x12165C),
        Color(light: 0x181C81, dark: 0x2A34B4),
        Color(light: 0x3A2BB8, dark: 0x4E3AD4),
        Color(light: 0x542EC4, dark: 0x5B3CD0),
        Color(light: 0x2A2498, dark: 0x3A2CB8),
        Color(light: 0x0E1260, dark: 0x1A2078),
    ]

    @State private var drifted = false

    var body: some View {
        LinearGradient(
            colors: Self.colors,
            startPoint: drifted ? UnitPoint(x: 1.15, y: 0.1) : UnitPoint(x: -0.15, y: 0.9),
            endPoint: drifted ? UnitPoint(x: -0.15, y: 0.9) : UnitPoint(x: 1.15, y: 0.1)
        )
        .overlay(
            LinearGradient(
                colors: [.white.opacity(0.16), .white.opacity(0)],
                startPoint: .top,
                endPoint: .center
            )
        )
        .onAppear {
            guard animates else { return }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                drifted = true
            }
        }
    }
}
#endif
