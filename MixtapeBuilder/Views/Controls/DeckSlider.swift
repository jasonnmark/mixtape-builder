import SwiftUI
import UIKit

// MARK: - Detent math

enum DeckSliderMath {
    /// Values this close to zero snap to centre.
    static let detentBand = 0.06
    static let step = 0.25

    static func value(start: Double, dragX: Double, usableWidth: Double) -> Double {
        guard usableWidth > 0 else { return start }
        let raw = min(1, max(-1, start + dragX / (usableWidth / 2)))
        return abs(raw) < detentBand ? 0 : raw
    }

    /// Next grid step up or down, never skipping one.
    static func stepped(_ v: Double, up: Bool) -> Double {
        let q = v / step
        let n = up ? (q + 1e-9).rounded(.down) + 1 : (q - 1e-9).rounded(.up) - 1
        return min(1, max(-1, n * step))
    }

    /// Cap centre x inside the 328 pt track, from layout.json (10…318).
    static func capX(value: Double) -> Double {
        10 + (min(1, max(-1, value)) + 1) / 2 * 308
    }
}

// MARK: - View

/// Fader: a lettered track PNG with a moving cap, −1…+1, soft centre detent.
/// Fixed 328 × 31 pt design box (layout.json `faders`).
struct DeckSlider: View {
    /// Asset name of the track, which carries its own lettering.
    let track: String
    /// Spoken names for VoiceOver.
    let leading: String
    let trailing: String
    @Binding var value: Double

    @State private var dragStart: Double?
    @State private var haptic: UIImpactFeedbackGenerator?

    static let size = CGSize(width: 328, height: 31)

    init(track: String, leading: String, trailing: String, value: Binding<Double>) {
        self.track = track
        self.leading = leading
        self.trailing = trailing
        self._value = value
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ComposeArt.Picture(track).frame(width: Self.size.width, height: Self.size.height)
            ComposeArt.Picture("fader_cap")
                .scaledToFit()
                .frame(width: 27, height: 15)
                .position(x: DeckSliderMath.capX(value: value), y: 25)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        // Taller touch band than the art.
        .contentShape(Rectangle().inset(by: -8))
        .gesture(drag)
        .onTapGesture(count: 2) { set(0) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(leading) to \(trailing)")
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(DeckSliderMath.stepped(value, up: true))
            case .decrement: set(DeckSliderMath.stepped(value, up: false))
            @unknown default: break
            }
        }
    }

    private var spoken: String {
        if abs(value) < 0.005 { return "Centre" }
        return "\(value < 0 ? leading : trailing) \(Int((abs(value) * 100).rounded())) percent"
    }

    // MARK: Interaction

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { g in
                if dragStart == nil {
                    dragStart = value
                    haptic = UIImpactFeedbackGenerator(style: .light)
                    haptic?.prepare()
                }
                set(DeckSliderMath.value(start: dragStart ?? 0, dragX: g.translation.width, usableWidth: 308))
            }
            .onEnded { _ in
                dragStart = nil
                haptic = nil
            }
    }

    /// Haptic tick whenever the value lands on centre.
    private func set(_ new: Double) {
        guard new != value else { return }
        if new == 0 {
            (haptic ?? UIImpactFeedbackGenerator(style: .light)).impactOccurred()
        }
        value = new
    }
}
