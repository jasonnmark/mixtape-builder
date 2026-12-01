import SwiftUI
import UIKit

/// Approved recording mockup, sliced once so live labels remain native text.
@MainActor enum RecordingArt {
    private static let atlas = UIImage(named: "recording_reference")!.cgImage!
    static let logo = crop(34, 27, 350, 145)
    static let cassette = crop(20, 466, 900, 328)
    static let cancel = crop(63, 1342, 402, 196)
    static let done = crop(478, 1342, 407, 196)
    private static func crop(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGImage {
        atlas.cropping(to: CGRect(x: x * CGFloat(atlas.width) / 941,
                                 y: y * CGFloat(atlas.height) / 1672,
                                 width: w * CGFloat(atlas.width) / 941,
                                 height: h * CGFloat(atlas.height) / 1672))!
    }
}
