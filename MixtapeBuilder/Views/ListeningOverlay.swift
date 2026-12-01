import SwiftUI

/// Full-screen listening mode: pulsing ring, live transcript, Done / Cancel.
struct ListeningOverlay: View {
    let listener: SpeechListener
    let onDone: () -> Void
    let onCancel: () -> Void

    @State private var smoothed: Double = 0
    private var state: SpeechListener.State { listener.state }
    private var transcript: String { listener.transcript }

    var body: some View {
        Group {
            if Palette.retro {
                DeckRecordingScreen(state: state, level: listener.level, transcript: transcript,
                                    statusText: listener.statusText, onDone: onDone, onCancel: onCancel)
            } else {
                neonScreen
            }
        }
        .onChange(of: listener.level) { _, value in
            withAnimation(.easeOut(duration: 0.12)) { smoothed = smoothed * 0.6 + Double(value) * 0.4 }
        }
    }

    private var neonScreen: some View {
        ZStack {
            AuroraBackground(pulse: smoothed).ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer()
                ring
                Text(state == .starting ? "GETTING READY" : "LISTENING")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .tracking(4).foregroundStyle(Palette.sweep)
                    .glow(Palette.primary, radius: 10)
                Text(transcript.isEmpty ? (state == .starting ? (listener.statusText.isEmpty ? "One sec…" : listener.statusText) : "Say what you want to hear") : transcript)
                    .font(.title3.weight(.medium)).multilineTextAlignment(.center)
                    .foregroundStyle(transcript.isEmpty ? Palette.dim : Palette.text)
                    .padding(.horizontal, 28).frame(minHeight: 80)
                Spacer()
                HStack(spacing: 16) {
                    Button(action: onCancel) { Label("Cancel", systemImage: "xmark") }
                        .buttonStyle(ActionButtonStyle(tint: Palette.primary))
                    Button(action: onDone) { Label("Done", systemImage: "checkmark") }
                        .buttonStyle(ActionButtonStyle(tint: Palette.go))
                        .disabled(transcript.isEmpty).opacity(transcript.isEmpty ? 0.5 : 1)
                }.padding(.horizontal, 24).padding(.bottom, 36)
            }
        }
    }

    private var ring: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let base: CGFloat = 150
            ZStack {
                // Expanding echo rings.
                ForEach(0..<3, id: \.self) { i in
                    let phase = (t * 0.6 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .strokeBorder(Palette.secondary.opacity((1 - phase) * 0.5), lineWidth: 2)
                        .frame(width: base + CGFloat(phase) * 160, height: base + CGFloat(phase) * 160)
                }
                // Level-driven halo.
                Circle()
                    .fill(RadialGradient(colors: [Palette.primary.opacity(0.55), Palette.deep.opacity(0.15), .clear],
                                         center: .center, startRadius: 10, endRadius: 120))
                    .frame(width: base + 40, height: base + 40)
                    .scaleEffect(1 + smoothed * 0.6)
                    .blur(radius: 12)
                // Main ring.
                Circle()
                    .strokeBorder(AngularGradient(colors: [Palette.secondary, Palette.deep, Palette.primary, Palette.secondary], center: .center,
                                                  angle: .degrees(t * 60)), lineWidth: 6)
                    .frame(width: base, height: base)
                    .scaleEffect(1 + smoothed * 0.25)
                    .glow(Palette.secondary, radius: 14)
                Image(systemName: state == .starting ? "ellipsis" : "waveform")
                    .font(.system(size: 54, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .glow(Palette.primary, radius: 8)
                    .scaleEffect(1 + smoothed * 0.35)
            }
            .frame(height: base + 180)
        }
    }
}
