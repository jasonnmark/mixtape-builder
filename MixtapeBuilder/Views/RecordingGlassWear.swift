import SwiftUI

/// Fixed scuffs over both the glass and live text; never intercepts gestures.
struct RecordingGlassWear: View {
    var body: some View {
        Canvas { context, size in
            for index in 0..<95 {
                let x = CGFloat((index * 137 + 17) % 997) / 997 * size.width
                let y = CGFloat((index * 271 + 53) % 991) / 991 * size.height
                var scratch = Path()
                scratch.move(to: CGPoint(x: x, y: y))
                scratch.addLine(to: CGPoint(x: x + CGFloat(2 + index % 17), y: y - CGFloat(1 + index % 5)))
                context.stroke(scratch, with: .color(Color(red: 0.77, green: 0.67, blue: 0.46).opacity(index % 7 == 0 ? 0.19 : 0.075)), lineWidth: index % 7 == 0 ? 0.7 : 0.35)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
