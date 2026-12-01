import SwiftUI

struct LabCaseEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var test: LabCase
    var save: (LabCase) -> Void
    var expectationsOnly = false
    @State private var name = ""
    @State private var goals = ""
    @State private var decades = ""
    @State private var count = ""
    @State private var hits = "Not checked"

    var body: some View {
        NavigationStack {
            Form {
                TextField("Short name (optional)", text: $name)
                TextField("Search", text: $test.text, axis: .vertical).disabled(expectationsOnly)
                Toggle("Check expected extraction", isOn: $test.expectationsEnabled)
                Section("Expected values · separate items with semicolons") {
                    TextField("Artist mentions (original spelling)", text: $test.artists)
                    TextField("Genres", text: $test.genres)
                    TextField("Moods / activities", text: $test.moods)
                    TextField("Excluded artists", text: $test.exclusions)
                    Toggle("Similar artists requested", isOn: $test.similar)
                    TextField("Resolved catalog artists (optional)", text: $test.resolvedArtists)
                    TextField("Decades, e.g. 1980; 1990 (optional)", text: $decades)
                    TextField("Requested song count (optional)", text: $count).keyboardType(.numberPad)
                    Picker("Hits requested", selection: $hits) {
                        ForEach(["Not checked", "Yes", "No"], id: \.self) { Text($0) }
                    }
                    if !validNumbers { Text("Use four-digit decades ending in 0, and a song count from 1 to 200.").foregroundStyle(.red) }
                }
                Section("Listening goals · judged by you") {
                    TextField("Expected blend, era exceptions, specific songs, sequencing…", text: $goals, axis: .vertical)
                    Text("These goals are included in the report. Passing extraction checks does not prove the playlist meets them.").font(.caption)
                }
            }
            .navigationTitle("Test case")
            .onAppear {
                name = test.name ?? ""; goals = test.listeningGoals ?? ""
                decades = test.expectedDecades?.map(String.init).joined(separator: "; ") ?? ""
                count = test.expectedCount.map(String.init) ?? ""
                hits = test.expectedHits.map { $0 ? "Yes" : "No" } ?? "Not checked"
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { commit() }
                        .disabled(test.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !validNumbers)
                }
            }
        }
    }

    private var decadeParts: [String] { LabCase.values(decades) }
    private var validNumbers: Bool {
        decadeParts.allSatisfy { value in
            guard let year = Int(value) else { return false }
            return (1900...2090).contains(year) && year % 10 == 0
        } && (count.trimmingCharacters(in: .whitespaces).isEmpty || Int(count).map { (1...200).contains($0) } == true)
    }
    private func commit() {
        test.name = name.isEmpty ? nil : name
        test.listeningGoals = goals.isEmpty ? nil : goals
        test.expectedDecades = decadeParts.isEmpty ? nil : decadeParts.compactMap(Int.init)
        test.expectedCount = Int(count)
        test.expectedHits = hits == "Not checked" ? nil : hits == "Yes"
        save(test); dismiss()
    }
}
