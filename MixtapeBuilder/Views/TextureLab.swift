import SwiftUI
import UIKit

// MARK: - Chrome
//
// Developer tool. Its furniture is deliberately plain system colours: the only
// skinned thing on screen should be the surface under inspection, otherwise the
// chrome competes with the very thing you are trying to judge.

private struct LabCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private func labHeading(_ text: String) -> some View {
    Text(text)
        .font(.footnote.weight(.semibold))
        .textCase(.uppercase)
        .foregroundStyle(.secondary)
}

/// The swatch itself: the only place metal is allowed.
private struct LabSwatch<Content: View>: View {
    let aspect: CGFloat
    var maxWidth: CGFloat = .infinity
    @ViewBuilder var content: Content
    var body: some View {
        content
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxWidth: maxWidth)
    }
}

// MARK: - Catalogue
//
// One entry per SurfaceSpec.presets. The name is the key into
// SurfaceTuning.shared.specs / .notes, so it must stay stable.

struct LabSurface: Identifiable, Sendable {
    let name: String
    let base: SurfaceSpec
    /// Baked PNG counterpart in Skins.xcassets/deck, when there is one.
    let baked: SkinPart?
    /// Roughly the size this surface is drawn at in the real deck.
    let size: CGSize

    var id: String { name }
    var aspect: CGFloat { size.width / max(size.height, 1) }

    /// Names and baked counterparts, positionally matched to SurfaceSpec.presets.
    private static let meta: [(String, SkinPart?, CGSize)] = [
        ("Light metal", .faceplate,  CGSize(width: 320, height: 96)),
        ("Dark metal",  .grilleDark, CGSize(width: 320, height: 80)),
        ("Key",         .keyBlank,   CGSize(width: 148, height: 56)),
        ("Red key",     .keyRecord,  CGSize(width: 148, height: 56)),
        ("Plate",       .labelPlate, CGSize(width: 280, height: 68)),
        ("Screen",      .display,    CGSize(width: 300, height: 78))
    ]

    static let all: [LabSurface] = SurfaceSpec.presets.enumerated().map { i, spec in
        let m = i < meta.count ? meta[i] : ("\(spec.kind.title) \(i)", nil, CGSize(width: 280, height: 80))
        return LabSurface(name: m.0, base: spec, baked: m.1, size: m.2)
    }
}

// MARK: - Emboss store
//
// SurfaceTuning only carries SurfaceSpec + notes, so the lab keeps its own
// per-surface EmbossSpec here. Same discipline: memory on drag, disk on commit.

@MainActor
final class LabEmbossStore: ObservableObject {
    static let shared = LabEmbossStore()
    private let key = "textureLab.emboss.v1"

    @Published var specs: [String: EmbossSpec] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: EmbossSpec].self, from: data) {
            specs = decoded
        }
    }

    func spec(_ name: String) -> EmbossSpec { specs[name] ?? .paintedCut }

    func save() {
        guard let data = try? JSONEncoder().encode(specs) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    func reset() {
        specs = [:]
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - List

/// Every procedural surface, at size, with its tuned state.
struct TextureLab: View {
    @StateObject private var tuning = SurfaceTuning.shared
    @StateObject private var emboss = LabEmbossStore.shared
    @State private var confirmResetAll = false
    @State private var copied = false
    @State private var shareText: LabText?

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(LabSurface.all) { surface in
                    NavigationLink { TextureLabDetail(surface: surface) } label: { row(surface) }
                        .buttonStyle(.plain)
                }
                exportBlock
            }
            .padding(16)
        }
        .background(Color(.systemBackground))
        .navigationTitle("Texture Lab")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
        .sheet(item: $shareText) { LabShareSheet(text: $0.value) }
        .confirmationDialog("Reset every tuned surface and every note?",
                            isPresented: $confirmResetAll, titleVisibility: .visible) {
            Button("Reset everything", role: .destructive) {
                tuning.reset()
                emboss.reset()
            }
            Button("Keep it", role: .cancel) {}
        }
    }

    /// Tuned means "differs from what ships", spec or lettering.
    private func isTuned(_ name: String) -> Bool {
        tuning.specs[name] != nil || emboss.specs[name] != nil
    }

    private func row(_ surface: LabSurface) -> some View {
        let spec = tuning.spec(surface.name, default: surface.base)
        return LabCard {
            HStack(alignment: .firstTextBaseline) {
                Text(surface.name).font(.headline).foregroundStyle(.primary)
                Spacer()
                if isTuned(surface.name) {
                    Text("TUNED").font(.caption2.weight(.bold)).foregroundStyle(.orange)
                }
                if !(tuning.notes[surface.name] ?? "").isEmpty {
                    Image(systemName: "text.bubble.fill").font(.caption2).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            LabSwatch(aspect: surface.aspect, maxWidth: surface.size.width) {
                ProceduralSurface(spec)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(spec.kind.rawValue) · \(Int(surface.size.width))×\(Int(surface.size.height))pt")
                .font(.caption2.monospaced()).foregroundStyle(.secondary)
        }
    }

    private var exportBlock: some View {
        LabCard {
            labHeading("Hand it back")
            Text("Copies every tuned spec as pasteable Swift plus every note.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button(copied ? "Copied" : "Copy report") {
                    UIPasteboard.general.string = labReport()
                    copied = true
                }
                .buttonStyle(.borderedProminent)
                Button("Share") { shareText = LabText(value: labReport()) }
                    .buttonStyle(.bordered)
                Spacer()
                Button("Reset all", role: .destructive) { confirmResetAll = true }
                    .buttonStyle(.bordered).tint(.red)
            }
            .font(.callout)
            Text("\(tunedCount) tuned · \(noteCount) note\(noteCount == 1 ? "" : "s")")
                .font(.caption2.monospaced()).foregroundStyle(.secondary)
        }
    }

    private var tunedCount: Int { LabSurface.all.filter { isTuned($0.name) }.count }
    private var noteCount: Int { tuning.notes.filter { !$0.value.isEmpty }.count }
}

// MARK: - Detail

/// One surface: pinned preview on top, every control scrolling beneath.
struct TextureLabDetail: View {
    let surface: LabSurface

    @StateObject private var tuning = SurfaceTuning.shared
    @StateObject private var embossStore = LabEmbossStore.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var spec: SurfaceSpec = .lightMetal
    @State private var emboss: EmbossSpec = .paintedCut
    @State private var note: String = ""
    @State private var held = false
    @State private var loaded = false
    @State private var confirmReset = false

    var body: some View {
        VStack(spacing: 0) {
            pinnedPreview
            ScrollView {
                VStack(spacing: 12) {
                    LabCard { surfaceControls }
                    LabCard { letteringBlock }
                    LabCard { embossControls }
                    if surface.baked != nil { LabCard { bakedBlock } }
                    LabCard { noteBlock }
                    LabCard { resetBlock }
                }
                .padding(16)
            }
        }
        .background(Color(.systemBackground))
        .navigationTitle(surface.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onDisappear(perform: commit)
        .onChange(of: scenePhase) { _, phase in if phase != .active { commit() } }
        .confirmationDialog("Reset \(surface.name) to its shipped defaults? The note is kept.",
                            isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset this surface", role: .destructive) { resetThis() }
            Button("Keep it", role: .cancel) {}
        }
    }

    // MARK: Pinned preview

    private var pinnedPreview: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                tile("REST", spec: resting)
                tile("PRESSED", spec: pressedSpec)
            }
            VStack(spacing: 4) {
                LabSwatch(aspect: surface.aspect) {
                    ProceduralSurface(held ? pressedSpec : resting)
                }
                .frame(maxHeight: 110)
                Text(held ? "HELD — LET GO TO COMPARE" : "PRESS AND HOLD ME")
                    .font(.caption2.monospaced())
                    .foregroundStyle(held ? .orange : .secondary)
            }
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: .infinity, maximumDistance: .infinity,
                                pressing: { held = $0 }, perform: {})
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .bottom) { Divider() }
    }

    private func tile(_ label: String, spec s: SurfaceSpec) -> some View {
        VStack(spacing: 4) {
            LabSwatch(aspect: surface.aspect) { ProceduralSurface(s) }
            Text(label).font(.caption2.monospaced()).foregroundStyle(.secondary)
        }
    }

    private var resting: SurfaceSpec { var s = spec; s.pressed = false; return s }
    private var pressedSpec: SurfaceSpec { var s = spec; s.pressed = true; return s }

    // MARK: Surface controls

    private var surfaceControls: some View {
        Group {
            labHeading("Surface")
            ColorPicker(selection: tintBinding, supportsOpacity: true) {
                HStack {
                    Text("Tint").font(.callout)
                    Spacer()
                    Text(rgbaText(spec.tint)).font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
            }
            slider("roughness", $spec.roughness, 0...1, 2)
            slider("grain", $spec.grain, 1...80, 0)
            slider("anisotropy", $spec.anisotropy, 0...40, 0)
            slider("scratches", $spec.scratches, 0...1, 2)
            slider("dirt", $spec.dirt, 0...1, 2)
            slider("bevel", $spec.bevel, 0...20, 1)
            slider("corner", $spec.corner, 0...30, 1)
            slider("lightAngle", $spec.lightAngle, 0...360, 0)
            slider("gloss", $spec.gloss, 0...40, 1)
            Picker("Kind", selection: $spec.kind) {
                ForEach(SurfaceSpec.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .onChange(of: spec.kind) { _, _ in push(); commit() }
        }
    }

    // MARK: Lettering

    private var letteringBlock: some View {
        Group {
            labHeading("Lettering on this surface")
            ZStack {
                ProceduralSurface(resting)
                EmbossedText("STOP / EJECT", font: .system(size: 20, weight: .semibold), tracking: 3, spec: emboss)
            }
            .frame(height: 56)
            ZStack {
                ProceduralSurface(resting)
                HStack(spacing: 10) {
                    ForEach(DeckSymbol.allCases, id: \.self) { sym in
                        EmbossedSymbol(sym, spec: emboss).frame(width: 24, height: 24)
                    }
                }
            }
            .frame(height: 52)
            Text(DeckSymbol.allCases.map(\.rawValue).joined(separator: " · "))
                .font(.caption2.monospaced()).foregroundStyle(.secondary)
        }
    }

    private var embossControls: some View {
        Group {
            labHeading("Emboss")
            Toggle("Engraved (off = raised)", isOn: $emboss.engraved)
                .font(.callout)
                .onChange(of: emboss.engraved) { _, _ in pushEmboss(); commit() }
            slider("depth", $emboss.depth, 0...4, 2, emboss: true)
            slider("radius", $emboss.radius, 0...6, 2, emboss: true)
            slider("wear", $emboss.wear, 0...1, 2, emboss: true)
            slider("lightAngle", $emboss.lightAngle, 0...360, 0, emboss: true)
            HStack {
                if emboss.paint == nil {
                    Text("Paint: clear (bare metal)").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Add paint") { emboss.paint = .paint; pushEmboss(); commit() }
                        .buttonStyle(.bordered)
                } else {
                    ColorPicker(selection: paintBinding, supportsOpacity: true) {
                        Text("Paint").font(.callout)
                    }
                    Button("Clear") { emboss.paint = nil; pushEmboss(); commit() }
                        .buttonStyle(.bordered)
                }
            }
            .font(.callout)
        }
    }

    // MARK: Baked comparison

    @ViewBuilder private var bakedBlock: some View {
        labHeading("Procedural vs baked art")
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 4) {
                LabSwatch(aspect: surface.aspect) { ProceduralSurface(resting) }
                Text("PROCEDURAL").font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            VStack(spacing: 4) {
                if let part = surface.baked {
                    // Same box as the procedural side, or the comparison is unfair.
                    LabSwatch(aspect: surface.aspect) { SkinImage(part: part, skin: .deck) }
                    Text("deck/\(part.rawValue)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Note

    private var noteBlock: some View {
        Group {
            labHeading("Notes on \(surface.name)")
            TextField("What is wrong with it?", text: $note, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...8)
                .font(.callout)
                .onChange(of: note) { _, _ in pushNote() }
            HStack {
                Button("Save note") { commit() }.buttonStyle(.bordered)
                Text("Saved on leaving too.").font(.caption2).foregroundStyle(.secondary)
            }
            .font(.callout)
        }
    }

    private var resetBlock: some View {
        HStack {
            Button("Reset this surface", role: .destructive) { confirmReset = true }
                .buttonStyle(.bordered).tint(.red)
            Spacer()
            Button("Copy this spec") {
                UIPasteboard.general.string = singleSurfaceLiteral(surface.name, spec,
                                                                   embossStore.specs[surface.name])
            }
            .buttonStyle(.bordered)
        }
        .font(.callout)
    }

    // MARK: Controls plumbing

    /// Numeric value always visible; drag stays in memory, lift writes to disk.
    private func slider(_ label: String, _ value: Binding<Double>,
                        _ range: ClosedRange<Double>, _ decimals: Int,
                        emboss isEmboss: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label).font(.caption.monospaced()).foregroundStyle(.primary)
                Spacer()
                Text(String(format: "%.\(decimals)f", value.wrappedValue))
                    .font(.caption.monospaced().weight(.bold)).foregroundStyle(.primary)
            }
            Slider(value: value, in: range) { editing in
                if isEmboss { pushEmboss() } else { push() }
                if !editing { commit() }
            }
            .accessibilityLabel(label)
        }
    }

    private var tintBinding: Binding<Color> {
        Binding(get: { spec.tint.color },
                set: { spec.tint = labRGBA($0); push() })
    }

    private var paintBinding: Binding<Color> {
        Binding(get: { (emboss.paint ?? .paint).color },
                set: { emboss.paint = labRGBA($0); pushEmboss() })
    }

    // MARK: Load / persist

    private func load() {
        guard !loaded else { return }
        loaded = true
        spec = tuning.spec(surface.name, default: surface.base)
        emboss = embossStore.spec(surface.name)
        note = tuning.notes[surface.name] ?? ""
    }

    // Memory only — a drag must never touch disk. Storing only what differs
    // from the shipped default keeps "TUNED" honest and stops a commit on the
    // way out from resurrecting a surface that was just reset.
    private func push() {
        if spec == surface.base { tuning.specs.removeValue(forKey: surface.name) }
        else { tuning.specs[surface.name] = spec }
    }

    private func pushEmboss() {
        if emboss == .paintedCut { embossStore.specs.removeValue(forKey: surface.name) }
        else { embossStore.specs[surface.name] = emboss }
    }

    private func pushNote() {
        if note.isEmpty { tuning.notes.removeValue(forKey: surface.name) }
        else { tuning.notes[surface.name] = note }
    }

    private func commit() {
        guard loaded else { return }
        push()
        pushEmboss()
        pushNote()
        tuning.save()
        embossStore.save()
    }

    /// Specs go back to shipped defaults. The note is feedback, so it stays.
    private func resetThis() {
        spec = surface.base
        emboss = .paintedCut
        tuning.specs.removeValue(forKey: surface.name)
        embossStore.specs.removeValue(forKey: surface.name)
        tuning.save()
        embossStore.save()
    }
}

// MARK: - Share sheet

private struct LabText: Identifiable {
    let value: String
    var id: String { value }
}

private struct LabShareSheet: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Report
//
// Emitted inside extensions so the whole thing compiles when pasted, rather
// than being bare `static let`s at file scope.

@MainActor func labReport() -> String {
    let tuning = SurfaceTuning.shared
    let embossStore = LabEmbossStore.shared
    var out = ["// Texture Lab report — \(Date().formatted(date: .abbreviated, time: .shortened))", ""]

    let tuned = LabSurface.all.filter { tuning.specs[$0.name] != nil || embossStore.specs[$0.name] != nil }

    if tuned.isEmpty {
        out.append("// (nothing tuned — every surface is still at its shipped default)")
    } else {
        let specs = tuned.compactMap { s in tuning.specs[s.name].map { indented(specLiteral(s.name, $0)) } }
        if !specs.isEmpty {
            out.append("extension SurfaceSpec {")
            out.append(specs.joined(separator: "\n\n"))
            out.append("}")
            out.append("")
        }
        let embosses = tuned.compactMap { s in embossStore.specs[s.name].map { indented(embossLiteral(s.name, $0)) } }
        if !embosses.isEmpty {
            out.append("extension EmbossSpec {")
            out.append(embosses.joined(separator: "\n\n"))
            out.append("}")
            out.append("")
        }
    }

    out.append("// MARK: Notes")
    let notes = LabSurface.all.compactMap { s -> String? in
        let n = tuning.notes[s.name] ?? ""
        return n.isEmpty ? nil : "// \(s.name): \(n.replacingOccurrences(of: "\n", with: "\n//   "))"
    }
    out.append(contentsOf: notes.isEmpty ? ["// (no notes)"] : notes)
    return out.joined(separator: "\n")
}

/// One surface on its own, still pasteable.
func singleSurfaceLiteral(_ name: String, _ spec: SurfaceSpec, _ emboss: EmbossSpec?) -> String {
    var out = ["extension SurfaceSpec {", indented(specLiteral(name, spec)), "}"]
    if let emboss {
        out.append("")
        out.append(contentsOf: ["extension EmbossSpec {", indented(embossLiteral(name, emboss)), "}"])
    }
    return out.joined(separator: "\n")
}

private func indented(_ s: String) -> String {
    s.split(separator: "\n", omittingEmptySubsequences: false).map { "    " + $0 }.joined(separator: "\n")
}

private func identifier(_ name: String) -> String {
    let parts = name.split(separator: " ")
    guard let first = parts.first else { return "surface" }
    return ([first.lowercased()] + parts.dropFirst().map(\.capitalized)).joined()
}

private func rgbaLiteral(_ c: RGBA) -> String {
    String(format: "RGBA(r: %.3f, g: %.3f, b: %.3f, a: %.3f)", c.r, c.g, c.b, c.a)
}

func rgbaText(_ c: RGBA) -> String {
    String(format: "%.2f %.2f %.2f / %.2f", c.r, c.g, c.b, c.a)
}

func specLiteral(_ name: String, _ s: SurfaceSpec) -> String {
    String(format: """
    static let %@ = SurfaceSpec(
        kind: .%@, tint: %@,
        roughness: %.3f, grain: %.1f, anisotropy: %.1f, scratches: %.3f, dirt: %.3f,
        bevel: %.1f, corner: %.1f, lightAngle: %.1f, gloss: %.1f)
    """, identifier(name), s.kind.rawValue, rgbaLiteral(s.tint),
         s.roughness, s.grain, s.anisotropy, s.scratches, s.dirt,
         s.bevel, s.corner, s.lightAngle, s.gloss)
}

func embossLiteral(_ name: String, _ e: EmbossSpec) -> String {
    String(format: """
    static let %@ = EmbossSpec(
        engraved: %@, depth: %.2f, radius: %.2f, paint: %@, wear: %.2f, lightAngle: %.1f)
    """, identifier(name), e.engraved ? "true" : "false", e.depth, e.radius,
         e.paint.map(rgbaLiteral) ?? "nil", e.wear, e.lightAngle)
}

/// Kept as a function, not an extension on RGBA, so it cannot collide with
/// whatever the renderer files add.
func labRGBA(_ color: Color) -> RGBA {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
    return RGBA(r: Double(min(max(r, 0), 1)), g: Double(min(max(g, 0), 1)),
                b: Double(min(max(b, 0), 1)), a: Double(min(max(a, 0), 1)))
}
