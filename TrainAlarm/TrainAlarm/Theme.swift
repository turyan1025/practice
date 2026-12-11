import SwiftUI
import UIKit

/// Colors and reusable styles for the THSR-orange look.
enum Theme {
    static let orange = Color(red: 0.93, green: 0.40, blue: 0.05)
    static let orangeLight = Color(red: 1.00, green: 0.64, blue: 0.30)

    static let gradient = LinearGradient(
        colors: [orangeLight, orange],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Adapts to light and dark mode automatically.
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
}

/// A rounded "card" background.
struct CardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// The orange gradient "hero" card.
struct HeroCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Color.white)
            .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: Theme.orange.opacity(0.35), radius: 12, y: 6)
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardModifier(padding: padding))
    }

    func heroCard() -> some View {
        modifier(HeroCardModifier())
    }
}

/// Small capsule showing where the alarm sound will go.
struct HeadphonePill: View {
    let connected: Bool
    let outputName: String
    var onDarkBackground = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: connected ? "headphones" : "iphone.radiowaves.left.and.right")
            Text(connected ? outputName : tr("No headphones · vibrate only", "未接耳機 · 只震動"))
                .lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .foregroundStyle(foreground)
        .background(background, in: Capsule())
    }

    private var foreground: Color {
        if onDarkBackground { return Color.white }
        return connected ? Color.green : Color.orange
    }

    private var background: Color {
        if onDarkBackground { return Color.white.opacity(0.22) }
        return (connected ? Color.green : Color.orange).opacity(0.15)
    }
}

/// A line from your station to your stop with a train marking how far along you are.
struct RouteProgressView: View {
    let progress: Double   // 0 = just left, 1 = arrived
    let from: String
    let to: String
    /// Positions (0...1) of the stops in between, drawn as dots.
    var stops: [Double] = []

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let clamped = min(max(progress, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.3))
                        .frame(height: 6)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(6, width * clamped), height: 6)
                    ForEach(Array(stops.enumerated()), id: \.offset) { _, position in
                        Circle()
                            .fill(position <= clamped ? Color.white : Color.white.opacity(0.55))
                            .overlay(Circle().stroke(Theme.orange, lineWidth: 2))
                            .frame(width: 12, height: 12)
                            .offset(x: min(max(0, width * position - 6), width - 12))
                    }
                    Image(systemName: "train.side.front.car")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.orange)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.white))
                        .offset(x: min(max(0, width * clamped - 16), width - 32))
                }
                .frame(height: 32)
            }
            .frame(height: 32)

            HStack {
                Text(from)
                Spacer()
                Text(to)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.white.opacity(0.9))
        }
    }
}

/// Small label + value tile, used in grids.
struct StatTile: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .card(padding: 14)
    }
}

/// A button you have to hold for a moment, so a sleepy thumb or a pocket can't press it by accident.
/// VoiceOver users get it as a normal button.
@MainActor
struct HoldToConfirmButton: View {
    let title: String
    let holdingTitle: String
    var tint: Color = Color.red
    var duration: Double = 1.0
    let action: () -> Void

    @State private var progress: CGFloat = 0
    @State private var isPressing = false

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                Capsule()
                    .fill(tint.opacity(0.28))
                    .frame(width: geometry.size.width * progress)
            }
            Capsule()
                .strokeBorder(tint, lineWidth: 2)
            Label(isPressing ? holdingTitle : title, systemImage: "hand.tap.fill")
                .font(.headline)
                .foregroundStyle(tint)
        }
        .frame(height: 54)
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onLongPressGesture(minimumDuration: duration, maximumDistance: 40) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            progress = 0
            isPressing = false
            action()
        } onPressingChanged: { pressing in
            isPressing = pressing
            withAnimation(pressing ? .linear(duration: duration) : .easeOut(duration: 0.2)) {
                progress = pressing ? 1 : 0
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}
