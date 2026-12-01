import SwiftUI

struct TestLabView: View {
    var initialRequest: String = ""
    var runOnOpen = false
    @State private var quickRequest = ""
    @State private var opened = false
    @State private var showLatest = false
    @State private var reviewWhenFinished = false
    @State private var store = TestLabStore()
    @State private var backend: LabBackend = .onDevice
    @State private var engine: DiscoveryEngine = .hybrid
    @State private var catalog = false
    @State private var importText = ""
    @State private var editor: LabCase?
    @State private var job: UUID?
    @State private var queued: [LabCase] = []
    @State private var queuedBackends: [LabBackend] = []
    @State private var queuedEngines: [DiscoveryEngine] = []

    var body: some View {
        List {
            Section("Fast look") {
                NavigationLink("Quick Check: a few requests, results side by side") { QuickCheckView() }
            }
            Section("Test one request") {
                TextField("What should the mixtape contain?", text: $quickRequest, axis: .vertical)
                Text("1. Run a request. 2. Review each step's output. 3. Rate that output directly below it. Checkmarks compare saved expectations; they are not your ratings.").font(.caption)
                Button("Run this request and review each step") {
                    reviewWhenFinished = true
                    start([LabCase(text: quickRequest, expectationsEnabled: false)], engines: [engine])
                }.disabled(quickRequest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || job != nil || store.running)
            }
            Section("Run on this device") {
                Picker("Model", selection: $backend) {
                    ForEach(LabBackend.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Discovery engine", selection: $engine) {
                    ForEach(DiscoveryEngine.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Include catalog searches and playlist results", isOn: $catalog)
                Text("Tests never save or play a playlist. With catalog searches off, only request extraction runs. Rules uses no AI. On-device / cloud extraction can make one AI request; Style search or Hybrid can make one additional AI request when genres or moods are available. Artist matching, catalog search, and ranking use code and Apple Music, not AI. Parsing also applies rule-based cleanup after the model response.")
                    .font(.caption)
                Button("Run all saved tests") { start(store.cases, engines: [engine]) }
                    .disabled(job != nil || store.running)
                if job != nil {
                    Text(store.progress).font(.caption)
                    Button("Cancel", role: .cancel) { reviewWhenFinished = false; job = nil }
                }
            }
            Section("Saved cases · semicolons separate expected names") {
                Button("Add search / expected results") { editor = LabCase(text: "", expectationsEnabled: false) }
                ForEach(store.cases) { test in
                    VStack(alignment: .leading) {
                        Text(test.displayName).font(.headline)
                        if test.name != nil { Text(test.text).font(.caption) }
                        VStack(alignment: .leading, spacing: 8) {
                            Button("Edit") { editor = test }
                            Button("Run") { start([test], engines: [engine]) }.disabled(job != nil || store.running)
                            Button("Compare backends") {
                                start([test], engines: [engine], backends: [.rules, .onDevice] + (RequestParser.cloudEntitled ? [.cloud] : []))
                            }.disabled(job != nil || store.running)
                            Button("Compare engines") { start([test], engines: DiscoveryEngine.allCases) }.disabled(job != nil || store.running || !catalog)
                        }.buttonStyle(.borderless)
                    }
                }.onDelete { indices in store.cases.remove(atOffsets: indices); store.save() }
            }
            Section("Compare scores") {
                Text("Live runs can have different candidates and model responses. Compare the same saved cases; averages are not a controlled benchmark.").font(.caption)
                ForEach(store.leaderboard, id: \.self) { Text($0).font(.caption) }
            }
            Section("Transfer test cases") {
                Button("Copy test library") { UIPasteboard.general.string = store.casesReport }
                TextField("Paste exported test library JSON", text: $importText, axis: .vertical).lineLimit(2...5)
                Button("Import pasted cases") { store.importCases(importText); importText = "" }.disabled(importText.isEmpty || store.running)
            }
            Section("Results") {
                Button("Copy all debug reports") { UIPasteboard.general.string = store.report }
                ShareLink("Share reports", item: store.report)
                Button("Delete saved results", role: .destructive) { store.runs.removeAll(); store.save() }.disabled(job != nil || store.running)
                ForEach($store.runs) { $run in
                    NavigationLink {
                        LabRunView(run: $run, save: store.save, saveCase: store.upsert)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(run.test.text).lineLimit(2)
                            Text("\(run.backend.rawValue) · \(run.engine.rawValue)").font(.caption)
                            Text("\(run.checks.filter(\.passed).count)/\(run.checks.count) checks · \(run.stage)")
                                .font(.caption).foregroundStyle(run.error == nil ? Color.secondary : Color.red)
                        }
                    }
                }
            }
            if let error = store.persistenceError { Section("Storage error") { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle("Test Lab")
        .onAppear {
            guard !opened else { return }
            opened = true
            quickRequest = initialRequest
            if runOnOpen {
                catalog = true
                if !quickRequest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    reviewWhenFinished = true
                    start([LabCase(text: quickRequest, expectationsEnabled: false)], engines: [engine])
                }
            }
        }
        .navigationDestination(isPresented: $showLatest) {
            if !store.runs.isEmpty {
                LabRunView(run: $store.runs[0], save: store.save, saveCase: store.upsert)
            }
        }
        .sheet(item: $editor) { test in LabCaseEditor(test: test) { store.upsert($0) } }
        // Capture the configuration belonging to this task identity. Reading
        // mutable @State here let the initial nil task pick up the new job,
        // start it, then get cancelled when SwiftUI installed that job's task.
        .task(id: job) { [active = job, tests = queued, engines = queuedEngines,
                          backends = queuedBackends, includeCatalog = catalog] in
            guard let active, !Task.isCancelled else { return }
            for selected in backends {
                if Task.isCancelled { break }
                await store.run(tests, backend: selected, engines: engines, catalog: includeCatalog)
            }
            if job == active {
                job = nil
                if reviewWhenFinished && !Task.isCancelled {
                    reviewWhenFinished = false
                    showLatest = true
                }
            }
        }
    }

    private func start(_ cases: [LabCase], engines: [DiscoveryEngine], backends: [LabBackend]? = nil) {
        queued = cases; queuedEngines = engines; queuedBackends = backends ?? [backend]; job = UUID()
    }
}
