//  ProceduralGlyphs.swift
//  Lettering and deck symbols cut into, or raised out of, whatever is behind
//  them. No baked art: every pixel comes from the glyph's own alpha.
//
//  Three techniques, picked by how big the glyph actually renders:
//
//  * >= 15pt: Metal `layerEffect`. Reads the rasterised alpha as a height
//    field, takes its gradient and lights it, with a specular term and edge
//    weighted paint wear.
//  * 10.5 to 15pt: letterpress plus two soft masked walls. No shader for the
//    relief, and a tight enough bevel not to swallow a 2pt stem.
//  * < 10.5pt: letterpress alone. Any blur at all turns 9pt type to mush.
//
//  Light convention: `lightAngle` is degrees anticlockwise on screen, 0 from
//  the right and 90 from above, so the deck default of 128 lights from the
//  upper left.

import SwiftUI

// MARK: - Public API

/// Lettering cut into or raised out of the surface behind it.
struct EmbossedText: View {
    private let text: String
    private let font: Font
    private let tracking: CGFloat
    private let spec: EmbossSpec

    @State private var measuredHeight: CGFloat = 0

    init(_ text: String,
         font: Font = .system(size: 22, weight: .heavy, design: .monospaced),
         tracking: CGFloat = 1,
         spec: EmbossSpec = .paintedCut) {
        self.text = text
        self.font = font
        self.tracking = tracking
        self.spec = spec
    }

    var body: some View {
        // SwiftUI's Font is opaque, so the point size is recovered from the
        // laid out line height, measured at 1.196 to 1.222 times point size
        // across weights. Until that measurement lands there is no honest
        // size, and EmbossCore falls back to the letterpress rather than
        // guessing a size that would send 9pt type down the shader path.
        let size = measuredHeight > 0 ? measuredHeight / 1.21 : nil
        let glyph = Glyph { [text, font, tracking] style in
            AnyView(Text(text).font(font).tracking(tracking).foregroundStyle(style))
        }
        EmbossCore(glyph: glyph,
                   spec: spec,
                   nominal: size,
                   stem: (size ?? 12) * EmbossTuning.textStemRatio,
                   seed: EmbossSeed.value(text))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measuredHeight = $0 }
    }
}

/// Transport and power marks, drawn as shapes so they keep a moulded edge.
enum DeckSymbol: String, CaseIterable, Sendable {
    case play, pause, stop, record, rewind, fastForward, eject, power
}

/// A deck symbol under the same emboss treatment as lettering.
struct EmbossedSymbol: View {
    private let symbol: DeckSymbol
    private let spec: EmbossSpec

    @State private var measured: CGFloat = 0

    init(_ symbol: DeckSymbol, spec: EmbossSpec = .paintedCut) {
        self.symbol = symbol
        self.spec = spec
    }

    var body: some View {
        let side = measured > 0 ? measured : nil
        let glyph = Glyph { [symbol] style in
            AnyView(DeckSymbolShape(symbol: symbol).fill(style))
        }
        EmbossCore(glyph: glyph,
                   spec: spec,
                   nominal: side.map { $0 * 0.72 },
                   stem: (side ?? 24) * EmbossTuning.symbolStemRatio,
                   seed: EmbossSeed.value(symbol.rawValue))
            .aspectRatio(1, contentMode: .fit)
            .frame(idealWidth: 28, idealHeight: 28)
            .onGeometryChange(for: CGFloat.self) { min($0.size.width, $0.size.height) } action: { measured = $0 }
    }
}

// MARK: - Tuning

private enum EmbossTuning {
    /// Stem width as a fraction of point size. Deliberately the semibold
    /// figure, not heavy's 0.17: the weight is as unreadable as the size, and
    /// under budgeting only makes a heavy glyph's bevel finer, while over
    /// budgeting spends three quarters of a semibold stem on the ramp.
    static let textStemRatio: CGFloat = 0.105
    /// Stroke width of a deck symbol as a fraction of its box.
    static let symbolStemRatio: CGFloat = 0.26
    /// The lit ramp may not eat more than this share of a stem.
    static let radiusOfStem: CGFloat = 0.42
    /// Soft walls blanket rather than bevel, so they get a tighter budget:
    /// two of them at 0.42 of a 2pt stem overlap and wash the glyph out.
    static let nativeRadiusOfStem: CGFloat = 0.26
    /// Below this nominal size the lit ramp has nothing to sit on.
    static let metalFloor: CGFloat = 15
    /// Below this, any blur at all reads as mush.
    static let nativeFloor: CGFloat = 10.5
}

// MARK: - Core

private struct Glyph {
    let fill: @Sendable (AnyShapeStyle) -> AnyView
}

private enum Technique { case metal, native, hairline }

private struct EmbossCore: View {
    let glyph: Glyph
    let spec: EmbossSpec
    /// Nil until the glyph has been laid out and measured.
    let nominal: CGFloat?
    let stem: CGFloat
    let seed: Float

    @Environment(\.displayScale) private var displayScale

    /// Paint with no alpha is no paint, on every path.
    private var paint: RGBA? {
        guard let p = spec.paint, p.a > 0 else { return nil }
        return p
    }

    /// Relief amplitude. Shared with the shader so depth means the same thing
    /// either side of the technique boundary, and 0 means untouched on both.
    private var gain: CGFloat { min(max(spec.depth, 0) * 0.90, 1.40) }

    private var radius: CGFloat {
        max(0.18, min(spec.radius, stem * EmbossTuning.radiusOfStem))
    }

    private var nativeRadius: CGFloat {
        max(0.18, min(spec.radius, stem * EmbossTuning.nativeRadiusOfStem))
    }

    private var technique: Technique {
        // Size alone picks the technique. A small spec.radius used to demote
        // 40pt lettering to the path built for 10 to 15pt, silently.
        guard let nominal else { return .hairline }
        if nominal >= EmbossTuning.metalFloor { return .metal }
        if nominal >= EmbossTuning.nativeFloor { return .native }
        return .hairline
    }

    /// Unit vector pointing towards the light, in SwiftUI's y down space.
    private var lightVector: CGPoint {
        let a = spec.lightAngle * .pi / 180
        return CGPoint(x: cos(a), y: -sin(a))
    }

    var body: some View {
        switch technique {
        case .metal:    metalBody
        case .native:   nativeBody
        case .hairline: hairlineBody
        }
    }

    // MARK: Metal

    private var metalBody: some View {
        let r = radius
        let p = paint ?? RGBA(r: 0, g: 0, b: 0, a: 0)
        let shader = ShaderLibrary.embossLayer(
            .float(Float(r)),
            .float(Float(max(spec.depth, 0))),
            .float(Float(spec.lightAngle)),
            .float(spec.engraved ? 1 : 0),
            .float4(Float(p.r), Float(p.g), Float(p.b), Float(p.a)),
            .float(Float(spec.wear)),
            .float(seed))
        // The ring sampler reaches exactly r; r is clamped to 0.5 in the shader.
        let reach = max(r, 0.5) + 1.5
        return glyph.fill(AnyShapeStyle(.white))
            .layerEffect(shader, maxSampleOffset: CGSize(width: reach, height: reach))
    }

    // MARK: Letterpress plus soft walls

    private var nativeBody: some View {
        let r = nativeRadius
        let lv = lightVector
        let off = max(r * 1.15, 1 / max(displayScale, 1))
        let g = gain
        // For a cut, the wall away from the light is dark; raised flips it.
        let sign: CGFloat = spec.engraved ? -1 : 1
        let darkOffset = CGSize(width: lv.x * off * sign, height: lv.y * off * sign)
        let lightOffset = CGSize(width: -lv.x * off * sign, height: -lv.y * off * sign)
        let lipOffset = CGSize(width: -lv.x * off * 1.15, height: -lv.y * off * 1.15)

        return ZStack {
            // A halo wide enough to see is a halo wide enough to wash the
            // lettering out, so the burr stays faint and tight.
            if r >= 0.7 {
                lipLayer(offset: lipOffset, blur: r * 0.35, gain: g)
            }
            // The crisp one pixel letterpress underneath. Two soft walls on
            // their own leave a 2pt stem with nothing solid to read, which is
            // why small lettering vanished into the plate without this.
            letterpress
            innerWall(.black.opacity(0.80 * g), offset: darkOffset, blur: r * 0.45)
            innerWall(.white.opacity(0.60 * g), offset: lightOffset, blur: r * 0.45)
        }
    }

    /// One wall of the cut. `ShapeStyle.shadow(.inner:)` scales its shadow by
    /// the base style's alpha, which flattens a translucent recess to nothing,
    /// so the crescent is masked out by hand instead: the glyph minus a shifted,
    /// blurred copy of itself leaves exactly the lit or shadowed wall.
    private func innerWall(_ tint: Color, offset: CGSize, blur: CGFloat) -> some View {
        glyph.fill(AnyShapeStyle(tint))
            .mask {
                ZStack {
                    glyph.fill(AnyShapeStyle(Color.black))
                    glyph.fill(AnyShapeStyle(Color.black))
                        .offset(x: offset.width, y: offset.height)
                        .blur(radius: blur)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
            }
    }

    /// A bright burr on the land just outside an engraved cut, or a cast
    /// shadow under a raised glyph. Knocked out inside the glyph so it can
    /// never read as a drop shadow sitting on top of the letter.
    private func lipLayer(offset: CGSize, blur: CGFloat, gain: CGFloat) -> some View {
        let tint: Color = spec.engraved
            ? .white.opacity(0.26 * gain)
            : .black.opacity(0.30 * gain)
        return ZStack {
            glyph.fill(AnyShapeStyle(tint))
                .offset(x: offset.width, y: offset.height)
                .blur(radius: blur)
            glyph.fill(AnyShapeStyle(Color.black))
                .blendMode(.destinationOut)
        }
        .compositingGroup()
    }

    // MARK: Letterpress

    private var hairlineBody: some View { letterpress }

    /// One device pixel of relief and a solid core. Nothing here blurs, so it
    /// survives any point size: the floor of both small paths.
    private var letterpress: some View {
        let px = 1 / max(displayScale, 1)
        let lv = lightVector
        let g = gain
        // For a cut, the burr catches light on the side away from the light.
        let shift = CGSize(width: -lv.x * px, height: -lv.y * px)
        let relief: Color = spec.engraved
            ? .white.opacity(0.64 * g)
            : .black.opacity(0.52 * g)
        // A bare cut leans on its burr, not on flat darkening: black at 0.52
        // is invisible against a dark faceplate, a bright burr is not.
        let core: Color = paint?.color
            ?? (spec.engraved ? .black.opacity(0.34 * g) : .white.opacity(0.42 * g))

        return ZStack {
            glyph.fill(AnyShapeStyle(relief))
                .offset(x: shift.width, y: shift.height)
            if paint != nil, spec.wear > 0.001 {
                glyph.fill(AnyShapeStyle(core))
                    .colorEffect(ShaderLibrary.paintWear(.float(Float(spec.wear)), .float(seed)))
            } else {
                glyph.fill(AnyShapeStyle(core))
            }
        }
    }
}

// MARK: - Seed

/// FNV-1a, because Swift's own hashing is reseeded every launch and worn
/// paint that moves between launches makes the lettering crawl.
private enum EmbossSeed {
    static func value(_ s: String) -> Float {
        var h: UInt32 = 2166136261
        for b in s.utf8 {
            h ^= UInt32(b)
            h = h &* 16777619
        }
        // 65536 distinct seeds. A 4096 wide space collides about once in every
        // twenty labels, and two labels sharing a seed share their chipping.
        return Float(h & 0xFFFF) * 0.01
    }
}

// MARK: - Symbol shapes

struct DeckSymbolShape: Shape {
    var symbol: DeckSymbol

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2,
                         width: side, height: side)
            .insetBy(dx: side * 0.11, dy: side * 0.11)
        let round = side * 0.085

        switch symbol {
        case .play:
            return Self.triangle(box.insetBy(dx: side * 0.02, dy: 0), facing: .right, round: round)

        case .pause:
            let w = box.width * 0.32
            var p = Path()
            p.addRoundedRect(in: CGRect(x: box.minX, y: box.minY, width: w, height: box.height),
                             cornerSize: CGSize(width: round * 0.7, height: round * 0.7))
            p.addRoundedRect(in: CGRect(x: box.maxX - w, y: box.minY, width: w, height: box.height),
                             cornerSize: CGSize(width: round * 0.7, height: round * 0.7))
            return p

        case .stop:
            var p = Path()
            p.addRoundedRect(in: box.insetBy(dx: side * 0.03, dy: side * 0.03),
                             cornerSize: CGSize(width: round, height: round))
            return p

        case .record:
            var p = Path()
            p.addEllipse(in: box.insetBy(dx: side * 0.02, dy: side * 0.02))
            return p

        case .rewind, .fastForward:
            let facing: Facing = symbol == .rewind ? .left : .right
            let w = box.width * 0.54
            let a = CGRect(x: box.minX, y: box.minY, width: w, height: box.height)
            let b = CGRect(x: box.maxX - w, y: box.minY, width: w, height: box.height)
            var p = Self.triangle(a, facing: facing, round: round * 0.8)
            p.addPath(Self.triangle(b, facing: facing, round: round * 0.8))
            return p

        case .eject:
            let barH = box.height * 0.20
            let gap = box.height * 0.13
            var p = Self.triangle(CGRect(x: box.minX, y: box.minY,
                                         width: box.width, height: box.height - barH - gap),
                                  facing: .up, round: round * 0.8)
            p.addRoundedRect(in: CGRect(x: box.minX, y: box.maxY - barH,
                                        width: box.width, height: barH),
                             cornerSize: CGSize(width: round * 0.5, height: round * 0.5))
            return p

        case .power:
            let lw = side * 0.155
            let centre = CGPoint(x: box.midX, y: box.midY + side * 0.03)
            let radius = box.width * 0.42
            var ring = Path()
            ring.addArc(center: centre, radius: radius,
                        startAngle: .degrees(-58), endAngle: .degrees(238), clockwise: false)
            var p = ring.strokedPath(StrokeStyle(lineWidth: lw, lineCap: .round))
            var bar = Path()
            bar.move(to: CGPoint(x: centre.x, y: box.minY + lw * 0.5))
            bar.addLine(to: CGPoint(x: centre.x, y: centre.y - radius * 0.28))
            p.addPath(bar.strokedPath(StrokeStyle(lineWidth: lw, lineCap: .round)))
            return p
        }
    }

    private enum Facing { case left, right, up }

    /// Triangle with rounded corners, so the symbols read as moulded rather
    /// than die cut.
    private static func triangle(_ r: CGRect, facing: Facing, round: CGFloat) -> Path {
        let pts: [CGPoint]
        switch facing {
        case .right:
            pts = [CGPoint(x: r.minX, y: r.minY),
                   CGPoint(x: r.maxX, y: r.midY),
                   CGPoint(x: r.minX, y: r.maxY)]
        case .left:
            pts = [CGPoint(x: r.maxX, y: r.minY),
                   CGPoint(x: r.maxX, y: r.maxY),
                   CGPoint(x: r.minX, y: r.midY)]
        case .up:
            pts = [CGPoint(x: r.midX, y: r.minY),
                   CGPoint(x: r.maxX, y: r.maxY),
                   CGPoint(x: r.minX, y: r.maxY)]
        }
        var p = Path()
        let first = CGPoint(x: (pts[2].x + pts[0].x) / 2, y: (pts[2].y + pts[0].y) / 2)
        p.move(to: first)
        for i in 0..<pts.count {
            p.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % pts.count], radius: round)
        }
        p.closeSubpath()
        return p
    }
}
