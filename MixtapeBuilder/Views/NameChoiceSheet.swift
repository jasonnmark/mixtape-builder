import SwiftUI

/// Asks which artist or song was meant when a name is uncertain.
struct NameChoiceSheet: View {
    @State var prepared: PreparedMix
    var done: (PreparedMix) -> Void
    @Environment(\.dismiss) private var dismiss
    /// Name id → chosen choice id, or "skip".
    @State private var selection: [String: String] = [:]
    private static let skip = "skip"

    private var open: [ResolvedName] { prepared.names.filter(\.needsChoice) }

    var body: some View {
        NavigationStack {
            List {
                ForEach(open) { name in
                    Section {
                        ForEach(name.choices) { choice in
                            row(name, id: choice.id, icon: choice.kind == .artist ? "person.fill" : "music.note",
                                title: choice.title, subtitle: choice.subtitle)
                        }
                        row(name, id: Self.skip, icon: "xmark", title: "None of these", subtitle: "Leave it out")
                    } header: {
                        Text("Which “\(name.heard)” did you mean?")
                    }
                }
            }
            .navigationTitle("Quick question")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Build Mixtape") { finish() }.bold() }
            }
        }
        .onAppear {
            // Best match is preselected, so one tap continues.
            for name in open where selection[name.id] == nil { selection[name.id] = name.choices.first?.id ?? Self.skip }
        }
    }

    private func row(_ name: ResolvedName, id: String, icon: String, title: String, subtitle: String) -> some View {
        Button { selection[name.id] = id } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 24).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selection[name.id] == id { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func finish() {
        for i in prepared.names.indices where prepared.names[i].needsChoice {
            let chosen = selection[prepared.names[i].id]
            if let pick = prepared.names[i].choices.first(where: { $0.id == chosen }) { prepared.names[i].pick = pick }
            else { prepared.names[i].skipped = true }
        }
        done(prepared)
    }
}
