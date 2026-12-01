import SwiftUI
import UIKit

/// Recorder and New Mixtape art from the v3 pack, placed per Controls/layout.json.
/// Coordinates are points on the 390 × 844 reference.
@MainActor enum ComposeArt {
    static func image(_ name: String) -> UIImage? { SkinCache.image("compose/\(name)") }

    /// Draws a pack image at whatever frame it is given, or nothing when missing.
    struct Picture: View {
        let name: String
        init(_ name: String) { self.name = name }
        var body: some View {
            if let ui = ComposeArt.image(name) {
                Image(uiImage: ui).resizable().interpolation(.high)
            }
        }
    }

    /// Hide "Flip to stop" by setting this false.
    static let showFlipHint = true

    // MARK: Dial sprite

    static let frameAngles: [Double] = [
        -129, -126, -123, -120, -117, -114, -111, -108, -105, -102,
        -100.33333, -99, -96.75, -96, -93, -90, -87, -84, -81, -78,
        -75, -72, -71.66667, -69, -66, -64.5, -63, -60, -57, -54,
        -51, -48, -45, -43, -42, -39, -36, -33, -32.25, -30,
        -27, -24, -21, -18, -15, -14.33333, -12, -9, -6, -3,
        0, 3, 6, 9, 12, 14.33333, 15, 18, 21, 24,
        27, 30, 32.25, 33, 36, 39, 42, 43, 45, 48,
        51, 54, 57, 60, 63, 64.5, 66, 69, 71.66667, 72,
        75, 78, 81, 84, 87, 90, 93, 96, 96.75, 99,
        100.33333, 102, 105, 108, 111, 114, 117, 120, 123, 126,
        129
    ]
    static let songFrames = [0, 12, 25, 38, 50, 62, 75, 88, 100]
    static let exactFrames = [0, 10, 22, 33, 45, 55, 67, 78, 90, 100]

    static func nearestFrame(to angle: Double) -> Int {
        frameAngles.indices.min { abs(frameAngles[$0] - angle) < abs(frameAngles[$1] - angle) } ?? 0
    }

    private static var frames: [Int: CGImage] = [:]

    /// One 207 × 222 px cell of the 10-column sheet.
    static func dialFrame(_ i: Int) -> CGImage? {
        let i = min(max(i, 0), frameAngles.count - 1)
        if let hit = frames[i] { return hit }
        guard let sheet = image("dial_turns")?.cgImage else { return nil }
        let rect = CGRect(x: (i % 10) * 207, y: (i / 10) * 222, width: 207, height: 222)
        let cell = sheet.cropping(to: rect)
        frames[i] = cell
        return cell
    }
}
