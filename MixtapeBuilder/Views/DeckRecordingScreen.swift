import SwiftUI

struct DeckRecordingScreen: View {
    let state: SpeechListener.State
    let level: Float
    let transcript: String
    let statusText: String
    let onDone: () -> Void
    let onCancel: () -> Void
    @State private var startedAt: Date?
    @State private var stoppedAt: Date?
    private let cream = Color(red: 0.86, green: 0.81, blue: 0.68)
    private var active: Bool { state == .listening }
    private var status: String {
        switch state {
        case .starting: "GETTING READY"
        case .listening: "LISTENING"
        case .failed: "RECORDING STOPPED"
        case .finished: "FINISHING"
        case .idle: "READY"
        }
    }
    private var hint: String {
        if case .failed(let message) = state { return message }
        return state == .starting ? (statusText.isEmpty ? "Starting microphone…" : statusText) : "Say what you want to hear"
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 8) {
                ScrollView {
                    VStack(spacing: 8) {
                        header
                        HStack(spacing: 8) {
                            RecordingVUMeter(level: level, active: active)
                            counter
                        }.frame(height: 112)
                        Image(decorative: RecordingArt.cassette, scale: 3)
                            .resizable().scaledToFit().accessibilityHidden(true)
                        transcriptScreen(height: max(145, geometry.size.height - 405))
                    }
                    .padding(.top, 4)
                }.scrollBounceBehavior(.basedOnSize)
                HStack(spacing: 8) {
                    Button(action: onCancel) {
                        Image(decorative: RecordingArt.cancel, scale: 3).resizable().scaledToFit()
                    }.accessibilityLabel("Cancel recording")
                    Button(action: onDone) {
                        Image(decorative: RecordingArt.done, scale: 3).resizable().scaledToFit()
                    }
                    .accessibilityLabel("Done recording")
                    .accessibilityHint("Use the captured request")
                    .disabled(transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !active)
                    .opacity(transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !active ? 0.5 : 1)
                }
                .buttonStyle(RecordingKeyStyle())
                .frame(maxHeight: 78)
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background { DeckTapeChassis().ignoresSafeArea() }
        .foregroundStyle(cream)
        .onAppear { if active && startedAt == nil { startedAt = .now } }
        .onChange(of: active) { _, listening in
            if listening { startedAt = .now; stoppedAt = nil }
            else if startedAt != nil { stoppedAt = .now }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(decorative: RecordingArt.logo, scale: 3).resizable().scaledToFit()
                .frame(maxWidth: 156).accessibilityHidden(true)
            Text(status).font(.custom("CourierNewPS-BoldMT", size: 13))
                .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44)
                .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 5))
        }.frame(height: 64)
    }

    private var counter: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(active ? Color.red : Color(red: 0.24, green: 0.08, blue: 0.05))
                    .frame(width: 13, height: 13)
                    .shadow(color: .red.opacity(active ? 0.65 : 0), radius: 5)
                Text("REC").font(.custom("CourierNewPS-BoldMT", size: 14))
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = Int(max(0, (stoppedAt ?? context.date).timeIntervalSince(startedAt ?? context.date)))
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                    .font(.custom("CourierNewPS-BoldMT", size: 28)).monospacedDigit()
                    .foregroundStyle(Color(red: 0.90, green: 0.57, blue: 0.19))
                    .accessibilityLabel("Recording time \(seconds) seconds")
            }
            Text(active ? "VOICE CAPTURE" : "MICROPHONE")
                .font(.custom("CourierNewPSMT", size: 9)).tracking(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(cream.opacity(0.3), lineWidth: 1); RecordingGlassWear() }
    }

    private func transcriptScreen(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                Text("LIVE TRANSCRIPTION").font(.custom("CourierNewPSMT", size: 10)).tracking(1.5)
            }.foregroundStyle(cream.opacity(0.75))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(transcript.isEmpty ? hint : transcript)
                            .font(.custom("CourierNewPSMT", size: 17, relativeTo: .body))
                            .foregroundStyle(transcript.isEmpty ? cream.opacity(0.65) : cream)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                        Color.clear.frame(height: 1).id("transcriptEnd")
                    }
                }
                .onChange(of: transcript) { _, _ in proxy.scrollTo("transcriptEnd", anchor: .bottom) }
            }
        }
        .padding(16)
        .frame(height: height, alignment: .topLeading)
        .background {
            ZStack { Color(red: 0.015, green: 0.028, blue: 0.025); DeckTapeChassis().opacity(0.13) }
        }
        .overlay { RecordingGlassWear() }
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(cream.opacity(0.45), lineWidth: 1.2) }
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .shadow(color: .black, radius: 2, y: 2)
    }
}
