import SwiftUI

struct LabRunView: View {
    @Binding var run: LabRun
    var save: () -> Void
    var saveCase: (LabCase) -> Void
    @State private var editor: LabCase?

    var body: some View {
        List {
            Section("Request you are evaluating") {
                Text(run.test.text).textSelection(.enabled)
                Text("\(run.backend.rawValue) · \(run.engine.rawValue) · \(run.seconds, specifier: "%.1f") seconds").font(.caption)
                Text("Read one step, then rate the result shown in that step. A poor earlier step can explain poor later results; score each on what you see.").font(.caption)
                if let goals = run.test.listeningGoals { Text("Listening goals: \(goals)") }
                if let error = run.error { Text("Stopped at \(run.stage): \(error)").foregroundStyle(.red) }
                if run.extractedRequest == nil {
                    if run.error == "Cancelled" {
                        Text("This test was cancelled before extraction finished. There is no result to rate, and the later steps did not run. Go back to Test Lab and run the request again.")
                    } else if run.error != nil {
                        Text("Extraction did not finish, so there is no result to rate. The error above and the recorded trace below explain where this run stopped.")
                    } else {
                        Text("This older report has no saved extraction snapshot. Rerun it to review each step's output. Its original checks and trace remain available below.")
                    }
                }
                Button("Copy Debug Report") { UIPasteboard.general.string = run.report }
                ShareLink("Share Debug Report", item: run.report)
            }
            Section("AI calls recorded in this run") {
                if run.backend == .rules {
                    Text("None. This run used rules, not a generative model.")
                } else {
                    Text("Model backend: \(run.backend.rawValue)")
                    Text(run.trace.contains { $0.hasPrefix("Raw extraction:") || $0.hasPrefix("[INFO] AI RESPONSE") }
                         ? "Extraction: one AI response recorded. The exact instructions and answer are in step 1."
                         : "Extraction: no successful AI response recorded. Check step 1 and the error above.")
                    if run.trace.contains(where: { $0.hasPrefix("Style output:") }) {
                        Text("Style planning: one additional AI response recorded. Instructions and answer are in step 3.")
                    } else if run.trace.contains(where: { $0.hasPrefix("Style instructions:") }) {
                        Text("Style planning: a prompt was prepared, but no successful response was recorded. See step 3 and the run error.")
                    } else {
                        Text("Style planning: no AI call recorded. This step is skipped in artist-neighbor mode, extraction-only tests, or when no style evidence is available.")
                    }
                }
                Text("Artist lookup, catalog retrieval and playlist ranking do not call AI.").font(.caption)
            }
            Section("1 · Understand your request") {
                Text(run.backend == .rules
                     ? "No AI. The rules parser extracted the fields below."
                     : "AI is asked to extract artist mentions, genres, moods and constraints. Code then cleans up the response using the original request. Rate the final extracted fields below; the raw AI answer is in the disclosure.").font(.caption)
                if let request = run.extractedRequest {
                    values("Artist mentions", request.seedArtists)
                    values("Genres", request.genres)
                    values("Moods / activities", request.moods)
                    values("Excluded artists", request.excludedArtists)
                    values("Decades", request.decades.map(String.init))
                    Text("Similar artists: \(request.includeSimilar ? "Yes" : "No") · Hits: \(request.wantsHits ? "Yes" : "No")")
                    Text("Song count: \(request.songCount == 0 ? "Not specified (default used)" : String(request.songCount))")
                    Text("Destination: \(request.destination.isEmpty ? "Not specified" : request.destination)")
                    Text("Title: \(request.title)")
                    rating("Did we understand your request correctly?", selection: optionalRating($run.extractionRating))
                } else { Text("No output captured. There is nothing to rate for this step.").foregroundStyle(.secondary) }
                callDetails("Extraction: AI instructions, input and raw answer", prefixes: ["[DEBUG] AI REQUEST", "[INFO] AI RESPONSE", "[ERROR] AI FAILED", "Parser instructions:", "Raw extraction:", "Sanitized extraction:", "On-device model unavailable:", "Cloud model unavailable:", "On-device parse failed:", "Cloud parse failed:"])
                checks(run.checks.filter { !["Resolved artists", "Artist cap", "Unique track IDs", "Requested count"].contains($0.field) })
                Button("Correct the expected extraction values") { editor = run.test }
                Text("A checkmark means actual and expected values match after normalization. An X means they differ—not necessarily that the app is wrong. If the expectation is wrong, correct it here. If the output is wrong, give this step a poor rating and describe the correction in your notes.").font(.caption)
            }
            Section("2 · Match artists and collect style evidence") {
                Text("No AI call. Apple Music artist search plus name-matching code resolves identities. Genres come from catalog metadata and your explicit genres; moods come from your request. These are not AI-inferred descriptions.").font(.caption)
                if let names = run.resolvedArtistNames {
                    values("Matched catalog artists", names)
                    values("Genre evidence", run.catalogGenres ?? [])
                    if let request = run.extractedRequest { values("Your explicit moods", request.moods) }
                    rating("Are these the right artist identities?", selection: optionalRating($run.resolutionRating))
                    rating("Does this genre / mood evidence fit the request?", selection: $run.inferenceRating)
                    checks(run.checks.filter { $0.field == "Resolved artists" })
                    Button("Correct expected catalog artist names") { editor = run.test }
                    callDetails("See each artist search and match", prefixes: ["Artist query:", "Resolved ", "Corrected ", "Unresolved", "Artist evidence", "Catalog search failed"])
                } else { skipped("Artist resolution") }
            }
            Section("3 · Construct and send search queries") {
                if let queries = run.styleQueries {
                    Text(run.backend == .rules
                         ? "No AI. Code chose up to four genre/mood terms."
                         : "If evidence was available, a separate AI request turned the shown genres and moods into up to four search phrases. Code rejected invalid phrases. This step does not ask AI to select songs.").font(.caption)
                    values("Validated style queries", queries)
                    callDetails("Style planning: AI instructions, input and raw answer", prefixes: ["[DEBUG] AI REQUEST → ", "[INFO] AI RESPONSE ← ", "Style instructions:", "Style output:", "Validated style queries:"])
                } else {
                    Text(run.engine == .neighbors ? "Artist-neighbor mode does not call the style-planning AI." : "No style-planning output captured.").font(.caption)
                }
                let searches = run.trace.filter { $0.hasPrefix("Playlist query:") || $0.hasPrefix("Artist query:") }
                if !searches.isEmpty {
                    ForEach(Array(searches.enumerated()), id: \.offset) { index, query in
                        Text("Search \(index + 1): \(query)").font(.callout).textSelection(.enabled)
                    }
                    rating("Do these actual searches express what you wanted?", selection: $run.queryRating)
                } else { Text("No recorded catalog searches to rate.").foregroundStyle(.secondary) }
            }
            Section("4 · Retrieve candidate songs") {
                Text("No AI call. These are the songs retrieved from Apple Music before taste scoring and final selection. Judge relevance, not ordering or artist balance yet.").font(.caption)
                if let candidates = run.retrievedCandidates {
                    Text("\(candidates.count) retrieved candidates")
                    DisclosureGroup("Inspect all candidate songs before rating") {
                        ForEach(candidates) { track in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(track.artist) — \(track.title)")
                                Text("Found via: \(track.source)").font(.caption)
                                Text(track.reasons.joined(separator: "; ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    rating("How relevant is this candidate pool?", selection: $run.candidateRating)
                } else { skipped("Candidate retrieval") }
            }
            Section("5 · Select and order the draft playlist") {
                Text("No AI call. Ranking code applies taste signals, duplicate checks, artist limits and ordering. Rate the exact ordered list below. This test does not save or play it; this rating is based on the list, not a listening test.").font(.caption)
                if run.stage == "Complete (draft only)" || !run.tracks.isEmpty {
                    Text("\(run.tracks.count) / \(run.requestedCount) songs · most by one artist: \(run.maximumArtistCount)")
                    ForEach($run.tracks) { $track in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\((run.tracks.firstIndex { $0.id == track.id } ?? 0) + 1). \(track.artist) — \(track.title)")
                            DisclosureGroup("Why this song?") {
                                Text("\(track.source) · score \(track.score, specifier: "%.2f")")
                                Text(track.reasons.joined(separator: "; "))
                            }.font(.caption)
                            Picker("Fit of this song", selection: $track.rating) {
                                ForEach(["Unrated", "Good", "Meh", "Poor fit", "Wrong artist"], id: \.self) { Text($0) }
                            }
                        }
                    }
                    Picker("Quality of this exact playlist", selection: $run.playlistRating) {
                        ForEach(["Unrated", "Great", "Good", "Meh", "Bad"], id: \.self) { Text($0) }
                    }
                    checks(run.checks.filter { ["Artist cap", "Unique track IDs", "Requested count"].contains($0.field) })
                    Text("These final checks test code rules. They are not buttons and cannot be changed into a pass manually.").font(.caption)
                } else { skipped("Final selection") }
            }
            Section("Corrections and notes") {
                TextField("Name the step and what should have happened…", text: $run.notes, axis: .vertical)
                Text("Ratings and notes save automatically and are included in Copy Debug Report. Editing expectations updates this run's comparisons and the saved test case, but does not change the model's recorded output or make another AI call.").font(.caption)
            }
            Section("Full original trace") {
                DisclosureGroup("All prompts, responses and diagnostic messages") {
                    ForEach(Array(run.trace.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle("Review each step")
        .task(id: run.feedbackKey) {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            save()
        }
        .onDisappear { save() }
        .sheet(item: $editor) { test in
            LabCaseEditor(test: test, save: correctExpectations, expectationsOnly: true)
        }
    }

    private func optionalRating(_ value: Binding<String?>) -> Binding<String> {
        Binding { value.wrappedValue ?? "Unrated" } set: { value.wrappedValue = $0 }
    }
    private func rating(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            ForEach(["Unrated", "Good", "Okay", "Poor"], id: \.self) { Text($0) }
        }
    }
    private func values(_ title: String, _ values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.bold())
            Text(values.isEmpty ? "None" : values.joined(separator: "; ")).textSelection(.enabled)
        }
    }
    private func skipped(_ step: String) -> some View {
        Text(run.catalogRequested == false ? "Not run: catalog searches were off. Nothing to rate." : "\(step) did not finish, or this older run did not save its output. Nothing to rate.")
            .foregroundStyle(.secondary)
    }
    private func checks(_ items: [LabCheck]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, check in
            VStack(alignment: .leading, spacing: 4) {
                Label("\(check.field): \(check.passed ? "matches expected" : "differs from expected")", systemImage: check.passed ? "checkmark.circle" : "xmark.circle")
                Text("Expected: \(check.expected.isEmpty ? "None" : check.expected.joined(separator: "; "))")
                Text("Actual: \(check.actual.isEmpty ? "None" : check.actual.joined(separator: "; "))")
            }.font(.caption)
        }
    }
    private func callDetails(_ title: String, prefixes: [String]) -> some View {
        DisclosureGroup(title) {
            let lines = run.trace.filter { line in prefixes.contains { line.hasPrefix($0) } }
            if lines.isEmpty {
                Text("No call details recorded. Rules mode makes no AI calls; an unavailable model or missing evidence can skip a call.")
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption.monospaced()).textSelection(.enabled)
            }
        }
    }
    private func correctExpectations(_ test: LabCase) {
        run.applyExpectations(test)
        saveCase(test)
        save()
    }
}
