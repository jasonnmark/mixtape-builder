import SwiftUI

struct RecordingKeyStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.16 : 0)
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(configuration.isPressed ? 0.5 : 0), .clear],
                               startPoint: .top, endPoint: .bottom).frame(height: 12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .shadow(color: .black.opacity(configuration.isPressed ? 0.15 : 0.75),
                    radius: configuration.isPressed ? 0 : 2, y: configuration.isPressed ? 0 : 3)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .offset(y: configuration.isPressed ? 2 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
