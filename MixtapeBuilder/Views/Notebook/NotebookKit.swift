import SwiftUI

/// Fonts, colors and drawn pieces for the notebook review page.
enum NB {
    static let ink = Color("nb-ink")
    static let bodyInk = Color("nb-body-ink")
    static let red = Color("nb-red-pencil")
    static let paper = Color("nb-paper-base")
    static let cream = Color("nb-cream-ink")
    static let secondary = Color("nb-secondary-ink")

    static func arvo(_ size: CGFloat, _ style: Font.TextStyle = .headline) -> Font { .custom("Arvo-Bold", size: size, relativeTo: style) }
    static func cabin(_ size: CGFloat, _ style: Font.TextStyle = .body) -> Font { .custom("Cabin-Regular", size: size, relativeTo: style) }
    static func cabinSemi(_ size: CGFloat, _ style: Font.TextStyle = .body) -> Font { .custom("Cabin-SemiBold", size: size, relativeTo: style) }
    static func caveat(_ size: CGFloat) -> Font { .custom("Caveat-Bold", size: size, relativeTo: .body) }

    /// Artwork as drawn, never tinted by the surrounding button or theme.
    static func img(_ name: String) -> Image { Image(name).renderingMode(.original) }

    /// Nine-part frames with the asset map's point insets.
    /// (The supplied catalog slicing repeated corners at 2×/3×, so it was removed.)
    static func frame(_ name: String) -> some View {
        let wash = name == "nb-unmatched-wash"
        let i = wash ? EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10)
                     : EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        return img(name).resizable(capInsets: i, resizingMode: .tile).accessibilityHidden(true)
    }

    /// Stable across launches (Swift's Hasher is reseeded every run).
    static func pick(_ key: String, salt: String, count: Int) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        for b in (salt + "|" + key.lowercased()).utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return Int(h % UInt64(count))
    }
}

/// Repeats an image at native size across the width, clipping the end.
struct NBTiledLine: View {
    let name: String
    var height: CGFloat = 2
    var body: some View {
        NB.img(name).resizable(resizingMode: .tile)
            .frame(height: height).frame(maxWidth: .infinity)
            .clipped().accessibilityHidden(true)
    }
}

/// Grey-blue pencil rule sized to the width, 2 pt tall.
struct NBPencilRule: View {
    var variant = 0
    var opacity = 0.48
    var body: some View {
        NB.img("nb-pencil-rule-\(["a", "b", "c", "d"][variant % 4])").resizable()
            .frame(height: 2).frame(maxWidth: .infinity)
            .opacity(opacity).accessibilityHidden(true)
    }
}

/// Wraps whole chips onto new lines; a chip wider than a line wraps its own text.
struct NBFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 2   // chips carry 3 pt of their own margin

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width: width)
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for (i, size) in zip(row.items, row.sizes) {
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                  proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var items: [Int] = []; var sizes: [CGSize] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [], row = Row()
        for (i, view) in subviews.enumerated() {
            let ideal = view.sizeThatFits(.unspecified)
            let size = ideal.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if !row.items.isEmpty, needed > width { rows.append(row); row = Row() }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.items.append(i); row.sizes.append(size); row.height = max(row.height, size.height)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// One removable item: label, optional qualifier, and an ×.
struct NBChip: View {
    let label: String
    var qualifier: String? = nil
    var onRemove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 6) {
            Text(label + (qualifier.map { " (\($0))" } ?? ""))
                .font(NB.cabin(18))
                .foregroundStyle(NB.bodyInk)
                .fixedSize(horizontal: false, vertical: true)
            if let onRemove {
                Button(action: onRemove) {
                    NB.img("nb-remove").resizable().frame(width: 18, height: 18)
                        .frame(width: 34, height: 38)
                        // 44 pt tall target, inside the chip's own transparent margin.
                        .contentShape(Rectangle().inset(by: -3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(label)")
            }
        }
        .padding(.leading, 14).padding(.trailing, onRemove == nil ? 14 : 4)
        .frame(minHeight: 38)
        .background { NB.frame("nb-chip") }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
    }
}

/// "+ Add …" chip.
struct NBAddChip: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                NB.img("nb-add").resizable().frame(width: 18, height: 18)
                Text(title).font(NB.cabin(18)).foregroundStyle(NB.bodyInk)
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
            .frame(minHeight: 38)
            .background { NB.frame("nb-chip") }
            .padding(.vertical, 3)          // 44 pt target
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Typing blank in the notebook's field frame; returns on submit.
struct NBEntry: View {
    let prompt: String
    @Binding var text: String
    let onSubmit: () -> Void
    let onCancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField(prompt, text: $text)
                .font(NB.cabin(18)).foregroundStyle(NB.bodyInk)
                .submitLabel(.done).focused($focused)
                .onSubmit(onSubmit)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background { NB.frame("nb-field") }
            Button("Cancel", action: onCancel)
                .font(NB.cabinSemi(16)).foregroundStyle(NB.secondary)
                .frame(minWidth: 44, minHeight: 44)
        }
        .onAppear { focused = true }
    }
}

/// Section heading in the printed slab face, with an optional icon.
struct NBHeading: View {
    let title: String
    var icon: String? = nil
    var size: CGFloat = 21
    var body: some View {
        HStack(spacing: 10) {
            if let icon { NB.img(icon).resizable().frame(width: 24, height: 24).accessibilityHidden(true) }
            Text(title.uppercased()).font(NB.arvo(size)).foregroundStyle(NB.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// On/Off switch drawn with the selection and chip frames.
struct NBSwitch: View {
    let label: String
    @Binding var isOn: Bool
    var body: some View {
        Button { isOn.toggle() } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                (isOn ? AnyView(NB.frame("nb-selection")) : AnyView(NB.frame("nb-chip")))
                Text(isOn ? "On" : "Off")
                    .font(NB.cabinSemi(17)).foregroundStyle(isOn ? NB.cream : NB.bodyInk)
                    .frame(maxWidth: .infinity, alignment: isOn ? .leading : .trailing)
                    .padding(.horizontal, 12)
                NB.img("nb-toggle-thumb").resizable().frame(width: 28, height: 28).padding(.horizontal, 4)
            }
            .frame(width: 92, height: 36)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// Pencil fader: tiled track, thumb at the value (−1…1).
struct NBFader: View {
    let label: String
    let low: String, high: String
    @Binding var value: Double
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack { end(low); Spacer(); end(high) }
                    track
                }
            } else {
                HStack(spacing: 12) {
                    end(low).frame(minWidth: 80, alignment: .leading)
                    track
                    end(high).frame(minWidth: 70, alignment: .trailing)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(Self.describe(value, low: low, high: high))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(1, (value + 0.25).rounded(toPlaces: 2))
            case .decrement: value = max(-1, (value - 0.25).rounded(toPlaces: 2))
            @unknown default: break
            }
        }
    }

    private func end(_ s: String) -> some View { Text(s).font(NB.cabin(17)).foregroundStyle(NB.bodyInk) }

    private var track: some View {
        GeometryReader { geo in
            let w = max(geo.size.width - 32, 1)
            ZStack(alignment: .leading) {
                NBTiledLine(name: "nb-fader-track", height: 4)
                NB.img("nb-fader-thumb").resizable().frame(width: 32, height: 32)
                    .offset(x: CGFloat((value + 1) / 2) * w)
            }
            .frame(height: 44)
            .contentShape(Rectangle())
            // Sideways drags only; a vertical swipe still scrolls the page.
            .gesture(DragGesture(minimumDistance: 10).onChanged { g in
                guard abs(g.translation.width) > abs(g.translation.height) else { return }
                let v = Double((g.location.x - 16) / w) * 2 - 1
                value = min(1, max(-1, v))
            })
        }
        .frame(height: 44)
    }

    static func describe(_ v: Double, low: String, high: String) -> String {
        abs(v) < 0.1 ? "Middle" : "\(Int((abs(v) * 100).rounded())) percent toward \(v < 0 ? low : high)"
    }
}

private extension Double {
    func rounded(toPlaces p: Int) -> Double { let m = pow(10, Double(p)); return (self * m).rounded() / m }
}

/// Build & Play stamp: frame by state, live label, play glyph, mirrored rays.
struct NBBuildStyle: ButtonStyle {
    var busy = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let frame = !enabled ? "nb-build-disabled" : configuration.isPressed ? "nb-build-pressed" : "nb-build-ready"
        HStack(spacing: 12) {
            if enabled && !busy { NB.img("nb-rays").resizable().frame(width: 24, height: 24).accessibilityHidden(true) }
            if busy { ProgressView().tint(NB.cream) }
            else { NB.img("nb-play").resizable().frame(width: 26, height: 26).accessibilityHidden(true) }
            configuration.label
                .font(NB.arvo(21, .title3)).foregroundStyle(NB.cream)
                .multilineTextAlignment(.center)
            if enabled && !busy {
                NB.img("nb-rays").resizable().frame(width: 24, height: 24)
                    .scaleEffect(x: -1).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 60)
        .background { NB.frame(frame) }
    }
}

/// Paper, margin line, edges, corners and binding rings, sized to the content.
struct NBPaper: View {
    /// Vibe section bounds; the faint ruling skips it (rows draw their own).
    var skip: CGRect = .zero
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                NB.paper
                NB.img("nb-paper").resizable(resizingMode: .tile)
                ruling(size)
                NB.img("nb-margin").resizable(resizingMode: .tile)
                    .frame(width: 4, height: size.height).offset(x: 23)
                NB.img("nb-edge-left").resizable(resizingMode: .tile).frame(width: 9, height: size.height)
                NB.img("nb-edge-right").resizable(resizingMode: .tile).frame(width: 9, height: size.height)
                    .offset(x: size.width - 9)
                NB.img("nb-edge-top").resizable(resizingMode: .tile).frame(width: size.width, height: 9)
                NB.img("nb-edge-bottom").resizable(resizingMode: .tile).frame(width: size.width, height: 9)
                    .offset(y: size.height - 9)
                corner("tl", 0, 0)
                corner("tr", size.width - 24, 0)
                corner("bl", 0, size.height - 24)
                corner("br", size.width - 24, size.height - 24)
                ForEach([0.16, 0.38, 0.61, 0.84], id: \.self) { f in
                    NB.img("nb-binding-ring").resizable().frame(width: 24, height: 29)
                        .offset(x: size.width * f - 12, y: -6)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .accessibilityHidden(true)
    }

    private func corner(_ name: String, _ x: CGFloat, _ y: CGFloat) -> some View {
        NB.img("nb-corner-\(name)").resizable().frame(width: 24, height: 24).offset(x: x, y: y)
    }

    /// Faint stationery ruling at a 32 pt pitch.
    private func ruling(_ size: CGSize) -> some View {
        let opacity = contrast == .increased ? 0.25 : 0.48
        let lines = Array(stride(from: CGFloat(56), to: size.height - 12, by: 32))
            .filter { !(skip.height > 0 && $0 >= skip.minY - 8 && $0 <= skip.maxY + 8) }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, y in
                NBPencilRule(variant: i, opacity: opacity)
                    .frame(width: size.width - 18).offset(x: 9, y: y)
            }
        }
    }
}
