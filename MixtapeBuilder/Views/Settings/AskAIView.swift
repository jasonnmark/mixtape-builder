import SwiftUI

/// Debug: type anything, see the model's plain-English reply.
struct AskAIView: View {
    enum Engine: String, CaseIterable, Identifiable {
        case cloud, onDevice
        var id: String { rawValue }
        var label: String { self == .cloud ? "Cloud" : "On-device" }
    }
    enum Brief: String, CaseIterable, Identifiable {
        case none, soundtrack
        var id: String { rawValue }
        var label: String { self == .none ? "No instructions" : "Soundtrack step" }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var prompt = "80s and 90s Vietnam War movie soundtracks. Songs from movies like Platoon and Full Metal Jacket. For example, Paint It Black or some songs from The Doors or Buffalo Springfield."
    @State private var engine: Engine = RequestParser.cloudEntitled ? .cloud : .onDevice
    @State private var brief: Brief = .none
    @State private var reply = ""
    @State private var meta = ""
    @State private var asking = false
    @State private var copied = false

    var body: some View {
        JCardPage(title: "Ask the AI", doneTitle: "‹ Settings", onDone: { dismiss() }) {
            Text("Sends exactly what you type and shows the reply. Same models the app uses.")
                .font(JC.note).foregroundStyle(JC.secondary).fixedSize(horizontal: false, vertical: true)
            JCSection("Model")
            JCTabs(options: Engine.allCases, selection: $engine, label: \.label)
            JCTabs(options: Brief.allCases, selection: $brief, label: \.label)
            JCSection("Question")
            TextField("Type a request", text: $prompt, axis: .vertical)
                .font(JC.row).foregroundStyle(JC.ink)
                .lineLimit(3...10)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 3).strokeBorder(JC.rule, lineWidth: 1))
            Button { Task { await ask() } } label: {
                Text(asking ? "Asking…" : "Ask").font(JC.value).foregroundStyle(JC.red)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(JC.red, lineWidth: 1.2))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(asking || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .padding(.top, 8)
            if !reply.isEmpty {
                JCSection("Reply")
                Text(meta).font(JC.value).foregroundStyle(JC.secondary)
                Text(reply).font(JC.note).foregroundStyle(JC.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                Button(copied ? "Copied ✓" : "Copy reply") {
                    UIPasteboard.general.string = reply
                    copied = true
                }
                .font(JC.value).foregroundStyle(JC.red).frame(minHeight: 44)
            }
        }
    }

    private func ask() async {
        asking = true
        copied = false
        defer { asking = false }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let instructions = brief == .soundtrack ? NameClarifier.soundtrackInstructions : "You are a helpful music expert."
        let r = await AIAsk.plain(text, instructions: instructions, cloud: engine == .cloud)
        reply = r.text
        meta = "\(r.engine) · \(String(format: "%.1f", r.seconds)) s"
    }
}
