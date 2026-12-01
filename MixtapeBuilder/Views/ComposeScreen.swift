import SwiftUI

/// Recorder: VU meter, rocker, request paper, dials, faders, then Cancel / Build & Play.
/// Laid out at the 370 pt design width from layout.json, then scaled to fit.
struct ComposeScreen: View {
    let listener: SpeechListener
    @Binding var text: String
    let onCancel: () -> Void
    let onBuild: (String) -> Void
    /// Reading the request; the notepad slides up when ready.
    var busy = false

    @State private var options = MixOptions.current
    @State private var micTask: Task<Void, Never>?
    /// Text before this dictation, so live words append to it.
    @State private var baseText = ""
    @State private var buildAfterStop = false
    /// Rocker shows mid-travel while this is set.
    @State private var flipping = false
    @State private var typing = false

    private var listening: Bool { listener.isBusy }
    private var shownText: String {
        guard listening else { return text }
        return [baseText, listener.transcript].filter { !$0.isEmpty }.joined(separator: " ")
    }
    private var canBuild: Bool { !shownText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // Design heights (points), layout.json `recordingScreen`.
    private static let width: CGFloat = 370
    private static let fixedHeight: CGFloat = 173 + 6 + 87 + 7 + 137 + 6 + 235 + 78
    private static let minGap: CGFloat = 6
    private static let idealGap: CGFloat = 27

    var body: some View {
        GeometryReader { g in
            let s = Self.scale(for: g.size)
            let gap = max(Self.minGap, min(Self.idealGap, g.size.height / s - Self.fixedHeight))
            column(gap: gap)
                .frame(width: Self.width, height: Self.fixedHeight + gap)
                .scaleEffect(s, anchor: .top)
                .frame(width: g.size.width, height: g.size.height, alignment: .top)
        }
        // Keyboard covers the lower controls instead of squeezing the layout.
        .ignoresSafeArea(.keyboard)
        .background { DeckTapeChassis().ignoresSafeArea() }
        .onChange(of: options) { _, v in MixOptions.current = v }
        .onAppear { listener.reset() }
        .onDisappear { if listening { listener.cancel() } }
    }

    static func scale(for size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        let byWidth = (size.width - 20) / width
        let byHeight = size.height / (fixedHeight + minGap)
        return max(0.6, min(byWidth, byHeight, 1.6))
    }

    private func column(gap: CGFloat) -> some View {
        VStack(spacing: 0) {
            meter
            rocker.padding(.top, 6)
            paper.padding(.top, 7)
            controls.padding(.top, 6)
            Spacer(minLength: gap)
            footer
        }
    }

    // MARK: Meter

    /// Mount 370 × 173; face (46, 5, 278, 163) inside it.
    private var meter: some View {
        ZStack(alignment: .topLeading) {
            ComposeArt.Picture("meter_mount").frame(width: 370, height: 173)
            ComposeArt.Picture("meter_vents").frame(width: 15, height: 85).offset(x: 18, y: 50)
            ComposeArt.Picture("meter_vents").frame(width: 15, height: 85).offset(x: 338, y: 50)
            ComposeArt.Picture("phillips_screw").frame(width: 6, height: 6).offset(x: 6, y: 6)
            ComposeArt.Picture("phillips_screw").frame(width: 6, height: 6).offset(x: 358, y: 161)
            RecordingVUMeter(level: listener.level, active: listener.state == .listening)
                .frame(width: 278, height: 163)
                .offset(x: 46, y: 5)
        }
        .frame(width: 370, height: 173, alignment: .topLeading)
        // The needle's frame hangs below the glass; never let it eat taps.
        .allowsHitTesting(false)
    }

    // MARK: Rocker

    private enum Pose { case off, mid, on }

    private var pose: Pose {
        if flipping { return .mid }
        switch listener.state {
        case .listening: return .on
        case .starting: return .mid
        default: return .off
        }
    }

    private var rocker: some View {
        Button(action: flip) {
            ZStack(alignment: .topLeading) {
                ComposeArt.Picture(pose == .on ? "rocker_on" : pose == .mid ? "rocker_mid_travel" : "rocker_off")
                    .frame(width: 356, height: 87)
                ComposeArt.Picture("record_legend").frame(width: 104, height: 34).offset(x: 251, y: 19)
                if ComposeArt.showFlipHint {
                    ComposeArt.Picture("flip_to_stop").frame(width: 104, height: 16).offset(x: 251, y: 52)
                }
            }
            .frame(width: 356, height: 87, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Record")
        .accessibilityValue(listening ? "On" : "Off")
        .accessibilityHint(listening ? "Stops dictation and keeps the words" : "Starts dictation")
    }

    private func showMidTravel() {
        flipping = true
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            flipping = false
        }
    }

    private func flip() {
        showMidTravel()
        if listening {
            listener.stopNow()
            return
        }
        typing = false
        baseText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        micTask = Task {
            let heard = await listener.listen(manual: true)
            if !heard.isEmpty { text = [baseText, heard].filter { !$0.isEmpty }.joined(separator: " ") }
            if buildAfterStop {
                buildAfterStop = false
                build()
            }
        }
    }

    // MARK: Paper

    /// Paper rules sit at y 45, 72, 99, 126: three 27 pt lines from y 45.
    private static let lineFont = UIFont(name: "CourierNewPSMT", size: 17)
        ?? .monospacedSystemFont(ofSize: 17, weight: .regular)
    private static let linePitch: CGFloat = 27

    private var paper: some View {
        ZStack(alignment: .topLeading) {
            ComposeArt.Picture("request_paper").frame(width: 356, height: 137)
            ComposeArt.Picture("request_title").frame(width: 230, height: 17).offset(x: 14, y: 13)
            // Three ruled lines; longer text scrolls a whole line at a time.
            RequestPaperText(text: listening ? .constant(shownText) : $text,
                             editable: !listening, focused: $typing,
                             font: Self.lineFont, linePitch: Self.linePitch,
                             color: UIColor(red: 0.20, green: 0.17, blue: 0.13, alpha: 1),
                             tint: UIColor(red: 0.55, green: 0.12, blue: 0.08, alpha: 1))
                .frame(width: 326, height: Self.linePitch * 3)
                // Padding, not offset: offset moves pixels but not UIKit touch areas.
                .padding(.leading, 15)
                .padding(.top, 45 - 3)
            // Mic errors sit beside the title, clear of the ruled lines.
            if case .failed(let message) = listener.state {
                Text(message).font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color(red: 0.62, green: 0.10, blue: 0.06))
                    .lineLimit(3).minimumScaleFactor(0.6)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 100, height: 34, alignment: .topTrailing)
                    .padding(.leading, 246).padding(.top, 6)
                    .allowsHitTesting(false)
            }
            // Scuffs sit over the words; touches pass through.
            ComposeArt.Picture("request_scruff_overlay").frame(width: 356, height: 137)
                .allowsHitTesting(false)
        }
        .frame(width: 356, height: 137, alignment: .topLeading)

    }

    // MARK: Dials and faders

    /// Panel 370 × 235: dial centres (94, 85) and (277, 85); fader tracks at y 148 and 192.
    private var controls: some View {
        ZStack(alignment: .topLeading) {
            ComposeArt.Picture("controls_panel").frame(width: 370, height: 235)
            ComposeArt.Picture("control_separator").frame(width: 333, height: 2).offset(x: 18.5, y: 139)
            DeckDial(title: "SONGS", values: MixOptions.songChoices, frames: ComposeArt.songFrames,
                     label: { "\($0)" }, selection: $options.songCount)
                .offset(x: 1.5, y: 0)
            DeckDial(title: "EXACT MATCHES", values: MixOptions.exactChoices, frames: ComposeArt.exactFrames,
                     label: { $0.map { "\($0)" } ?? "ALL" }, selection: $options.exactMatches)
                .offset(x: 184.5, y: 0)
            DeckSlider(track: "fader_discovery_track", leading: "Indy", trailing: "Popular",
                       value: $options.popularity)
                .offset(x: 21, y: 148)
            DeckSlider(track: "fader_collection_track", leading: "My Library", trailing: "New",
                       value: $options.freshness)
                .offset(x: 21, y: 192)
        }
        .frame(width: 370, height: 235, alignment: .topLeading)
        // Positioned dial labels report hit areas past the panel; keep touches inside it.
        .clipShape(Rectangle())
    }

    // MARK: Footer

    /// Transport plate 370 × 78; Cancel (7, 11.5), Build & Play (132, 11.5).
    private var footer: some View {
        ZStack(alignment: .topLeading) {
            ComposeArt.Picture("transport_panel").frame(width: 370, height: 78)
            Button(action: cancel) {
                ComposeArt.Picture("cancel").frame(width: 119, height: 55)
            }
            .buttonStyle(DeckPressStyle())
            .offset(x: 7, y: 11.5)
            .accessibilityLabel("Cancel")
            Button(action: build) {
                Color.clear.frame(width: 230, height: 55)
                    .overlay { if busy { ProgressView().tint(.white).controlSize(.large) } }
            }
                .buttonStyle(BuildKeyStyle(ready: canBuild))
                .disabled(!canBuild || busy)
                .offset(x: 132, y: 11.5)
                .accessibilityLabel(busy ? "Reading your request" : "Build and play")
        }
        .frame(width: 370, height: 78, alignment: .topLeading)
    }

    // MARK: Actions

    private func build() {
        if listening {
            // Finish dictation first; the mic task then builds.
            buildAfterStop = true
            listener.stopNow()
            return
        }
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !busy else { return }
        MixOptions.current = options
        onBuild(request)
    }

    private func cancel() {
        buildAfterStop = false
        if listening { listener.cancel() }
        micTask?.cancel()
        onCancel()
    }
}

/// Grey when empty, red when there is a request, pressed face while held.
private struct BuildKeyStyle: ButtonStyle {
    let ready: Bool
    func makeBody(configuration: Configuration) -> some View {
        let name = !ready ? "build_play_empty" : configuration.isPressed ? "build_play_pressed" : "build_play_ready"
        return ComposeArt.Picture(name)
            .frame(width: 230, height: 55)
            .overlay { configuration.label }
            .contentShape(Rectangle())
    }
}
