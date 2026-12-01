import SwiftUI
import UIKit
import CoreImage

/// The Deck skin's main screen: a dark chassis, a metal faceplate,
/// and real keys. Presentation only — every action is passed in.
struct DeckScreen: View {
    var running: Bool
    var history: [MixRecord]
    var missingIDs: Set<UUID>
    var busyRecord: UUID?
    var expanded: Set<UUID>
    @Environment(\.dynamicTypeSize) private var typeSize

    var onTalk: () -> Void
    var onSettings: () -> Void
    var onTest: () -> Void
    var onPlay: (MixRecord) -> Void
    var onRecreate: (MixRecord) -> Void
    var onToggle: (MixRecord) -> Void
    var onRemove: (MixRecord) -> Void
    var songDetail: (MixRecord) -> AnyView

    /// Short screens (SE, mini, folded) get a slimmer header so the list has room.
    @State private var compact = false
    private static let compactBelow: CGFloat = 760

    /// Swipe and multi-select state for the mixtape list.
    @State private var openRow: UUID?
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var pendingDelete: MixRecord?
    @State private var confirmBulk = false

    private var selectedRecords: [MixRecord] { history.filter { selected.contains($0.id) } }

    var body: some View {
        GeometryReader { g in
            let fit = Self.fit(g.size)
            Group {
                if fit.wide { wideLayout } else { tallLayout }
            }
            .frame(width: g.size.width / fit.scale, height: g.size.height / fit.scale)
            .scaleEffect(fit.scale)
            .frame(width: g.size.width, height: g.size.height)
            .onAppear { compact = fit.compact }
            .onChange(of: fit) { _, f in compact = f.compact }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .scrollDismissesKeyboard(.interactively)
        // Any tap anywhere closes an open swiped row.
        .simultaneousGesture(TapGesture().onEnded {
            if openRow != nil { withAnimation(.snappy) { openRow = nil } }
        })
        .deckPrompt(isPresented: Binding(get: { pendingDelete != nil },
                                         set: { if !$0 { pendingDelete = nil } }),
                    title: pendingDelete.map { "Remove “\($0.playlistName)” from Mixtape?" } ?? "",
                    message: "The playlist stays in Apple Music.",
                    buttons: [
                        PromptButton(title: "Remove", role: .destructive) { [pendingDelete] in
                            openRow = nil
                            if let r = pendingDelete { onRemove(r) }
                        },
                        PromptButton(title: "Cancel", role: .cancel)
                    ])
        .deckPrompt(isPresented: $confirmBulk, title: bulkTitle,
                    message: "The playlists stay in Apple Music.",
                    buttons: [
                        PromptButton(title: "Remove", role: .destructive) {
                            let doomed = selectedRecords
                            endSelecting()
                            for r in doomed { onRemove(r) }
                        },
                        PromptButton(title: "Cancel", role: .cancel)
                    ])
    }

    private var bulkTitle: String {
        let n = selectedRecords.count
        return "Remove \(n) \(n == 1 ? "mixtape" : "mixtapes") from Mixtape?"
    }

    private func askDelete(_ r: MixRecord) { pendingDelete = r }

    private func startSelecting(_ r: MixRecord) {
        withAnimation(.snappy) {
            openRow = nil
            selecting = true
            selected = [r.id]
        }
    }

    private func endSelecting() {
        withAnimation(.snappy) {
            selecting = false
            selected = []
        }
    }

    private func toggleSelected(_ r: MixRecord) {
        if selected.contains(r.id) { selected.remove(r.id) } else { selected.insert(r.id) }
    }

    /// Phone: header and faceplate stay put; only the tape list scrolls.
    private var tallLayout: some View {
        VStack(spacing: 3) {
            headerPanel
            newMixtapeKey
            tapesSection
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    /// Wide windows (Mac, iPad, unfolded): controls left, tapes right.
    private var wideLayout: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 3) {
                headerPanel
                newMixtapeKey
                DeckSpeakerPanel()
                    .frame(maxHeight: .infinity)
            }
            .frame(width: Self.wideColumn)
            tapesSection
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    struct Fit: Equatable { var wide: Bool; var scale: CGFloat; var compact: Bool }

    /// Points the deck is drawn at before scaling up to fill a big window.
    static let tallDesign = CGSize(width: 402, height: 874)
    static let wideDesign = CGSize(width: 840, height: 600)
    static let wideColumn: CGFloat = 400

    /// Phones draw 1:1; bigger windows scale the whole deck up to fill.
    static func fit(_ size: CGSize) -> Fit {
        guard size.width > 0, size.height > 0 else { return Fit(wide: false, scale: 1, compact: false) }
        let wide = size.width >= 700 && size.width > size.height * 1.05
        let design = wide ? wideDesign : tallDesign
        let scale = max(1, min(size.width / design.width, size.height / design.height))
        let height = size.height / scale
        return Fit(wide: wide, scale: scale, compact: wide ? height < 420 : height < compactBelow)
    }

    static let labelMaterials = ["Warm ivory", "Old manila", "Cream linen", "Archival buff", "Original cream"]
    static let controlMaterials = ["Warm zinc", "Worn nickel", "Aged champagne", "Dark pewter", "Satin cast metal"]
    static let tapeMaterials = ["Black enamel", "Worn black lacquer", "Black painted steel", "Charcoal enamel", "Aged black chassis"]

    // MARK: Header

    private var headerPanel: some View {
        HStack(alignment: .center, spacing: 5) {
            Image(decorative: DeckReferenceArt.wordmark, scale: 3).resizable().scaledToFit()
                .frame(height: compact ? 56 : 82)
                .layoutPriority(1)
            Spacer(minLength: 0)
            Button(action: onTest) { cassetteWindow }
                .buttonStyle(.plain)
                .accessibilityLabel("Test this mixtape request")
                .accessibilityHint("Opens Test Lab and tests the current request without saving or playing music")
            settingsKnob
        }
        .padding(.horizontal, 8)
        .padding(.vertical, compact ? 2 : 5)
        .background { DeckHardwareFrame() }
        .overlay(alignment: .topLeading) {
            Image(decorative: DeckReferenceArt.screw, scale: 3).resizable().scaledToFit().clipShape(Circle()).frame(width: 12, height: 12)
                .padding(5).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var cassetteWindow: some View {
        Image(decorative: DeckReferenceArt.cassette, scale: 3)
            .resizable().scaledToFit()
            .frame(width: compact ? 82 : 115, height: compact ? 57 : 80)
    }

    private var settingsKnob: some View {
        Button(action: onSettings) {
            VStack(spacing: 2) {
                ComposeArt.Picture("settings_label").frame(width: 55, height: 12)
                ComposeArt.Picture("settings_tarnished")
                    .frame(width: compact ? 36 : 43, height: compact ? 36 : 43)
            }
            .frame(width: 56, height: compact ? 56 : 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
    }

    // MARK: New Mixtape

    /// layout.json: 350 × 52 at (20, 123) on the chassis, list from y 181.
    private var newMixtapeKey: some View {
        Button(action: onTalk) {
            ComposeArt.Picture("new_mixtape")
                .aspectRatio(350 / 52, contentMode: .fit)
                .frame(maxHeight: compact ? 44 : 52)
        }
        .buttonStyle(DeckPressStyle())
        .disabled(running)
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .accessibilityLabel("New Mixtape")
        .accessibilityHint("Opens the mixtape request screen")
    }

    // MARK: Tapes

    private var tapesSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                DeckStampedText(text: "\(history.count) \(history.count == 1 ? "MIXTAPE" : "MIXTAPES")",
                                size: 15, light: true)
                Spacer()
            }
            .padding(.horizontal, 3)
            .padding(.top, 0)
            .padding(.bottom, 3)

            if selecting && !history.isEmpty { selectBar }

            if history.isEmpty {
                Text("No mixtapes yet. Tap New Mixtape and ask for one.")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Palette.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }

            if !history.isEmpty {
                // The list fills the rest of the screen; the wheel is its scrollbar.
                WheelScroller(detents: history.count, label: "Mixtape list",
                              spacing: 8, style: Self.listWheel) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(history) { r in
                            tapeRow(r, missing: missingIDs.contains(r.id))
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 7)
        .background { DeckTapeChassis() }
        .overlay { DeckWornRim(corner: 10) }
    }

    /// Molded beige ABS with a fixed groove spacing across screen sizes.
    static let listWheel = ThumbWheelStyle(
        groovePitchPoints: 4.2, highlightStrength: 0.092, grooveFloor: 0.57,
        arc: 1.24, ribTilt: 0.49, gloss: 27, grain: 0.065,
        tint: RGBA(r: 0.92, g: 0.745, b: 0.49),
        chassis: RGBA(r: 0.10, g: 0.09, b: 0.08), breadth: 28)

    /// The play key uses the same artwork as the supplied mockup.
    private var playFace: some View { DeckTapeKey() }

    /// Every row key is this wide, so the plate maths below stays true.
    static let keySide: CGFloat = 46
    private static let keyGap: CGFloat = 3

    /// The creation date already has a dedicated metadata line. Strip only
    /// date-shaped suffixes added by the app, without changing saved playlist names.
    static func labelTitle(_ name: String) -> String {
        name.replacingOccurrences(
            of: #"(?:\s*·\s*(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?\s+\d{1,2}(?:,?\s+\d{4})?)+$"#,
            with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// Shown while picking several mixtapes to remove.
    private var selectBar: some View {
        HStack(spacing: 8) {
            Button { confirmBulk = true } label: {
                barKey("Delete Selected (\(selectedRecords.count))",
                       fill: Color(red: 0.55, green: 0.08, blue: 0.05))
            }
            .buttonStyle(DeckPressStyle())
            .disabled(selectedRecords.isEmpty)
            .opacity(selectedRecords.isEmpty ? 0.5 : 1)
            Button { endSelecting() } label: {
                barKey("Done", fill: Color(red: 0.30, green: 0.28, blue: 0.24))
            }
            .buttonStyle(DeckPressStyle())
            .frame(width: 90)
        }
        .padding(.horizontal, 3)
        .padding(.bottom, 4)
    }

    private func barKey(_ title: String, fill: Color) -> some View {
        Text(title)
            .font(.custom("CourierNewPS-BoldMT", size: 12))
            .foregroundStyle(Color(red: 0.93, green: 0.89, blue: 0.80))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background {
                RoundedRectangle(cornerRadius: 6).fill(fill)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.8), lineWidth: 1.5))
            }
            .contentShape(Rectangle())
    }

    private func tapeRow(_ r: MixRecord, missing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            DeckSwipeRow(isOpen: openRow == r.id, enabled: !selecting,
                         onOpen: { openRow = r.id },
                         onClose: { if openRow == r.id { openRow = nil } },
                         onDelete: { askDelete(r) },
                         onSelect: { startSelecting(r) }) {
                rowFace(r, missing: missing)
            }

            if expanded.contains(r.id) {
                songDetail(r)
                    .padding(.horizontal, 10)
            }
        }
    }

    private func rowFace(_ r: MixRecord, missing: Bool) -> some View {
            HStack(spacing: Self.keyGap) {
                if selecting {
                    Image(systemName: selected.contains(r.id) ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color(red: 0.93, green: 0.60, blue: 0.22))
                        .frame(width: 28, height: 64)
                        .contentShape(Rectangle())
                        .onTapGesture { toggleSelected(r) }
                        .accessibilityHidden(true)
                }
                Button { selecting ? toggleSelected(r) : onToggle(r) } label: {
                    HStack(spacing: 8) {
                        stripe(for: r)
                        DeckTapeLabelText(
                            title: Self.labelTitle(r.playlistName),
                            metadata: "\(r.songIDs.count) songs · \(r.date.formatted(.dateTime.month().day())) · \(r.folder ?? "root")",
                            request: r.requestText,
                            missing: missing
                        )
                        // Let the paper take the remaining width beside the fixed play key.
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, 5)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, minHeight: typeSize > .large ? 73 : 65)
                    .background { DeckTapeLabel() }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(selecting && selected.contains(r.id) ? .isSelected : [])
                .accessibilityHint(selecting ? "Selects or deselects this mixtape"
                                   : expanded.contains(r.id) ? "Hides the song list" : "Shows the song list")
                .accessibilityAction(named: "Delete") { askDelete(r) }
                .accessibilityAction(named: "Select") { startSelecting(r) }
                .contextMenu {
                    Button("Remove from Mixtape", systemImage: "trash", role: .destructive) {
                        askDelete(r)
                    }
                }

                if busyRecord == r.id {
                    ProgressView().tint(Palette.text).frame(width: Self.keySide, height: 48)
                } else if missing {
                    Button { onRecreate(r) } label: {
                        Text("REC")
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .foregroundStyle(Palette.onPlate)
                            .frame(width: Self.keySide, height: 48)
                            .background { DeckPlate(part: .keyBlank) }
                            // Taller tap area to match the 65pt row.
                            .padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .frame(width: Self.keySide, height: 64)
                    .buttonStyle(DeckPressStyle())
                    .disabled(selecting)
                    .accessibilityLabel("Recreate \(r.playlistName)")
                } else {
                    Button { onPlay(r) } label: {
                        playFace.frame(width: Self.keySide, height: 48)
                            .padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .frame(width: Self.keySide, height: 64)
                    .buttonStyle(DeckPressStyle())
                    .disabled(selecting)
                    .accessibilityLabel("Play \(r.playlistName)")
                }
            }
            .padding(4)
            .background { DeckHardwareFrame() }
    }

    /// Stable across launches. `hashValue` is seeded per process, so it is not.
    static func stableIndex(_ id: UUID, count: Int) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        withUnsafeBytes(of: id.uuid) { bytes in
            for byte in bytes {
                h = (h ^ UInt64(byte)) &* 0x100000001b3
            }
        }
        return Int(h % UInt64(max(count, 1)))
    }

    /// Each stripe observes palette changes directly, including retained list rows.
    private func stripe(for r: MixRecord) -> some View {
        DeckGenreStripe(record: r)
    }
}

private struct DeckGenreStripe: View {
    let record: MixRecord
    @AppStorage("deck.stripePalette") private var palette = 0

    var body: some View {
        let colors = palette == 0 ? MixtapeColorStory.story(for: record).colors : StripeCode.code(for: record, palette: palette)
        VStack(spacing: 0) {
            ForEach(colors.indices, id: \.self) { index in
                Rectangle().fill(colors[index])
            }
        }
        .frame(width: 10, height: 38)
        .overlay { DeckPaintWear().opacity(0.24) }
        .clipped()
    }
}

/// Swipe left to reveal Select and Delete behind a row.
/// Commits sideways only after 12 pt of mostly horizontal travel.
private struct DeckSwipeRow<Content: View>: View {
    let isOpen: Bool
    let enabled: Bool
    let onOpen: () -> Void
    let onClose: () -> Void
    let onDelete: () -> Void
    let onSelect: () -> Void
    @ViewBuilder let content: () -> Content

    static var revealWidth: CGFloat { 150 }

    /// Live finger travel while a sideways pan runs.
    @State private var dx: CGFloat = 0

    private var base: CGFloat { isOpen ? -Self.revealWidth : 0 }

    private var offset: CGFloat {
        let raw = base + dx
        // Rubber-band past fully open; never past closed.
        if raw < -Self.revealWidth { return -Self.revealWidth + (raw + Self.revealWidth) / 3 }
        return min(0, raw)
    }

    var body: some View {
        content()
            .offset(x: offset)
            .overlay {
                // Tapping the open row closes it instead of expanding.
                if isOpen {
                    Color.clear.contentShape(Rectangle())
                        .offset(x: offset)
                        .onTapGesture { withAnimation(.snappy) { onClose() } }
                        .accessibilityHidden(true)
                }
            }
            .background(alignment: .trailing) {
                actions
                    .opacity(offset < 0 ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .clipShape(Rectangle())
            // UIKit pan that only starts sideways, so vertical drags scroll the list.
            .gesture(SideSwipe(enabled: enabled,
                               onChange: { dx = $0 },
                               onEnd: { t, v in
                                   let landing = base + t + v * 0.15
                                   withAnimation(.snappy) {
                                       dx = 0
                                       if landing < -Self.revealWidth / 2 { onOpen() } else { onClose() }
                                   }
                               }))
    }

    private var actions: some View {
        HStack(spacing: 3) {
            actionKey("SELECT", icon: "checkmark.circle",
                      fill: Color(red: 0.30, green: 0.28, blue: 0.24)) {
                withAnimation(.snappy) { onClose() }
                onSelect()
            }
            actionKey("DELETE", icon: "trash",
                      fill: Color(red: 0.55, green: 0.08, blue: 0.05)) {
                onDelete()
            }
        }
        .padding(.vertical, 4)
        .frame(width: Self.revealWidth)
    }

    private func actionKey(_ title: String, icon: String, fill: Color,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(title).font(.custom("CourierNewPS-BoldMT", size: 11))
            }
            .foregroundStyle(Color(red: 0.93, green: 0.89, blue: 0.80))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 6).fill(fill)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.8), lineWidth: 1.5))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DeckPressStyle())
    }
}

/// Which procedural surface stands in for each piece of skin art.
/// Parts left out keep their artwork: a wordmark and a knob are drawings,
/// not materials, so a shader has nothing to say about them.
enum ProceduralParts {
    static func spec(for part: SkinPart) -> SurfaceSpec? {
        switch part {
        case .header:                       .darkMetal
        case .faceplate:                    .lightMetal
        case .display:                      .screen
        case .labelPlate:                   .plate
        case .keyBlank, .keyBlankPressed:   .key
        case .keyBuild, .keyBuildPressed:   .redKey
        case .keyRecord, .keyRecordPressed: .redKey
        case .buttonPlay, .buttonPlayPressed: .redKey
        case .buttonRound, .buttonRoundPressed: .redKey
        default: nil
        }
    }

    /// True when the part is drawn in its pressed state.
    static func isPressed(_ part: SkinPart) -> Bool {
        switch part {
        case .keyBlankPressed, .keyBuildPressed, .keyRecordPressed,
             .buttonPlayPressed, .buttonRoundPressed: true
        default: false
        }
    }

    @MainActor
    static func surface(for part: SkinPart, corner: CGFloat? = nil) -> ProceduralSurface? {
        guard var spec = spec(for: part) else { return nil }
        spec.pressed = isPressed(part)
        return ProceduralSurface(spec, cornerOverride: corner)
    }
}

/// Art-backed surface: uses the skin's part, or a plain panel when it's missing.
/// Under the Forge theme the same part is generated by a shader instead.
struct DeckPlate: View {
    let part: SkinPart
    var corner: CGFloat? = nil

    var body: some View {
        if Palette.procedural, let surface = ProceduralParts.surface(for: part, corner: corner) {
            surface
        } else if skinHas(part) {
            SkinImage(part: part)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Palette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Palette.dim.opacity(0.5), lineWidth: 1))
        }
    }
}

/// A key whose face is art: the pressed plate swaps in while held.
struct SkinPlateStyle: ButtonStyle {
    let rest: SkinPart
    let pressed: SkinPart

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background { DeckPlate(part: configuration.isPressed ? pressed : rest) }
            .offset(y: configuration.isPressed ? 1 : 0)
    }
}

/// Keys sink slightly when held.
struct DeckPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .offset(y: configuration.isPressed ? 1 : 0)
    }
}

// Procedural deck fittings use point-sized marks, so taller panels gain texture
// instead of stretching it. These also work without the Forge Metal shaders.
private struct DeckWornPanel: View {
    enum Finish { case metal, chassis, red }
    var finish: Finish
    var corner: CGFloat = 10

    private var base: Color {
        switch finish {
        case .metal: Color(red: 0.58, green: 0.55, blue: 0.49)
        case .chassis: Color(red: 0.065, green: 0.075, blue: 0.070)
        case .red: Color(red: 0.48, green: 0.035, blue: 0.022)
        }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: corner)
            .fill(base)
            .overlay {
                Canvas { context, size in
                    // Each cell's seed is independent of the panel dimensions.
                    // Existing marks stay still while a query adds another line.
                    context.drawLayer { patina in
                        patina.addFilter(.blur(radius: 3))
                    for row in 0...Int(size.height / 12) {
                        for col in 0...Int(size.width / 12) {
                            let seed = Double(row * 3571 + col * 997)
                            let rect = CGRect(x: CGFloat(col) * 12 - 8 + noise(seed) * 10,
                                              y: CGFloat(row) * 12 - 8 + noise(seed + 1) * 10,
                                              width: 8 + noise(seed + 2) * 24,
                                              height: 5 + noise(seed + 3) * 16)
                            patina.fill(Path(ellipseIn: rect), with: .color(.black.opacity(noise(seed + 4) * 0.11)))
                        }
                    }
                    }
                    for row in 0...Int(size.height / 2) {
                        for col in 0...Int(size.width / 2) {
                            let seed = Double(row * 7919 + col * 104729)
                            let x = CGFloat(col) * 2 + noise(seed) * 2
                            let y = CGFloat(row) * 2 + noise(seed + 3) * 2
                            let radius = 0.1 + pow(noise(seed + 8), 3) * 0.7
                            let rect = CGRect(x: x, y: y, width: radius * 2, height: radius)
                            context.fill(Path(ellipseIn: rect), with: .color(.black.opacity(0.05 + noise(seed + 1) * 0.30)))
                            context.fill(Path(ellipseIn: rect.offsetBy(dx: 0, dy: 0.35)),
                                         with: .color(.white.opacity(finish == .chassis ? 0.035 : 0.12)))
                            if noise(seed + 4) > 0.994 {
                                var scratch = Path()
                                scratch.move(to: CGPoint(x: x, y: y))
                                scratch.addLine(to: CGPoint(x: x + 3 + noise(seed + 5) * 13,
                                                           y: y - 8 + noise(seed + 6) * 16))
                                context.stroke(scratch, with: .color(Color(red: 0.84, green: 0.75, blue: 0.57).opacity(0.37)), lineWidth: 0.45)
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: corner))
            }
            .overlay {
                if finish != .chassis {
                    DeckWornRim(corner: corner)
                }
            }
            .allowsHitTesting(false)
    }

    private func noise(_ seed: Double) -> Double {
        let value = sin(seed * 12.9898 + 78.233) * 43758.5453
        return value - floor(value)
    }
}

private struct DeckRecessedDisplay: View {
    var body: some View {
        Image(decorative: DeckReferenceArt.display, scale: 3)
            .resizable(capInsets: EdgeInsets(top: 9, leading: 11, bottom: 9, trailing: 11))
            .overlay {
                Color(red: 0.015, green: 0.025, blue: 0.022)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .padding(.horizontal, 10).padding(.vertical, 9)
            }
            .allowsHitTesting(false)
    }
}

private struct DeckStampedText: View {
    let text: String
    var size: CGFloat = 22
    var light = false
    var weight: Font.Weight = .heavy

    private var lettering: some View {
        Text(text).font(.custom(weight == .regular ? "CourierNewPSMT" : "CourierNewPS-BoldMT", fixedSize: size))
            .tracking(0.5).lineLimit(1).minimumScaleFactor(0.7)
    }

    var body: some View {
        lettering
            .foregroundStyle(light ? Color(red: 0.76, green: 0.70, blue: 0.57) : Color(red: 0.075, green: 0.07, blue: 0.055))
            .mask {
                Rectangle().fill(.white)
                    .overlay { DeckPaintWear().blendMode(.destinationOut) }
                    .compositingGroup()
            }
            // A dark upper cut and a faint lower lip read as a recess.
            .shadow(color: .black.opacity(0.7), radius: 0.25, x: 0, y: -0.45)
            .shadow(color: Color(red: 0.80, green: 0.74, blue: 0.62).opacity(0.28), radius: 0, x: 0, y: 0.45)
    }
}

private struct DeckPaintWear: View {
    var body: some View {
        Canvas { context, size in
            for i in 0..<Int(size.width * size.height / 7) {
                let n = Double(i)
                let x = (sin(n * 12.9898) * 43758.5453).fraction * size.width
                let y = (sin(n * 78.233 + 1) * 23421.631).fraction * size.height
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 0.4 + n.truncatingRemainder(dividingBy: 3) * 0.3, height: 0.5)), with: .color(.black.opacity(0.36)))
            }
        }.allowsHitTesting(false)
    }
}

private extension Double {
    var fraction: Double { self - floor(self) }
}

/// Both silhouettes occupy exactly the same bounds, without SF Symbol side bearings.
private struct DeckInsetIcon: Shape {
    var record: Bool
    func path(in rect: CGRect) -> Path {
        if record { return Path(ellipseIn: rect) }
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Pixel regions of the supplied mockup preserve the approved material and lighting.
/// These are sliced once at decode time, not regenerated during rendering.
@MainActor
private enum DeckReferenceArt {
    private static let atlas = UIImage(named: "deck_reference")!.cgImage!
    static let wordmark = region(62, 139, 462, 200)
    static let cassette = region(537, 151, 330, 202)
    static let screw = region(60, 371, 31, 31)
    static let play = region(835, 1014, 120, 120)
    static let row = region(82, 1003, 884, 139)
    static let display = region(87, 574, 876, 94)
    static func region(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGImage {
        let sx = CGFloat(atlas.width) / 1050
        let sy = CGFloat(atlas.height) / 1498
        return atlas.cropping(to: CGRect(x: x*sx, y: y*sy, width: width*sx, height: height*sy))!
    }
}

/// Broken metallic highlights over a deep black socket, never a solid pale frame.
private struct DeckWornRim: View {
    var corner: CGFloat = 9
    var body: some View {
        RoundedRectangle(cornerRadius: corner)
            .strokeBorder(.black.opacity(0.95), lineWidth: 3)
            .overlay {
                RoundedRectangle(cornerRadius: corner - 1).inset(by: 1.5)
                    .strokeBorder(Color(red: 0.63, green: 0.58, blue: 0.47), lineWidth: 0.9)
                    .mask {
                        Canvas { context, size in
                            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.13)))
                            for i in 0..<Int((size.width + size.height) * 1.5) {
                                let n = Double(i)
                                let x = (sin(n * 17.17) * 39183.1).fraction * size.width
                                let y = (sin(n * 41.3) * 17391.8).fraction * size.height
                                context.fill(Path(CGRect(x: x, y: y, width: 0.5 + n.truncatingRemainder(dividingBy: 4), height: 1)), with: .color(.white))
                            }
                        }
                    }
                RoundedRectangle(cornerRadius: max(1, corner - 3)).inset(by: 4)
                    .strokeBorder(.black.opacity(0.8), lineWidth: 1)
            }
            .allowsHitTesting(false)
    }
}

private struct DeckGlossKey: View {
    var red: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(LinearGradient(stops: [
                .init(color: red ? Color(red: 0.85, green: 0.20, blue: 0.12) : Color(white: 0.26), location: 0),
                .init(color: red ? Color(red: 0.53, green: 0.035, blue: 0.019) : Color(white: 0.065), location: 0.15),
                .init(color: red ? Color(red: 0.40, green: 0.017, blue: 0.012) : Color(white: 0.04), location: 0.8),
                .init(color: red ? Color(red: 0.65, green: 0.07, blue: 0.035) : Color(white: 0.13), location: 1)
            ], startPoint: .top, endPoint: .bottom))
            .overlay { DeckWornPanel(finish: red ? .red : .chassis).blendMode(.softLight).opacity(0.7) }
            .overlay {
                RoundedRectangle(cornerRadius: 8).inset(by: 2)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
            }
            .padding(4)
            .background(DeckRecessedDisplay())
    }
}

/// Fills the spare height under the controls in the two-column layout.
private struct DeckSpeakerPanel: View {
    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<22, id: \.self) { _ in
                Capsule().fill(.black)
                    .overlay(Capsule().strokeBorder(Color(red: 0.37, green: 0.34, blue: 0.28), lineWidth: 0.7))
                    .shadow(color: .white.opacity(0.25), radius: 0, x: 0.6, y: 0.5)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { DeckZincBackdrop() }
        .overlay {
            VStack {
                HStack { DeckPanelScrew(); Spacer(); DeckPanelScrew() }
                Spacer()
                HStack { DeckPanelScrew(); Spacer(); DeckPanelScrew() }
            }
            .padding(6)
        }
        .accessibilityHidden(true)
    }
}

private struct DeckPanelScrew: View {
    var body: some View {
        Image(decorative: DeckReferenceArt.screw, scale: 3).resizable().scaledToFit()
            .clipShape(Circle()).frame(width: 10, height: 10)
    }
}


/// The texture remains at a fixed point scale as the panel grows. Lighting is
/// anchored to its top left, fades over 240 points, then stays dark below it.
private struct DeckZincBackdrop: View {
    @AppStorage("deck.controlsMaterial") private var selection = 1
    var body: some View {
        Group {
            if (1...5).contains(selection) {
                DeckMaterialTexture(name: "deck_material_C\(selection)")
            } else {
                Color(red: 0.53, green: 0.49, blue: 0.41)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay { DeckWornRim(corner: 10) }
        .allowsHitTesting(false)
    }
}

/// Fixed-scale artwork keeps the black paint grain stable as the list expands.
struct DeckTapeChassis: View {
    @AppStorage("deck.mixtapesMaterial") private var selection = 3
    var body: some View {
        Group {
            if (1...5).contains(selection) {
                DeckMaterialTexture(name: "deck_material_M\(selection)")
            } else {
                Color(red: 0.025, green: 0.030, blue: 0.025)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .allowsHitTesting(false)
    }
}

private struct DeckHardwareFrame: View {
    var body: some View {
        Image(decorative: DeckReferenceArt.row, scale: 3)
            .resizable(capInsets: EdgeInsets(top: 5, leading: 6, bottom: 5, trailing: 6))
            .overlay { DeckTapeChassis().padding(4) }
            .allowsHitTesting(false)
    }
}

/// Live printed text for a collapsed mixtape. The system metrics and the
/// category minimums are resolved before constructing each font.
private struct DeckTapeLabelText: View {
    let title: String
    let metadata: LocalizedStringKey
    let request: String
    let missing: Bool

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    @ScaledMetric(relativeTo: .body) private var scaledTitle: CGFloat = 16
    @ScaledMetric(relativeTo: .body) private var scaledDetail: CGFloat = 14

    private static let detailInk = Color(red: 25 / 255.0, green: 19 / 255.0, blue: 14 / 255.0)
    private static let missingInk = Color(red: 0.62, green: 0.20, blue: 0.14)

    // Keep the same legible sizes on hosts with a flatter system scaling curve.
    private var minimumSizes: (title: CGFloat, detail: CGFloat) {
        switch typeSize {
        case .xSmall, .small, .medium, .large: (16, 14)
        case .xLarge: (18, 16)
        case .xxLarge: (20, 18)
        case .xxxLarge: (22, 20)
        case .accessibility1: (26, 23)
        case .accessibility2: (31, 27)
        case .accessibility3: (38, 33)
        case .accessibility4: (44, 39)
        case .accessibility5: (50, 44)
        @unknown default: (18, 16)
        }
    }

    var body: some View {
        let largePrint = typeSize > .large
        let minimum = minimumSizes
        let titleSize = largePrint ? max(minimum.title, scaledTitle) : minimum.title
        let detailSize = largePrint ? max(minimum.detail, scaledDetail) : minimum.detail
        let detailFace = legibilityWeight == .bold ? "CourierNewPS-BoldMT" : "CourierNewPSMT"

        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title)
                .font(.custom("CourierNewPS-BoldMT", fixedSize: titleSize))
                .foregroundStyle(Palette.onPlate)

            Group {
                Text(metadata)
                    .foregroundStyle(missing ? Self.missingInk : Self.detailInk)
                Text("“\(request)”")
                    .foregroundStyle(Self.detailInk)
            }
            .font(.custom(detailFace, fixedSize: detailSize))
            // A fraction of a point of ink helps the thin Courier strokes read on paper.
            .shadow(color: Self.detailInk.opacity(0.55), radius: 0, x: 0.2)
        }
        .lineLimit(largePrint ? nil : 1)
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
    }
}

private struct DeckTapeLabel: View {
    @AppStorage("deck.labelMaterial") private var labelMaterial = 5
    var body: some View {
        RoundedRectangle(cornerRadius: 6).fill(.black)
            .overlay {
                Color(red: 0.79, green: 0.73, blue: 0.61)
                    .overlay { DeckMaterialTexture(name: "deck_label_L\(labelMaterial)") }
                    .overlay {
                        DeckPaintWear().opacity(0.12)
                        Canvas { context, size in
                            for y in stride(from: 12.0, to: size.height, by: 12) {
                                var line = Path()
                                line.move(to: CGPoint(x: 0, y: y))
                                line.addLine(to: CGPoint(x: size.width, y: y))
                                context.stroke(line, with: .color(.black.opacity(0.14)), lineWidth: 0.35)
                            }
                        }
                    }
                    .compositingGroup()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .padding(3)
            }
            .allowsHitTesting(false)
    }
}

private struct DeckTapeKey: View {
    var body: some View {
        Image(decorative: DeckReferenceArt.play, scale: 3).resizable().scaledToFit()
            .accessibilityHidden(true)
    }
}

/// Fit the full retina artwork to the width. Beyond its natural height, repeat
/// only its lower third, so an expanding panel never stretches grain or relights.
private struct DeckMaterialTexture: View {
    let name: String
    var body: some View {
        if let image = SkinCache.image(name)?.cgImage {
            Canvas { context, size in
                let width = min(size.width, CGFloat(image.width) / 3)
                let height = width * CGFloat(image.height) / CGFloat(image.width)
                let texture = Image(decorative: image, scale: 1)
                guard width > 0, height > 0 else { return }
                for column in 0..<Int(ceil(size.width / width)) {
                    context.drawLayer { strip in
                        strip.clip(to: Path(CGRect(x: CGFloat(column) * width, y: 0, width: width, height: size.height)))
                        if column.isMultiple(of: 2) {
                            strip.translateBy(x: CGFloat(column) * width, y: 0)
                        } else {
                            strip.translateBy(x: CGFloat(column + 1) * width, y: 0)
                            strip.scaleBy(x: -1, y: 1)
                        }
                        strip.draw(texture, in: CGRect(x: 0, y: 0, width: width, height: height))
                        let tail = height / 3
                        if size.height > height {
                            for y in stride(from: height, to: size.height, by: tail) {
                                strip.drawLayer { continuation in
                                    continuation.clip(to: Path(CGRect(x: 0, y: y, width: width, height: tail)))
                                    continuation.draw(texture, in: CGRect(x: 0, y: y - height + tail, width: width, height: height))
                                }
                            }
                        }
                    }
                }
            }
            .allowsHitTesting(false)
        } else {
            Color(red: 0.08, green: 0.08, blue: 0.07)
        }
    }
}

/// Horizontal-only pan. Declines to begin on vertical motion, so the
/// enclosing ScrollView keeps its scroll, like Mail's row swipes.
struct SideSwipe: UIGestureRecognizerRepresentable {
    var enabled: Bool
    var onChange: (CGFloat) -> Void
    var onEnd: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        // iPad and Mac trackpad two-finger swipes.
        pan.allowedScrollTypesMask = .continuous
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let t = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .changed: onChange(t)
        case .ended: onEnd(t, recognizer.velocity(in: recognizer.view).x)
        case .cancelled, .failed: onEnd(0, 0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.5
        }
    }
}
