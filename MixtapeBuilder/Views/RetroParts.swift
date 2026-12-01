import SwiftUI

// MARK: - Cassette deck pieces (Retro theme)

/// Rainbow label stripe from a cassette J-card.
struct StripeBar: View {
    var vertical = false
    var thickness: CGFloat = 7

    var body: some View {
        let bars = ForEach(Array(Palette.stripe.enumerated()), id: \.offset) { _, c in
            Rectangle().fill(c)
        }
        Group {
            if vertical { VStack(spacing: 0) { bars }.frame(width: thickness) }
            else { HStack(spacing: 0) { bars }.frame(height: thickness) }
        }
    }
}

/// Tape window with two reels; they turn while a mixtape is building.
struct TapeWindow: View {
    var spinning: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !spinning)) { ctx in
            let angle = spinning ? (ctx.date.timeIntervalSinceReferenceDate * 70).truncatingRemainder(dividingBy: 360) : 0
            HStack(spacing: 8) {
                reel(angle)
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color(red: 0.24, green: 0.18, blue: 0.13))
                    .frame(height: 13)
                    .overlay(
                        LinearGradient(colors: [.white.opacity(0.10), .clear, .white.opacity(0.06)],
                                       startPoint: .top, endPoint: .bottom))
                reel(-angle)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(red: 0.086, green: 0.067, blue: 0.051))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Palette.text.opacity(0.65), lineWidth: 1.2)
            )
        }
    }

    private func reel(_ angle: Double) -> some View {
        ZStack {
            Circle().fill(Color(red: 0.20, green: 0.15, blue: 0.11))
            Circle().strokeBorder(Color(red: 0.42, green: 0.33, blue: 0.24), lineWidth: 1)
            Circle().fill(Palette.text.opacity(0.92)).padding(11)
            ForEach(0..<6, id: \.self) { i in
                Capsule()
                    .fill(Color(red: 0.20, green: 0.15, blue: 0.11))
                    .frame(width: 3, height: 9)
                    .offset(y: -7)
                    .rotationEffect(.degrees(Double(i) * 60 + angle))
            }
        }
        .frame(width: 42, height: 42)
    }
}

/// Graphic-EQ slider bank. Caps ride the mic level, or idle with a slow wave.
struct EQStrip: View {
    var level: Float = 0
    var active: Bool = false
    var bands = 11
    var height: CGFloat = 56

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !active)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 0) {
                ForEach(0..<bands, id: \.self) { i in
                    slot(value: value(i, t)).frame(maxWidth: .infinity)
                }
            }
            .frame(height: height)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.722, green: 0.690, blue: 0.627),
                                                  Color(red: 0.612, green: 0.580, blue: 0.518)],
                                         startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Palette.text.opacity(0.55), lineWidth: 1)
            )
        }
    }

    /// 0…1 fader position; centred when idle.
    private func value(_ i: Int, _ t: Double) -> Double {
        let wave = sin(t * (active ? 5.2 : 1.1) + Double(i) * 0.75)
        let amp = active ? (0.10 + Double(level) * 0.55) : 0.07
        let tilt = active ? 0.0 : (Double(i) - Double(bands - 1) / 2) * 0.012
        return min(0.96, max(0.04, 0.5 + wave * amp + tilt))
    }

    private func slot(value: Double) -> some View {
        GeometryReader { geo in
            let capH: CGFloat = 11
            let travel = geo.size.height - capH
            ZStack(alignment: .top) {
                // Slot and its centre detent.
                Capsule()
                    .fill(Color(red: 0.16, green: 0.13, blue: 0.10))
                    .frame(width: 3)
                    .frame(maxWidth: .infinity)
                Rectangle()
                    .fill(Palette.text.opacity(0.55))
                    .frame(width: 13, height: 1)
                    .frame(maxWidth: .infinity)
                    .offset(y: geo.size.height / 2)
                // Fader cap.
                ZStack {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [Color(red: 0.99, green: 0.97, blue: 0.93),
                                                      Color(red: 0.72, green: 0.67, blue: 0.58)],
                                             startPoint: .top, endPoint: .bottom))
                    RoundedRectangle(cornerRadius: 2)
                        .strokeBorder(Color(red: 0.16, green: 0.13, blue: 0.10).opacity(0.85), lineWidth: 0.8)
                    Rectangle()
                        .fill(Color(red: 0.16, green: 0.13, blue: 0.10))
                        .frame(height: 1.4)
                }
                .frame(width: 19, height: capH)
                .frame(maxWidth: .infinity)
                .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
                .offset(y: (1 - value) * travel)
            }
        }
    }
}

/// Piano-key transport button: bevelled cap that travels on press.
struct DeckKeyStyle: ButtonStyle {
    var tint: Color = Palette.primary
    var height: CGFloat = 58
    var fontSize: CGFloat = 21
    var ink: Color { Palette.onAccent }

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        return configuration.label
            .font(.system(size: fontSize, weight: .heavy, design: .monospaced))
            .tracking(4)
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(colors: [tint.opacity(0.96), tint, tint.opacity(0.80)],
                                             startPoint: .top, endPoint: .bottom))
                    // Moulded top face and the groove across it.
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.32), .clear], startPoint: .top, endPoint: .bottom))
                        .frame(height: height * 0.45)
                    Rectangle()
                        .fill(ink.opacity(0.22))
                        .frame(height: 1)
                        .padding(.horizontal, 12)
                        .padding(.top, 9)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(ink.opacity(0.75), lineWidth: 1.2)
            )
            .compositingGroup()
            .offset(y: down ? 3 : 0)
            .shadow(color: ink.opacity(0.9), radius: 0, y: down ? 1 : 4)
            .shadow(color: .black.opacity(0.28), radius: down ? 2 : 6, y: down ? 1 : 4)
            .padding(.bottom, 4)
    }
}

/// One saved mixtape drawn as a cassette J-card.
/// The label area and the trailing control are separate buttons, so neither
/// swallows the other's taps.
struct JCardRow<Trailing: View>: View {
    let title: String
    let meta: String
    var missing: Bool = false
    var onTapLabel: () -> Void = {}
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 0) {
            if !skinHas(.labelPlate) { StripeBar(vertical: true, thickness: 22) }
            HStack(spacing: 10) {
                Button(action: onTapLabel) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(Palette.hand(25))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Text(meta.uppercased())
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(missing ? Palette.warn : Palette.dim)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                trailing
            }
            .padding(.horizontal, skinHas(.labelPlate) ? 24 : 11)
            .padding(.vertical, skinHas(.labelPlate) ? 16 : 9)
        }
        .frame(minHeight: skinHas(.labelPlate) ? 96 : 0)
        .background {
            if skinHas(.labelPlate) { SkinImage(part: .labelPlate) }
            else { Palette.cardFill }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .overlay {
            if !skinHas(.labelPlate) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Palette.text.opacity(0.85), lineWidth: 1.5)
            }
        }
        .compositingGroup()
        .shadow(color: Palette.text.opacity(0.18), radius: 0, x: 3, y: 3)
    }
}
