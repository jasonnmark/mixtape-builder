import SwiftUI

/// One button in a DeckPrompt.
struct PromptButton: Identifiable {
    enum Role { case primary, normal, destructive, cancel }
    let id = UUID()
    let title: String
    var role: Role = .normal
    var action: () -> Void = {}
}

/// Opaque, full-contrast stand-in for system alerts, which render as see-through glass.
private struct DeckPrompt: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let message: String?
    let buttons: [PromptButton]

    func body(content: Content) -> some View {
        content.overlay {
            if isPresented {
                ZStack {
                    Color.black.opacity(0.75).ignoresSafeArea()
                    // Scrolls only when large text or landscape overflows.
                    GeometryReader { g in
                        ScrollView {
                            card.padding(.horizontal, 24).padding(.vertical, 20)
                                .frame(maxWidth: .infinity, minHeight: g.size.height)
                                .background(Color.clear.contentShape(Rectangle()).onTapGesture { dismiss() })
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                    .accessibilityAction(.escape) { dismiss() }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: isPresented)
    }

    private var card: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                Text(title).font(.title3.weight(.bold)).foregroundStyle(.white)
                if let message, !message.isEmpty {
                    Text(message).font(.body).foregroundStyle(.white)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            VStack(spacing: 10) {
                ForEach(buttons) { b in
                    Button { tap(b) } label: {
                        Text(b.title)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(PromptKeyStyle(role: b.role))
                }
            }
        }
        .padding(22)
        .frame(maxWidth: 380)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white, lineWidth: 2))
        .accessibilityAddTraits(.isModal)
    }

    /// Outside tap or VoiceOver escape runs Cancel, if there is one.
    private func dismiss() {
        if let c = buttons.first(where: { $0.role == .cancel }) { tap(c) }
    }

    private func tap(_ b: PromptButton) {
        isPresented = false
        b.action()
    }
}

/// Solid fills only; no translucency.
private struct PromptKeyStyle: ButtonStyle {
    let role: PromptButton.Role
    func makeBody(configuration: Configuration) -> some View {
        let (fill, ink): (Color, Color) = switch role {
        case .primary: (.white, .black)
        case .destructive: (Color(red: 0.80, green: 0.10, blue: 0.08), .white)
        case .normal, .cancel: (.black, .white)
        }
        return configuration.label
            .foregroundStyle(ink)
            .background(fill, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 2))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    func deckPrompt(isPresented: Binding<Bool>, title: String, message: String? = nil,
                    buttons: [PromptButton]) -> some View {
        modifier(DeckPrompt(isPresented: isPresented, title: title, message: message, buttons: buttons))
    }
}
