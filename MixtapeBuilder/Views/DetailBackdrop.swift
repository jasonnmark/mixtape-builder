import SwiftUI

/// Retro: the expanded track list sits on its own paper slip.
struct DetailBackdrop: ViewModifier {
    func body(content: Content) -> some View {
        if Palette.retro {
            content
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.cardFill.opacity(0.75))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Palette.text.opacity(0.45), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        } else {
            content
        }
    }
}
