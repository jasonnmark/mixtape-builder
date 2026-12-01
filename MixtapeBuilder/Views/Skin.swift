import SwiftUI
import UIKit
import os

// MARK: - Parts

/// Every piece of art a skin may supply. A skin can ship any subset;
/// anything missing falls back to the drawn version.
enum SkinPart: String, CaseIterable, Sendable {
    case wordmark, faceplate, header, display, knob, screw
    case labelPlate = "label_plate"
    case keyBlank = "key_blank", keyBlankPressed = "key_blank_pressed"
    case keyBuild = "key_build", keyBuildPressed = "key_build_pressed"
    case keyRecord = "key_record", keyRecordPressed = "key_record_pressed"
    case buttonRound = "button_round", buttonRoundPressed = "button_round_pressed"
    case buttonPlay = "button_play", buttonPlayPressed = "button_play_pressed"
    case grilleDark = "grille_dark", grilleBronze = "grille_bronze"
    case cassetteStripe = "cassette_stripe", cassetteCream = "cassette_cream"
    case paperStrip = "paper_strip"
    case vuFace = "vu_face", vuNeedle = "vu_needle", vuCap = "vu_cap"
    case dialKnob = "dial_knob", dialPlate = "dial_plate"
    case sliderTrack = "slider_track", sliderThumb = "slider_thumb"
    case keyMic = "key_mic", keyMicPressed = "key_mic_pressed"
    case keyStop = "key_stop", keyStopPressed = "key_stop_pressed"
    case keyCancel = "key_cancel", keyCancelPressed = "key_cancel_pressed"
}

// MARK: - Skin

/// A folder of art inside Skins.xcassets, addressed as "<id>/<part>".
/// Adding a skin: drop a namespaced folder in the catalog, add one entry to `all`.
struct Skin: Identifiable, Sendable {
    enum Fit: Sendable {
        /// Nine-slice: corners stay put, the middle stretches to any size.
        case stretch(EdgeInsets)
        /// Whole image scaled, aspect kept. Right for baked-in lettering.
        case fit
        case tile
    }

    let id: String
    let name: String
    var fits: [SkinPart: Fit] = [:]

    /// Sensible behaviour per part, so a new skin needs no configuration.
    static let defaultFits: [SkinPart: Fit] = [
        .header: .stretch(EdgeInsets(top: 20, leading: 20, bottom: 20, trailing: 20)),
        .display: .stretch(EdgeInsets(top: 12, leading: 26, bottom: 12, trailing: 26)),
        .labelPlate: .stretch(EdgeInsets(top: 16, leading: 24, bottom: 16, trailing: 24)),
        .keyBlank: .stretch(EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28)),
        .keyBlankPressed: .stretch(EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28)),
        .grilleDark: .stretch(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)),
        .grilleBronze: .stretch(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)),
        .faceplate: .stretch(EdgeInsets()),
        // 60 px end caps at @3x.
        .sliderTrack: .stretch(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
    ]

    func fit(_ part: SkinPart) -> Fit { fits[part] ?? Self.defaultFits[part] ?? .fit }
    func path(_ part: SkinPart) -> String { "\(id)/\(part.rawValue)" }
    func has(_ part: SkinPart) -> Bool { SkinCache.image(path(part)) != nil }
    func art(_ part: SkinPart) -> UIImage? { SkinCache.image(path(part)) }

    /// Natural size in points, for laying out around a part.
    func size(_ part: SkinPart) -> CGSize? { art(part)?.size }

    // MARK: Registry

    static let deck = Skin(id: "deck", name: "Deck")
    static let all: [Skin] = [deck]
    static func named(_ id: String) -> Skin? { all.first { $0.id == id } }

    /// The skin the current theme uses, if any.
    static var current: Skin? { Palette.retro ? deck : nil }
}

/// Catalog lookups are not free; a view body may ask dozens of times per frame.
enum SkinCache {
    private static let lock = OSAllocatedUnfairLock<[String: UIImage?]>(initialState: [:])

    static func image(_ name: String) -> UIImage? {
        if let hit = lock.withLock({ $0[name] }) { return hit }
        let found = UIImage(named: name)
        lock.withLock { $0[name] = found }
        return found
    }

    /// Decodes every part off the main thread so the first frame doesn't stall.
    static func warm(_ skin: Skin) {
        Task.detached(priority: .utility) {
            for part in SkinPart.allCases {
                let name = skin.path(part)
                let img = UIImage(named: name)
                img?.preparingForDisplay()
                lock.withLock { $0[name] = img }
            }
        }
    }
}

// MARK: - Rendering

/// Draws one part of the current skin. Renders nothing when the skin
/// doesn't ship it, so callers can supply their own fallback.
struct SkinImage: View {
    let part: SkinPart
    var skin: Skin? = Skin.current

    var body: some View {
        if let skin, let ui = skin.art(part) {
            switch skin.fit(part) {
            case .fit:
                Image(uiImage: ui).resizable().scaledToFit()
            case .stretch(let caps):
                Image(uiImage: ui).resizable(capInsets: caps, resizingMode: .stretch)
            case .tile:
                Image(uiImage: ui).resizable(resizingMode: .tile)
            }
        }
    }
}

/// True when the current skin can draw this part.
func skinHas(_ part: SkinPart) -> Bool { Skin.current?.has(part) ?? false }

/// A key whose face is artwork, swapping to the pressed plate while held.
/// Any label passed in is used for VoiceOver only — the lettering is in the art.
struct SkinKeyStyle: ButtonStyle {
    let rest: SkinPart
    let pressed: SkinPart
    var height: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        SkinImage(part: configuration.isPressed ? pressed : rest)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.96 : 1)
    }
}

/// Fixed-size art button (round talk button, small play key).
struct SkinIconStyle: ButtonStyle {
    let rest: SkinPart
    let pressed: SkinPart
    var side: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        SkinImage(part: configuration.isPressed ? pressed : rest)
            .frame(width: side, height: side)
            .contentShape(Rectangle())
    }
}
