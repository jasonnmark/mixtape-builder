import SwiftUI

// MARK: - Colour

/// Codable colour, so a tuned surface can be saved and shipped as a default.
struct RGBA: Equatable, Codable, Sendable {
    var r: Double, g: Double, b: Double, a: Double = 1

    var color: Color { Color(red: r, green: g, blue: b).opacity(a) }
    var simd: (Float, Float, Float, Float) { (Float(r), Float(g), Float(b), Float(a)) }

    static let steel     = RGBA(r: 0.62, g: 0.61, b: 0.59)
    static let darkSteel = RGBA(r: 0.17, g: 0.16, b: 0.15)
    static let redKey    = RGBA(r: 0.62, g: 0.19, b: 0.17)
    static let cream     = RGBA(r: 0.90, g: 0.87, b: 0.78)
    static let screenLit = RGBA(r: 0.09, g: 0.14, b: 0.10)
    static let paint     = RGBA(r: 0.88, g: 0.86, b: 0.80)
}

// MARK: - Surface

/// Every parameter a procedural deck surface takes. One value type, so the
/// texture lab can tune any surface with the same controls and hand the
/// result back as a literal to paste into the defaults below.
struct SurfaceSpec: Equatable, Codable, Sendable {
    /// What the surface is made of. Drives which shader path runs.
    enum Kind: String, CaseIterable, Codable, Sendable {
        case lightMetal     // brushed aluminium faceplate
        case darkMetal      // dark textured chassis
        case key            // moulded plastic key with a bevelled rim
        case plate          // painted label plate, matte
        case screen         // recessed glass readout

        var title: String {
            switch self {
            case .lightMetal: "Light metal"
            case .darkMetal:  "Dark metal"
            case .key:        "Key"
            case .plate:      "Plate"
            case .screen:     "Screen"
            }
        }
    }

    var kind: Kind = .lightMetal
    var tint: RGBA = .steel

    // Surface roughness
    /// Grain amplitude, 0 is glass and 1 is sandcast.
    var roughness: Double = 0.45
    /// Noise cells per point. Higher is finer.
    var grain: Double = 22
    /// How far the grain smears along the brush direction.
    var anisotropy: Double = 14
    /// Fine hairline scratches.
    var scratches: Double = 0.35
    /// Blotchy age and grime.
    var dirt: Double = 0.18

    // Form
    /// Rim width in points.
    var bevel: Double = 5
    var corner: Double = 7
    /// Degrees, 0 points right and 90 points down.
    var lightAngle: Double = 135
    /// Tightness of the specular highlight.
    var gloss: Double = 12

    // State
    var pressed: Bool = false
    /// A pressed key moves down and left, then sits recessed.
    var pressOffset: CGSize = CGSize(width: -1, height: 2)

    // MARK: Defaults per kind

    static let lightMetal = SurfaceSpec(
        kind: .lightMetal, tint: .steel,
        roughness: 0.5, grain: 26, anisotropy: 18, scratches: 0.4, dirt: 0.15,
        bevel: 4, corner: 6, lightAngle: 128, gloss: 14)

    static let darkMetal = SurfaceSpec(
        kind: .darkMetal, tint: .darkSteel,
        roughness: 0.62, grain: 34, anisotropy: 3, scratches: 0.22, dirt: 0.3,
        bevel: 4, corner: 6, lightAngle: 128, gloss: 8)

    static let key = SurfaceSpec(
        kind: .key, tint: .steel,
        roughness: 0.3, grain: 18, anisotropy: 8, scratches: 0.2, dirt: 0.12,
        bevel: 7, corner: 8, lightAngle: 128, gloss: 16)

    static let redKey = SurfaceSpec(
        kind: .key, tint: .redKey,
        roughness: 0.34, grain: 18, anisotropy: 6, scratches: 0.26, dirt: 0.16,
        bevel: 7, corner: 8, lightAngle: 128, gloss: 16)

    static let plate = SurfaceSpec(
        kind: .plate, tint: .cream,
        roughness: 0.4, grain: 30, anisotropy: 1, scratches: 0.12, dirt: 0.24,
        bevel: 3, corner: 4, lightAngle: 128, gloss: 4)

    static let screen = SurfaceSpec(
        kind: .screen, tint: .screenLit,
        roughness: 0.2, grain: 40, anisotropy: 1, scratches: 0.08, dirt: 0.1,
        bevel: 5, corner: 4, lightAngle: 128, gloss: 22)

    static let presets: [SurfaceSpec] = [lightMetal, darkMetal, key, redKey, plate, screen]
}

// MARK: - Lettering

/// Lettering cut into or raised out of a surface, optionally filled with paint.
struct EmbossSpec: Equatable, Codable, Sendable {
    /// True cuts the letters in, false raises them.
    var engraved: Bool = true
    /// Height of the bevel ramp in points.
    var depth: Double = 1.0
    /// How far the ramp reaches from the glyph edge, in points.
    var radius: Double = 1.4
    /// Paint sitting in the cut. Clear leaves bare metal.
    var paint: RGBA? = .paint
    /// How worn the paint is, 0 is fresh and 1 is nearly gone.
    var wear: Double = 0.15
    var lightAngle: Double = 128

    static let engravedBare = EmbossSpec(engraved: true, depth: 1.0, radius: 1.4, paint: nil)
    static let paintedCut = EmbossSpec(engraved: true, depth: 1.1, radius: 1.5, paint: .paint, wear: 0.18)
    static let raised = EmbossSpec(engraved: false, depth: 1.2, radius: 1.6, paint: nil)
}

// MARK: - Tuning store

/// Specs the texture lab has tuned. Kept out of the render path so a
/// slider drag never touches disk on the main thread.
@MainActor
final class SurfaceTuning: ObservableObject {
    static let shared = SurfaceTuning()
    private let key = "surfaceTuning.v1"

    @Published var specs: [String: SurfaceSpec] = [:]
    @Published var notes: [String: String] = [:]

    private init() { load() }

    func spec(_ name: String, default fallback: SurfaceSpec) -> SurfaceSpec {
        specs[name] ?? fallback
    }

    func save() {
        let payload = Payload(specs: specs, notes: notes)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    func reset() {
        specs = [:]; notes = [:]
        UserDefaults.standard.removeObject(forKey: key)
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return }
        specs = payload.specs
        notes = payload.notes
    }

    private struct Payload: Codable { var specs: [String: SurfaceSpec]; var notes: [String: String] }
}
