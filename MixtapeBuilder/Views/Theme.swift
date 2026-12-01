import SwiftUI
import UIKit

// MARK: - Theme selection

enum ThemeKind: String, CaseIterable, Identifiable, Sendable {
    case deck, forge, neon
    var id: String { rawValue }

    var label: String {
        switch self {
        case .deck:  "Deck"
        case .forge: "Forge"
        case .neon:  "Neon"
        }
    }

    /// "retro" was this theme's old name on disk.
    init?(stored: String?) {
        switch stored {
        case "deck", "retro": self = .deck
        case "forge": self = .forge
        case "neon": self = .neon
        default: return nil
        }
    }
}

/// Live theme choice. Views observe it, so switching redraws everything.
@Observable final class ThemeStore: @unchecked Sendable {
    static let shared = ThemeStore()
    var kind: ThemeKind = AppSettings.theme {
        didSet { AppSettings.theme = kind }
    }
}

// MARK: - Tokens

/// Neon: hot colors on black. Retro: cassette J-card cream, orange, mustard, teal.
enum Palette {
    static var kind: ThemeKind { ThemeStore.shared.kind }
    static var retro: Bool { kind == .deck || kind == .forge }

    /// Forge draws every surface from a shader instead of from art.
    static var procedural: Bool { kind == .forge }

    /// Page background.
    static var ink: Color { retro ? Color(red: 0.078, green: 0.063, blue: 0.051) : .black }
    static var primary: Color { retro ? Color(red: 0.824, green: 0.384, blue: 0.165) : Color(red: 1.00, green: 0.17, blue: 0.84) }
    static var secondary: Color { retro ? Color(red: 0.184, green: 0.502, blue: 0.455) : Color(red: 0.00, green: 0.94, blue: 1.00) }
    static var deep: Color { retro ? Color(red: 0.541, green: 0.227, blue: 0.110) : Color(red: 0.55, green: 0.17, blue: 0.95) }
    static var go: Color { retro ? Color(red: 0.890, green: 0.757, blue: 0.235) : Color(red: 0.71, green: 1.00, blue: 0.00) }
    static var warn: Color { retro ? Color(red: 0.702, green: 0.251, blue: 0.184) : Color(red: 1.00, green: 0.62, blue: 0.10) }

    static var text: Color { retro ? Color(red: 0.918, green: 0.878, blue: 0.808) : .white }
    /// Engraved lettering sitting on light metal.
    static var onPlate: Color { retro ? Color(red: 0.145, green: 0.110, blue: 0.086) : .black }
    /// Secondary text; readable on either ground.
    static var dim: Color { retro ? Color(red: 0.600, green: 0.557, blue: 0.494) : Color(white: 0.64) }
    /// Ink used on top of a filled accent.
    static var onAccent: Color { retro ? Color(red: 0.937, green: 0.902, blue: 0.831) : .black }

    static var cardFill: Color { retro ? Color(red: 0.125, green: 0.102, blue: 0.086) : .black }
    static var cardFillOpacity: Double { retro ? 1 : 0.55 }
    static var fieldFill: Color { retro ? Color(red: 0.086, green: 0.110, blue: 0.086) : Color.white.opacity(0.06) }
    static var radius: CGFloat { retro ? 4 : 16 }
    static var usesGlow: Bool { !retro }
    static var colorScheme: ColorScheme { .dark }

    static var sweep: LinearGradient {
        LinearGradient(colors: retro ? [go, primary, deep] : [secondary, deep, primary],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Cassette stripe: red, orange, yellow, green, blue.
    static let stripe: [Color] = [Color(red: 0.753, green: 0.224, blue: 0.169),
                                  Color(red: 0.851, green: 0.510, blue: 0.169),
                                  Color(red: 0.890, green: 0.757, blue: 0.235),
                                  Color(red: 0.306, green: 0.549, blue: 0.353),
                                  Color(red: 0.227, green: 0.431, blue: 0.647)]

    /// Felt-tip label lettering (Retro only).
    static func hand(_ size: CGFloat) -> Font { .custom("Caveat-Bold", size: size, relativeTo: .body) }
    /// Faceplate lettering.
    static func plate(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: retro ? .monospaced : .rounded)
    }
}

// MARK: - Background

/// Animated backdrop for the current theme. `pulse` (0…1) reacts to the mic.
struct AuroraBackground: View {
    var pulse: Double = 0

    var body: some View {
        Group {
            if Palette.retro { PaperBackground(pulse: pulse) } else { NeonBackground(pulse: pulse) }
        }
        .ignoresSafeArea()
    }
}

private func drift(_ t: Double, _ speed: Double, _ center: Float, _ amp: Float) -> Float {
    center + amp * Float(sin(t * speed * 2 * .pi))
}

/// Slowly drifting aurora: an animated mesh gradient, blurred, over black.
private struct NeonBackground: View {
    var pulse: Double

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate * (1 + pulse * 3)
            let amp = Float(0.22 + pulse * 0.18)
            let glow = 0.9 + pulse * 0.6
            ZStack {
                Color.black
                MeshGradient(
                    width: 3, height: 3,
                    points: [
                        [0, 0], [drift(t, 0.13, 0.5, amp), 0], [1, 0],
                        [0, drift(t, 0.11, 0.5, amp * 0.9)],
                        [drift(t, 0.09, 0.5, amp * 1.1), drift(t, 0.07, 0.5, amp * 1.1)],
                        [1, drift(t, 0.1, 0.5, amp * 0.9)],
                        [0, 1], [drift(t, 0.12, 0.5, amp), 1], [1, 1]
                    ],
                    colors: [
                        .black, Palette.deep.opacity(0.55 * glow), .black,
                        Palette.secondary.opacity(0.45 * glow), Palette.go.opacity(0.25 * glow), Palette.primary.opacity(0.5 * glow),
                        .black, Palette.secondary.opacity(0.35 * glow), .black
                    ]
                )
                .blur(radius: 40)
                .opacity(min(1, 0.9 + pulse * 0.3))
                // Curtain streaks give it the aurora feel.
                Canvas { g, size in
                    for i in 0..<6 {
                        let phase = t * 0.15 + Double(i) * 1.1
                        let x = size.width * (0.5 + 0.45 * sin(phase))
                        let w = size.width * 0.12
                        let rect = CGRect(x: x - w / 2, y: -size.height * 0.2, width: w, height: size.height * 1.4)
                        let color = i % 2 == 0 ? Palette.secondary : Palette.primary
                        g.fill(Path(rect), with: .linearGradient(
                            Gradient(colors: [.clear, color.opacity(0.18), .clear]),
                            startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)))
                    }
                }
                .blur(radius: 30)
                .rotationEffect(.degrees(-18))
                .blendMode(.screen)
                RadialGradient(colors: [.clear, .black.opacity(0.75)], center: .center, startRadius: 120, endRadius: 600)
            }
        }
    }
}

/// Dark chassis. Uses the skin's scuffed metal when present.
private struct PaperBackground: View {
    var pulse: Double

    var body: some View {
        DeckTapeChassis()

    }
}

// MARK: - Wordmark

/// App name: neon sign, or a cassette label with its stripe.
struct Wordmark: View {
    var body: some View {
        if Palette.retro { retro } else { neon }
    }

    private var neon: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("MIXTAPE")
                .font(.system(size: 40, weight: .black, design: .rounded))
                .foregroundStyle(Palette.sweep)
                .glow(Palette.primary, radius: 10)
            Text("BUILDER")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .tracking(2)
                .foregroundStyle(Palette.secondary)
                .glow(Palette.secondary, radius: 6)
        }
    }

    @ViewBuilder private var retro: some View {
        if skinHas(.wordmark) {
            SkinImage(part: .wordmark)
                .frame(height: 86)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            drawnRetro
        }
    }

    private var drawnRetro: some View {
        VStack(alignment: .leading, spacing: 0) {
            StripeBar()
            VStack(alignment: .leading, spacing: 1) {
                Text("MIXTAPE")
                    .font(.system(size: 32, weight: .black, design: .monospaced))
                    .tracking(-1.5)
                    .foregroundStyle(Palette.text)
                Text("BUILDER · C-60 · HIGH BIAS")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .tracking(2.4)
                    .foregroundStyle(Palette.dim)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.cardFill)
        }
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
            .strokeBorder(Palette.text.opacity(0.85), lineWidth: 1.5))
        .compositingGroup()
        .shadow(color: Palette.text.opacity(0.18), radius: 0, x: 3, y: 3)
    }
}

// MARK: - Components

/// Glassy neon card, or a printed paper panel.
struct PanelCard<Content: View>: View {
    var tint: Color = Palette.secondary
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .background {
                if Palette.kind == .deck {
                    // Deck settings sit flush on the chassis, carved in rather than plated.
                    RoundedRectangle(cornerRadius: Palette.radius, style: .continuous)
                        .fill(Color.black)
                        .overlay(
                            RoundedRectangle(cornerRadius: Palette.radius, style: .continuous)
                                .stroke(LinearGradient(colors: [Color.black.opacity(0.9), Color.white.opacity(0.10)],
                                                        startPoint: .topLeading, endPoint: .bottomTrailing),
                                        lineWidth: 1.5)
                        )
                } else if Palette.retro, skinHas(.faceplate) {
                    SkinImage(part: .faceplate)
                        .clipShape(RoundedRectangle(cornerRadius: Palette.radius, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: Palette.radius, style: .continuous)
                        .fill(Palette.cardFill.opacity(Palette.cardFillOpacity))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: Palette.radius, style: .continuous)
                    .strokeBorder(
                        Palette.usesGlow
                        ? LinearGradient(colors: [tint.opacity(0.9), tint.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        : LinearGradient(colors: [Palette.text.opacity(0.85), Palette.text.opacity(0.85)], startPoint: .top, endPoint: .bottom),
                        lineWidth: Palette.usesGlow ? 1 : 1.5)
            )
            .compositingGroup()
            .shadow(color: Palette.usesGlow ? tint.opacity(0.25) : Palette.text.opacity(0.18),
                    radius: Palette.usesGlow ? 12 : 0,
                    x: Palette.usesGlow ? 0 : 3, y: Palette.usesGlow ? 0 : 3)
    }
}

/// Neon slab, or a bevelled deck key.
struct ActionButtonStyle: ButtonStyle {
    var tint: Color = Palette.primary
    func makeBody(configuration: Configuration) -> some View {
        if Palette.retro {
            DeckKeyStyle(tint: tint, height: 52, fontSize: 16).makeBody(configuration: configuration)
        } else {
            configuration.label
                .font(.headline.weight(.bold))
                .textCase(.uppercase)
                .tracking(1.5)
                .foregroundStyle(Palette.onAccent)
                .padding(.vertical, 12).padding(.horizontal, 18)
                .frame(maxWidth: .infinity)
                .background(LinearGradient(colors: [tint, Palette.deep], startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: tint.opacity(configuration.isPressed ? 0.2 : 0.6), radius: configuration.isPressed ? 4 : 14)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
        }
    }
}

struct PillStyle: ButtonStyle {
    var tint: Color = Palette.secondary
    func makeBody(configuration: Configuration) -> some View {
        let retro = Palette.retro
        return configuration.label
            .font(.caption.weight(.bold))
            .textCase(retro ? .uppercase : nil)
            .tracking(retro ? 1 : 0)
            .foregroundStyle(retro ? Palette.text : tint)
            .padding(.vertical, 6).padding(.horizontal, 12)
            .background(tint.opacity(configuration.isPressed ? 0.42 : (retro ? 0.28 : 0.12)),
                        in: RoundedRectangle(cornerRadius: retro ? 3 : 999, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: retro ? 3 : 999, style: .continuous)
                .strokeBorder(retro ? Palette.text.opacity(0.7) : tint.opacity(0.8), lineWidth: retro ? 1.2 : 1))
    }
}

extension View {
    func sectionLabel(_ tint: Color = Palette.secondary) -> some View {
        self.font(.caption.monospaced().weight(.semibold))
            .textCase(.uppercase)
            .tracking(1.2)
            .foregroundStyle(Palette.retro ? Palette.dim : tint)
    }

    /// Neon glows; retro just gets a soft drop shadow.
    @ViewBuilder func glow(_ color: Color, radius: CGFloat = 8) -> some View {
        if Palette.usesGlow {
            self.shadow(color: color.opacity(0.9), radius: radius).shadow(color: color.opacity(0.4), radius: radius * 2)
        } else {
            self.shadow(color: .black.opacity(0.22), radius: radius * 0.4, y: 1)
        }
    }
}


/// Serializes icon changes, including a theme change while iOS is applying an icon.
@MainActor @Observable final class AppIconController {
    static let shared = AppIconController()
    static let names = ["Classic cassette", "Cassette close-up", "Tape in its deck", "Black tape", "Cream tape"]
    private var desired: String?
    private var updating = false
    var error: String?

    func synchronize(selection: Int, retro: Bool) async {
        // Cassette 4 is the primary icon in every theme.
        desired = (1...5).contains(selection) && selection != 4 ? "CassetteIcon\(selection)" : nil
        guard !updating else { return }
        let app = UIApplication.shared
        guard app.supportsAlternateIcons else { return }
        updating = true
        defer { updating = false }
        while app.alternateIconName != desired {
            let target = desired
            guard app.applicationState == .active else { return }
            do {
                try await app.setAlternateIconName(target)
                error = nil
            } catch {
                self.error = "Couldn’t change the app icon: \(error.localizedDescription) (E320)"
                return
            }
        }
    }
}
