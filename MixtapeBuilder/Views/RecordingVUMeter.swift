import SwiftUI

struct RecordingVUMeter: View {
    let level: Float
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Scale half-width either side of vertical, degrees.
    static let halfSweep = 48.0

    /// SpeechListener supplies RMS × 8. A perceptual curve makes speech visible,
    /// while the floor prevents silence from moving the needle.
    static func deflection(_ level: Float, active: Bool) -> Double {
        guard active, level.isFinite else { return 0 }
        let amplitude = max(0, min(1, Double(level)) - 0.01) / 0.99
        return log1p(amplitude * 14) / log(15)
    }

    var body: some View {
        if ComposeArt.image("meter_face") != nil {
            artMeter
        } else {
            drawnMeter
        }
    }

    /// layout.json `meter`: 256 × 151 pt face, needle pivot (128, 285.6), ±22.6°.
    private var artMeter: some View {
        let value = Self.deflection(level, active: active)
        let motion: Animation = reduceMotion
            ? .linear(duration: 0.08)
            : .spring(response: 0.18, dampingFraction: 0.72)
        return ZStack(alignment: .topLeading) {
            ComposeArt.Picture("meter_face").frame(width: 256, height: 151)
            ZStack(alignment: .topLeading) {
                ComposeArt.Picture("meter_needle")
                    .frame(width: 12, height: 240)
                    .rotationEffect(.degrees(-22.6 + value * 45.2),
                                    anchor: UnitPoint(x: 0.5, y: 0.9875))
                    .offset(x: 122, y: 48.6)
                    .animation(motion, value: value)
            }
            .frame(width: 256, height: 151, alignment: .topLeading)
            .mask { ComposeArt.Picture("meter_glass_mask").frame(width: 256, height: 151) }
        }
        .frame(width: 256, height: 151)
        .modifier(FitDesign(size: CGSize(width: 256, height: 151)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue(active ? "\(Int(value * 100)) percent" : "Microphone inactive")
    }

    private var drawnMeter: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let value = Self.deflection(level, active: active)
            let pivot = CGPoint(x: width * 0.5, y: height * 0.93)
            let angle = Angle.degrees(-Self.halfSweep + value * Self.halfSweep * 2)
            let motion: Animation = reduceMotion
                ? .linear(duration: 0.08)
                : .spring(response: 0.18, dampingFraction: 0.72)
            ZStack {
                if skinHas(.vuFace) {
                    SkinImage(part: .vuFace)
                        .frame(width: width, height: height)
                } else {
                    DrawnFace(pivot: pivot, radius: height * 0.66)
                }
                needle(height: height)
                    .rotationEffect(angle, anchor: .bottom)
                    .position(x: pivot.x, y: pivot.y - needleLength(height) / 2)
                    .animation(motion, value: value)
                cap(width: width)
                    .position(pivot)
            }
            .frame(width: width, height: height)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue(active ? "\(Int(Self.deflection(level, active: active) * 100)) percent" : "Microphone inactive")
    }

    private func needleLength(_ height: CGFloat) -> CGFloat {
        skinHas(.vuNeedle) ? height * 0.78 : height * 0.62
    }

    @ViewBuilder private func needle(height: CGFloat) -> some View {
        let length = needleLength(height)
        if skinHas(.vuNeedle) {
            // Art is 24 × 360 px, pivot at bottom centre.
            SkinImage(part: .vuNeedle)
                .frame(width: length * 24 / 360, height: length)
        } else {
            Rectangle().fill(DeckControlInk.orange)
                .frame(width: 1.6, height: length)
                .shadow(color: .black.opacity(0.3), radius: 0.6, x: 1, y: 1)
        }
    }

    @ViewBuilder private func cap(width: CGFloat) -> some View {
        let side = width * 0.17
        if skinHas(.vuCap) {
            SkinImage(part: .vuCap).frame(width: side, height: side)
        } else {
            Circle().fill(.black.gradient)
                .overlay(Circle().stroke(Color(red: 0.46, green: 0.39, blue: 0.26), lineWidth: 1))
                .frame(width: side, height: side)
        }
    }
}

/// Scales a fixed design-size view to fit its proposed frame, aspect kept.
struct FitDesign: ViewModifier {
    let size: CGSize
    func body(content: Content) -> some View {
        GeometryReader { g in
            let s = min(g.size.width / size.width, g.size.height / size.height)
            content
                .frame(width: size.width, height: size.height)
                .scaleEffect(s, anchor: .center)
                .frame(width: g.size.width, height: g.size.height)
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
    }
}

/// Placeholder face: dark panel, cream scale arc, orange top end.
private struct DrawnFace: View {
    let pivot: CGPoint
    let radius: CGFloat

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(DeckControlInk.enamel))
            let half = RecordingVUMeter.halfSweep
            func point(_ degrees: Double, _ r: CGFloat) -> CGPoint {
                let a = degrees * .pi / 180
                return CGPoint(x: pivot.x + r * sin(a), y: pivot.y - r * cos(a))
            }
            func arc(from a: Double, to b: Double, r: CGFloat) -> Path {
                var p = Path()
                p.move(to: point(a, r))
                for i in 1...32 { p.addLine(to: point(a + (b - a) * Double(i) / 32, r)) }
                return p
            }
            let redStart = half * 0.55
            ctx.stroke(arc(from: -half, to: redStart, r: radius), with: .color(DeckControlInk.cream), lineWidth: 1.5)
            ctx.stroke(arc(from: redStart, to: half, r: radius), with: .color(DeckControlInk.orange), lineWidth: 3)
            var ticks = Path()
            for i in 0...10 {
                let a = -half + half * 2 * Double(i) / 10
                let long = i % 5 == 0
                ticks.move(to: point(a, radius))
                ticks.addLine(to: point(a, radius + (long ? 10 : 6)))
            }
            ctx.stroke(ticks, with: .color(DeckControlInk.cream), lineWidth: 1)
            let vu = ctx.resolve(Text("VU").font(DeckControlInk.font(13)).foregroundStyle(DeckControlInk.cream))
            ctx.draw(vu, at: CGPoint(x: pivot.x, y: pivot.y - radius * 0.45))
        }
    }
}

#Preview("RecordingVUMeter") {
    VStack(spacing: 16) {
        RecordingVUMeter(level: 0, active: false)
        RecordingVUMeter(level: 0.12, active: true)
        RecordingVUMeter(level: 1, active: true)
    }
    .frame(width: 300)
    .frame(height: 480)
    .padding()
    .background(Color(red: 0.16, green: 0.14, blue: 0.12))
}
