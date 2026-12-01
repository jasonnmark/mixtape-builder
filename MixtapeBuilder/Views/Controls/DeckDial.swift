import SwiftUI
import UIKit

// MARK: - Ink

/// Colours and lettering shared by the deck controls.
enum DeckControlInk {
    static let cream = Color(red: 0xDC / 255, green: 0xCF / 255, blue: 0xAD / 255)
    static let orange = Color(red: 0xE6 / 255, green: 0x91 / 255, blue: 0x30 / 255)
    static let enamel = Color(red: 0.075, green: 0.068, blue: 0.060)
    static let slot = Color(red: 0.035, green: 0.032, blue: 0.028)

    static func font(_ size: CGFloat) -> Font { .custom("CourierNewPS-BoldMT", fixedSize: size) }
}

// MARK: - Math

/// Angles in degrees, clockwise from 12 o'clock.
enum DeckDialMath {
    static let limit = 129.0
    /// Inside this radius the finger's angle is too jumpy to use.
    static let deadRadius = 20.0

    static func clamp(_ angle: Double) -> Double { min(max(angle, -limit), limit) }

    /// Index of the value angle closest to `angle`.
    static func nearestIndex(angle: Double, angles: [Double]) -> Int {
        angles.indices.min { abs(angles[$0] - angle) < abs(angles[$1] - angle) } ?? 0
    }

    /// Screen coordinates, y down.
    static func touchAngle(dx: Double, dy: Double) -> Double { atan2(dx, -dy) * 180 / .pi }

    static func wrap(_ degrees: Double) -> Double {
        var x = degrees.truncatingRemainder(dividingBy: 360)
        if x > 180 { x -= 360 } else if x < -180 { x += 360 }
        return x
    }
}

// MARK: - View

/// Sprite knob over a fixed printed scale. Drag in an arc to turn it.
/// Fixed 185 × 140 pt design box; the scale centre sits at (92.5, 85).
struct DeckDial<Value: Hashable>: View {
    let title: String
    let values: [Value]
    /// Sprite frame for each value, from layout.json.
    let frames: [Int]
    let label: (Value) -> String
    @Binding var selection: Value

    @State private var drag: DragState?
    @State private var haptic: UISelectionFeedbackGenerator?
    /// Resets on cancel too, where onEnded never runs.
    @GestureState private var touching = false

    private struct DragState {
        var angle: Double
        /// Finger angle at the last usable move; nil inside the dead radius.
        var lastTouch: Double?
    }

    static var size: CGSize { CGSize(width: 185, height: 140) }
    private let center = CGPoint(x: 92.5, y: 85)
    private let labelRadius: CGFloat = 52
    private let tickRadius: (CGFloat, CGFloat) = (39, 43.3)

    init(title: String, values: [Value], frames: [Int], label: @escaping (Value) -> String,
         selection: Binding<Value>) {
        self.title = title
        self.values = values
        self.frames = frames
        self.label = label
        self._selection = selection
    }

    private var index: Int { values.firstIndex(of: selection) ?? 0 }
    private var angles: [Double] { frames.map { ComposeArt.frameAngles[min(max($0, 0), 100)] } }
    private var shownFrame: Int {
        if let d = drag { return ComposeArt.nearestFrame(to: d.angle) }
        return frames.indices.contains(index) ? frames[index] : 0
    }

    var body: some View {
        ZStack {
            Text(title.uppercased())
                .font(DeckControlInk.font(13))
                .tracking(1.5)
                .foregroundStyle(DeckControlInk.cream)
                .fixedSize()
                .position(x: center.x, y: 17)
            scale
            knob
                .frame(width: 69, height: 74)
                .position(x: center.x, y: center.y + 6.2)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .contentShape(Rectangle())
        .gesture(gesture)
        .onChange(of: touching) { _, on in if !on { drag = nil; haptic = nil } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(values.isEmpty ? "" : label(selection))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(by: 1)
            case .decrement: step(by: -1)
            @unknown default: break
            }
        }
    }

    // MARK: Drawing

    private func point(_ degrees: Double, _ r: CGFloat) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: center.x + r * sin(a), y: center.y - r * cos(a))
    }

    private var scale: some View {
        ZStack {
            ForEach(values.indices, id: \.self) { i in
                let on = i == index
                Path { p in
                    p.move(to: point(angles[i], tickRadius.0))
                    p.addLine(to: point(angles[i], tickRadius.1))
                }
                .stroke(on ? DeckControlInk.orange : DeckControlInk.cream.opacity(0.8),
                        style: StrokeStyle(lineWidth: on ? 1.8 : 1.1, lineCap: .round))
                Text(label(values[i]))
                    .font(DeckControlInk.font(on ? 12 : 11))
                    .foregroundStyle(on ? DeckControlInk.orange : DeckControlInk.cream)
                    .fixedSize()
                    .position(point(angles[i], labelRadius))
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var knob: some View {
        if let cell = ComposeArt.dialFrame(shownFrame) {
            Image(decorative: cell, scale: 3).resizable().interpolation(.high)
        } else {
            Circle().fill(DeckControlInk.enamel)
                .overlay(Circle().strokeBorder(DeckControlInk.cream, lineWidth: 1))
                .padding(4)
        }
    }

    // MARK: Interaction

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .local)
            .updating($touching) { _, on, _ in on = true }
            .onChanged { g in
                guard values.count > 1, angles.count == values.count else { return }
                if drag == nil {
                    let sx = Double(g.startLocation.x - center.x), sy = Double(g.startLocation.y - center.y)
                    drag = DragState(angle: angles[index],
                                     lastTouch: hypot(sx, sy) < DeckDialMath.deadRadius
                                         ? nil : DeckDialMath.touchAngle(dx: sx, dy: sy))
                    haptic = UISelectionFeedbackGenerator()
                    haptic?.prepare()
                }
                guard var d = drag else { return }
                // Knob follows the finger's arc around the centre.
                let dx = Double(g.location.x - center.x), dy = Double(g.location.y - center.y)
                if hypot(dx, dy) < DeckDialMath.deadRadius {
                    d.lastTouch = nil
                } else {
                    let a = DeckDialMath.touchAngle(dx: dx, dy: dy)
                    if let last = d.lastTouch {
                        d.angle = DeckDialMath.clamp(d.angle + DeckDialMath.wrap(a - last))
                    }
                    d.lastTouch = a
                }
                drag = d
                let i = DeckDialMath.nearestIndex(angle: d.angle, angles: angles)
                if i != index {
                    selection = values[i]
                    haptic?.selectionChanged()
                    haptic?.prepare()
                }
            }
            .onEnded { _ in
                // Release snaps to the chosen value's frame.
                drag = nil
                haptic = nil
            }
    }

    private func step(by delta: Int) {
        guard !values.isEmpty else { return }
        let i = min(max(index + delta, 0), values.count - 1)
        if i != index { selection = values[i] }
    }
}

// MARK: - Preview

private struct DeckDialPreview: View {
    @State private var songs = 30
    @State private var exact: Int? = 6

    var body: some View {
        HStack(spacing: 0) {
            DeckDial(title: "Songs", values: MixOptions.songChoices, frames: ComposeArt.songFrames,
                     label: { "\($0)" }, selection: $songs)
            DeckDial(title: "Exact Matches", values: MixOptions.exactChoices, frames: ComposeArt.exactFrames,
                     label: { $0.map { "\($0)" } ?? "ALL" }, selection: $exact)
        }
        .background(Color(red: 0.06, green: 0.05, blue: 0.04))
    }
}

#Preview("DeckDial") { DeckDialPreview() }
