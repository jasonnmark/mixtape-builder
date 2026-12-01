import SwiftUI
import QuartzCore
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Style

/// Everything the wheel's look takes. Derived from a `SurfaceSpec` so the
/// wheel ages with the rest of the deck.
struct ThumbWheelStyle: Equatable, Sendable {

    /// Flutes cut around the full circumference. Only a slice is ever visible.
    var ribs: Int = 132
    /// Center-to-center spacing in points at the front of the wheel.
    /// A nil value uses the fixed circumference rib count above.
    var groovePitchPoints: Double? = nil
    /// Strength of the pale reflection on the crest.
    var highlightStrength: Double = 0.34
    /// Fraction of the light that reaches the deepest part of each groove.
    var grooveFloor: Double = 0.34
    /// Half the visible arc in radians. Bigger shows more cylinder, so the
    /// ribs bunch harder at the two edges.
    var arc: Double = 1.22
    /// Peak surface tilt of a flute, radians.
    var ribTilt: Double = 0.52
    /// Specular tightness.
    var gloss: Double = 96
    /// Light tilt in the cross-section, negative is from above.
    var lightTilt: Double = -0.55
    /// Grain amplitude on the machined face.
    var grain: Double = 0.05

    var tint: RGBA = .steel
    var chassis: RGBA = .darkSteel

    /// Across the ribs: width for a vertical wheel, height for a horizontal one.
    var breadth: CGFloat = 34
    /// Points of finger travel that cover the whole value range.
    var travel: CGFloat = 220
    var corner: CGFloat = 4

    static let standard = ThumbWheelStyle()

    /// A finer knurl, for a small wheel.
    static let fine = ThumbWheelStyle(ribs: 188, arc: 1.26, ribTilt: 0.46, gloss: 120, breadth: 26)

    /// Borrow tint, gloss and light direction from a tuned deck surface.
    /// `lightAngle` is the deck's 2-D convention, so only its vertical
    /// component matters to a cross-section.
    static func from(_ spec: SurfaceSpec, chassis: SurfaceSpec = .darkMetal) -> ThumbWheelStyle {
        var s = ThumbWheelStyle()
        s.tint = spec.tint
        s.chassis = chassis.tint
        s.gloss = max(6, spec.gloss * 2.4)
        s.grain = spec.roughness * 0.11
        s.lightTilt = -0.7 * sin(spec.lightAngle * .pi / 180)
        return s
    }
}

// MARK: - Rib kernel

/// Precomputed tables for one wheel geometry. The strip's shading varies
/// along the scroll axis only, so a frame is one column of pixels.
///
/// Everything that does not depend on rotation is baked here: the angle each
/// pixel sees, the level-of-detail fade where the flutes crowd below two
/// pixels, slot occlusion, the whole lighting response as a function of
/// surface tilt, one flute's cross-section, and the sRGB encode. The
/// per-frame loop is then table lookups and multiplies, with no trig.
private struct RibKernel {

    let count: Int
    let ribCount: Int
    let vertical: Bool
    private let highlightStrength: Double

    private var theta: [Double]      // surface angle at each pixel
    private var amp: [Double]        // flute amplitude after the LOD fade
    private var lodFade: [Double]    // that fade on its own, 0 to 1
    private var occ: [Double]        // slot shadow at the strip edges
    private var diffuse: [Float]     // lighting vs. tilt
    private var specular: [Float]
    private var flute: [Double]      // one flute's slope, indexed by phase
    private var fluteAO: [Double]    // dirt and shadow down in the groove
    private var noise: [Double]
    private var encode: [UInt8]      // linear -> sRGB byte

    private let alphaLow: Double, alphaStep: Double
    private let phaseScale: Double   // rotation radians -> flute index
    private let tint: (Double, Double, Double)

    private static let shadeSteps = 1024
    private static let fluteSteps = 512
    private static let noiseSteps = 256
    private static let encodeSteps = 1024

    init(count: Int, vertical: Bool, style: ThumbWheelStyle, radius: Double) {
        self.count = max(8, count)
        self.vertical = vertical
        let n = self.count

        let arc = min(1.5, max(0.05, style.arc))
        if let pitch = style.groovePitchPoints, pitch.isFinite, pitch >= 1 {
            ribCount = max(4, Int((2 * .pi * radius / pitch).rounded()))
        } else {
            ribCount = max(4, style.ribs)
        }
        let ribs = ribCount
        highlightStrength = min(1, max(0, style.highlightStrength))
        let grooveFloor = min(1, max(0, style.grooveFloor))
        let sinArc = sin(arc)
        phaseScale = Double(ribs) / (2 * .pi)

        // Cylinder geometry. A pixel at normalised offset t sees the surface
        // point at angle asin(t * sin(arc)); that is the foreshortening, and
        // it is why the flutes crowd toward both edges.
        var th = [Double](repeating: 0, count: n)
        var am = [Double](repeating: 0, count: n)
        var lf = [Double](repeating: 0, count: n)
        var oc = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let t = (Double(i) + 0.5) / Double(n) * 2 - 1
            let s = t * sinArc
            let a = asin(min(1, max(-1, s)))
            th[i] = a
            let cosA = max(0.02, sqrt(max(0, 1 - s * s)))

            // Flute period in pixels here; fade the relief out before it aliases.
            let period = .pi * Double(n) * cosA / (Double(ribs) * sinArc)
            let fade = RibKernel.smoothstep(1.7, 3.4, period)
            lf[i] = fade
            am[i] = style.ribTilt * fade

            // The lip of the cutout shades the wheel where it dives back in.
            let e = abs(t)
            oc[i] = 1 - 0.72 * RibKernel.smoothstep(0.80, 1.0, e)
        }
        theta = th; amp = am; lodFade = lf; occ = oc

        // Lighting response, sampled over every tilt the surface can take.
        let reach = arc + style.ribTilt + 0.05
        alphaLow = -reach
        alphaStep = (2 * reach) / Double(RibKernel.shadeSteps - 1)
        let half = style.lightTilt / 2
        var dif = [Float](repeating: 0, count: RibKernel.shadeSteps)
        var spe = [Float](repeating: 0, count: RibKernel.shadeSteps)
        // Wrapped Lambert plus a weak bounce off the faceplate below, so the
        // terminator rolls off instead of drawing a line across the strip.
        let wrap = 0.34
        for i in 0..<RibKernel.shadeSteps {
            let a = alphaLow + Double(i) * alphaStep
            let key = max(0, (cos(a - style.lightTilt) + wrap) / (1 + wrap))
            let fill = max(0, (cos(a - 1.20) + 0.55) / 1.55)
            dif[i] = Float(pow(key, 2.0) * 0.78 + fill * fill * 0.22)
            let h = cos(a - half)
            spe[i] = h > 0 ? Float(pow(h, style.gloss)) : 0
        }
        diffuse = dif; specular = spe

        // One flute: a rounded groove, so its slope is a clean sine. Sharpened
        // a touch so the crest reads as machined rather than as a ripple.
        var fl = [Double](repeating: 0, count: RibKernel.fluteSteps)
        var fa = [Double](repeating: 0, count: RibKernel.fluteSteps)
        for i in 0..<RibKernel.fluteSteps {
            let p = Double(i) / Double(RibKernel.fluteSteps)
            // Broad flat crest with a narrow V cut between: a knurl, not a
            // ripple. q is 0 on the crest and 1 at the bottom of the groove.
            let q = abs(2 * p - 1)
            fl[i] = (p < 0.5 ? 1.0 : -1.0) * pow(q, 2.2)
            let h = 1 - q * q * q
            fa[i] = grooveFloor + (1 - grooveFloor) * h
        }
        flute = fl
        fluteAO = fa

        // Grain, indexed in flute space so it turns with the wheel.
        var no = [Double](repeating: 0, count: RibKernel.noiseSteps)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        for i in 0..<RibKernel.noiseSteps {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            no[i] = (Double((seed >> 33) & 0xFFFF) / 65535.0 - 0.5) * style.grain
        }
        noise = no

        var en = [UInt8](repeating: 0, count: RibKernel.encodeSteps)
        for i in 0..<RibKernel.encodeSteps {
            let v = Double(i) / Double(RibKernel.encodeSteps - 1)
            en[i] = UInt8(min(255, max(0, pow(v, 1 / 2.2) * 255 + 0.5)))
        }
        encode = en

        tint = (style.tint.r, style.tint.g, style.tint.b)
    }

    private static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// One frame. Two sub-samples per pixel keep the crowded edges clean.
    func render(rotation: Double) -> CGImage? {
        let n = count
        var bytes = [UInt8](repeating: 255, count: n * 4)
        let fSteps = Double(RibKernel.fluteSteps)
        let encTop = Double(RibKernel.encodeSteps - 1)
        let shadeTop = RibKernel.shadeSteps - 1
        let invStep = 1 / alphaStep

        bytes.withUnsafeMutableBufferPointer { out in
            theta.withUnsafeBufferPointer { th in
            amp.withUnsafeBufferPointer { am in
            lodFade.withUnsafeBufferPointer { lf in
            occ.withUnsafeBufferPointer { oc in
            flute.withUnsafeBufferPointer { fl in
            fluteAO.withUnsafeBufferPointer { fa in
            diffuse.withUnsafeBufferPointer { df in
            specular.withUnsafeBufferPointer { sp in
            noise.withUnsafeBufferPointer { nz in
            encode.withUnsafeBufferPointer { en in
                for i in 0..<n {
                    let t0 = th[i]
                    let a0 = am[i]
                    let lod = lf[i]
                    let ao = oc[i]
                    // Sub-sample offset, half a pixel in angle.
                    let d = (i + 1 < n ? th[i + 1] - t0 : t0 - th[i - 1]) * 0.25

                    var r = 0.0, g = 0.0, b = 0.0
                    for k in 0..<2 {
                        let ang = t0 + (k == 0 ? -d : d)
                        let u = (ang + rotation) * phaseScale
                        let frac = u - u.rounded(.down)
                        var fi = Int(frac * fSteps)
                        if fi >= RibKernel.fluteSteps { fi = RibKernel.fluteSteps - 1 }
                        let slope = fl[fi]
                        // Groove shadow fades out with the relief, or the
                        // crowded edges would go flat dark instead of fine.
                        let depth = 1 - (1 - fa[fi]) * lod

                        let alpha = ang + a0 * slope
                        var si = Int((alpha - alphaLow) * invStep + 0.5)
                        if si < 0 { si = 0 } else if si > shadeTop { si = shadeTop }

                        let grain = nz[Int(u * 23) & (RibKernel.noiseSteps - 1)]
                        let dif = Double(df[si]) * (1 + grain)
                        let spc = Double(sp[si]) * (1 - abs(grain) * 3)

                        let body = (0.05 + 0.86 * dif) * ao * depth
                        let hi = highlightStrength * spc * ao * depth
                        r += tint.0 * body + hi
                        g += tint.1 * body + hi * 0.99
                        b += tint.2 * body + hi * 0.96
                    }
                    r *= 0.5; g *= 0.5; b *= 0.5

                    let p = i * 4
                    out[p]     = en[Int(min(1, max(0, r)) * encTop)]
                    out[p + 1] = en[Int(min(1, max(0, g)) * encTop)]
                    out[p + 2] = en[Int(min(1, max(0, b)) * encTop)]
                    out[p + 3] = 255
                }
            }}}}}}}}}}
        }

        let w = vertical ? 1 : n
        let h = vertical ? n : 1
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}

// MARK: - Motor

/// Rotation, inertia, detents and the rib image. Driven by a display link so
/// the coast is integrated on real frame times rather than animated by proxy.
@MainActor
@Observable
final class ThumbWheelMotor {

    /// Radians. The single source of truth; the value is a window onto it.
    private(set) var raw: Double = 0
    private(set) var ribs: CGImage?

    var style: ThumbWheelStyle = .standard { didSet { if style != oldValue { rebuild() } } }
    var range: ClosedRange<Double> = 0...1
    var detents: Int = 0
    var vertical: Bool = true { didSet { if vertical != oldValue { rebuild() } } }

    /// Radius in points, set by the cutout length. Drag distance divided by it
    /// gives the rotation, which is what makes the surface track the finger.
    private(set) var radius: Double = 100
    /// Rotation that spans the whole value range.
    private(set) var span: Double = 2

    private var kernel: RibKernel?
    private var length: CGFloat = 0
    private var scale: CGFloat = 3
    private var drawn: Double = .infinity

    private var velocity: Double = 0        // radians per second
    private var settling = false

    /// Rubber band past either end, radians. Drawn only; the value stays clamped.
    private var stretch: Double = 0
    private var stretchVelocity: Double = 0
    private static let stretchGive = 0.5
    private static let stretchLimit = 0.35
    /// Bounce pushed in from outside (the list's own overscroll), radians.
    var overshoot: Double = 0 { didSet { if overshoot != oldValue { refresh() } } }
    /// What the ribs show: the value's rotation plus any bounce.
    private var shown: Double { raw + stretch + overshoot }
    private var link: CADisplayLink?
    private var proxy: LinkProxy?
    private var lastTick: CFTimeInterval = 0

    /// Recent (time, rotation) samples, for working out the throw at lift-off.
    /// SwiftUI's own drag velocity does not decay when the finger stops, so a
    /// drag that ends in a pause would otherwise fling.
    private var samples: [(t: CFTimeInterval, r: Double)] = []
    private static let velocityWindow: CFTimeInterval = 0.09

    private var haptic: UIImpactFeedbackGenerator?
    private var lastClick: CFTimeInterval = 0
    private var lastDetent: Int = 0

    /// Last value this motor pushed out, so the view can ignore its own echo.
    private(set) var published: Double = .nan
    /// Set when the value was pushed in from outside, so the view does not
    /// bounce it straight back to whoever pushed it.
    @ObservationIgnored var echo = false

    // MARK: Value mapping

    var value: Double {
        let lo = range.lowerBound, hi = range.upperBound
        guard hi > lo, span > 0 else { return lo }
        return lo + (warped / span) * (hi - lo)
    }

    /// Rotation with the detent notches folded in. Monotonic, so it never
    /// fights the finger; it only slows down between clicks and hurries
    /// through them, which is what a notched wheel feels like.
    private var warped: Double { Self.warp(raw, step: notch, k: Self.notchBite) }

    /// How hard the notches grab. 0 is a smooth wheel, 1 would stick.
    private static let notchBite = 0.42

    private var notch: Double { detents > 0 ? span / Double(detents) : 0 }

    private static func warp(_ r: Double, step: Double, k: Double) -> Double {
        guard step > 0 else { return r }
        return r - (step * k / (2 * .pi)) * sin(2 * .pi * r / step)
    }

    /// The inverse of `warp`. Newton converges in a few passes because the
    /// slope is 1 - k cos(...), which stays comfortably positive.
    private static func unwarp(_ w: Double, step: Double, k: Double) -> Double {
        guard step > 0 else { return w }
        var r = w
        for _ in 0..<5 {
            let phase = 2 * .pi * r / step
            let f = r - (step * k / (2 * .pi)) * sin(phase) - w
            let slope = 1 - k * cos(phase)
            guard abs(slope) > 1e-9 else { break }
            let next = r - f / slope
            if abs(next - r) < 1e-12 { r = next; break }
            r = next
        }
        return r
    }

    func setValue(_ v: Double) {
        let lo = range.lowerBound, hi = range.upperBound
        guard hi > lo else { return }
        let t = min(1, max(0, (v - lo) / (hi - lo)))
        let target = min(span, max(0, Self.unwarp(t * span, step: notch, k: Self.notchBite)))
        guard abs(raw - target) > 1e-12 else { return }
        echo = true
        raw = target
        velocity = 0
        settling = false
        refresh()
    }

    // MARK: Geometry

    func layout(length: CGFloat, scale: CGFloat) {
        let l = max(24, length), s = max(1, scale)
        guard l != self.length || s != self.scale else { return }
        self.length = l
        self.scale = s
        rebuild()
    }

    /// An arc of zero would give the wheel an infinite radius.
    private var safeArc: Double { min(1.5, max(0.05, style.arc)) }

    private func rebuild() {
        guard length > 0 else { return }
        // Geometry sets the rotation span, so hold the value still across it.
        let fraction = span > 0 ? raw / span : 0
        radius = Double(length / 2) / sin(safeArc)
        span = max(0.0001, Double(style.travel) / radius)
        raw = min(span, max(0, fraction * span))

        // Fixed-pitch grooves need the same sampling density on tall displays.
        let pixels = max(48, Int(length * scale))
        let n = style.groovePitchPoints == nil ? min(1400, pixels) : pixels
        kernel = RibKernel(count: n, vertical: vertical, style: style, radius: radius)
        drawn = .infinity
        refresh()
    }

    /// Redraw only once the pattern has moved far enough to show.
    private func refresh() {
        guard let kernel else { return }
        let quantum = (2 * .pi / Double(kernel.ribCount)) / 48
        guard abs(shown - drawn) > quantum || ribs == nil else { return }
        drawn = shown
        ribs = kernel.render(rotation: shown)
    }

    private func publish() {
        let v = value
        guard v != published else { return }
        published = v
    }

    // MARK: Dragging

    func begin() {
        stopLink()
        velocity = 0
        stretchVelocity = 0
        settling = false
        samples = [(CACurrentMediaTime(), raw)]
        haptic = UIImpactFeedbackGenerator(style: .light)
        haptic?.prepare()
        lastClick = 0
        lastDetent = detentIndex(raw)
    }

    /// `points` is finger travel along the axis, in the direction that
    /// increases the value.
    func drag(by points: CGFloat) {
        var d = Double(points) / radius
        // Pulling back from past the end unwinds the band first.
        if stretch != 0 && (d > 0) != (stretch > 0) {
            let take = d > 0 ? min(d, -stretch) : max(d, -stretch)
            stretch += take
            d -= take
        }
        let before = raw
        advance(to: raw + d, click: true)
        let rest = d - (raw - before)
        if rest != 0 {
            // Past the end: stiffer the further it goes.
            let give = Self.stretchGive * max(0, 1 - abs(stretch) / Self.stretchLimit)
            stretch = max(-Self.stretchLimit, min(Self.stretchLimit, stretch + rest * give))
        }
        let now = CACurrentMediaTime()
        samples.append((now, raw))
        while samples.count > 2, let first = samples.first,
              now - first.t > Self.velocityWindow * 2 { samples.removeFirst() }
        refresh()
        publish()
    }

    /// Throw the wheel using the speed it was actually moving at lift-off,
    /// measured over the last ninety milliseconds. A finger that came to rest
    /// before lifting leaves no throw at all, which is the whole point.
    func release() {
        let now = CACurrentMediaTime()
        var v = 0.0
        if let last = samples.last, now - last.t < Self.velocityWindow,
           let old = samples.first(where: { now - $0.t <= Self.velocityWindow }),
           last.t - old.t > 0.004 {
            v = (last.r - old.r) / (last.t - old.t)
        }
        samples.removeAll()
        velocity = v
        // A gentle lift should not launch it.
        if abs(velocity) < 0.25 { velocity = 0 }
        if velocity == 0 && detents == 0 && stretch == 0 {
            haptic = nil
            publish()
            return
        }
        settling = false
        startLink()
    }

    func cancel() {
        haptic = nil
        stopLink()
        if stretch != 0 || stretchVelocity != 0 {
            stretch = 0
            stretchVelocity = 0
            drawn = .infinity
            refresh()
        }
    }

    /// Trackpad or mouse wheel: no fling, but the notches still click.
    func scroll(by points: CGFloat) {
        if haptic == nil {
            haptic = UIImpactFeedbackGenerator(style: .light)
            haptic?.prepare()
            lastDetent = detentIndex(raw)
        }
        stopLink()
        velocity = 0
        advance(to: raw + Double(points) / radius, click: true)
        refresh()
        publish()
        if detents > 0 { settling = false; startLink() }
    }

    // MARK: Steps

    /// One detent, or a twentieth of the range when there are none.
    var step: Double { detents > 0 ? span / Double(detents) : span / 20 }

    func nudge(_ direction: Double) {
        stopLink()
        velocity = 0
        let target = detents > 0
            ? (raw / step).rounded(direction > 0 ? .down : .up) * step + direction * step
            : raw + direction * step
        advance(to: target, click: true)
        refresh()
        publish()
    }

    // MARK: Integration

    private func advance(to next: Double, click: Bool) {
        let before = raw
        raw = min(span, max(0, next))
        if raw != before && click { fireClicks(from: before) }
    }

    private func detentIndex(_ r: Double) -> Int {
        guard detents > 0 else { return 0 }
        return Int((r / (span / Double(detents))).rounded())
    }

    private func fireClicks(from previous: Double) {
        guard detents > 0 else { return }
        let now = detentIndex(raw)
        guard now != lastDetent else { return }
        lastDetent = now
        let t = CACurrentMediaTime()
        // Never more than twenty a second, however fast it is spinning.
        guard t - lastClick > 0.05 else { return }
        lastClick = t
        if haptic == nil {
            haptic = UIImpactFeedbackGenerator(style: .light)
            haptic?.prepare()
        }
        let bite = min(1, 0.45 + abs(velocity) * 0.2)
        haptic?.impactOccurred(intensity: bite)
        haptic?.prepare()
    }

    private func startLink() {
        guard link == nil else { return }
        lastTick = CACurrentMediaTime()
        let p = LinkProxy()
        p.tick = { [weak self] l in
            guard let self else { l.invalidate(); return }
            self.tick(l)
        }
        let l = CADisplayLink(target: p, selector: #selector(LinkProxy.step(_:)))
        // Needs CADisableMinimumFrameDurationOnPhone in Info.plist for the
        // full 120 on ProMotion; without it the coast runs at 60.
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        proxy = p
        link = l
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        proxy = nil
    }

    private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = min(1.0 / 30, max(0.0001, now - lastTick))
        lastTick = now

        if detents > 0 {
            let s = step
            // Capture once it is crawling, then a slightly underdamped spring
            // drops it into the notch with a click of overshoot.
            if !settling && abs(velocity) < s * 3.2 { settling = true }
            if settling {
                let target = (raw / s).rounded() * s
                let dx = raw - target
                let w = 26.0, zeta = 0.62
                velocity += (-w * w * dx - 2 * zeta * w * velocity) * dt
                advance(to: raw + velocity * dt, click: true)
                if abs(raw - target) < 0.0006 && abs(velocity) < 0.02 {
                    advance(to: target, click: true)
                    velocity = 0
                    if stretch == 0 && stretchVelocity == 0 {
                        finish()
                        return
                    }
                }
            } else {
                coast(dt)
            }
        } else {
            coast(dt)
        }

        // A coast that hits the end runs on into the band, then springs back.
        if (raw <= 0 && velocity < 0) || (raw >= span && velocity > 0) {
            stretchVelocity += velocity * 0.6
            velocity = 0
        } else if raw <= 0 || raw >= span {
            velocity = 0
        }
        springStretch(dt)
        refresh()
        publish()

        if !settling && abs(velocity) < 0.02 && stretch == 0 && stretchVelocity == 0 { finish() }
    }

    /// Critically damped: out and back once, no wobble.
    private func springStretch(_ dt: Double) {
        guard stretch != 0 || stretchVelocity != 0 else { return }
        let w = 17.0
        stretchVelocity += (-w * w * stretch - 2 * w * stretchVelocity) * dt
        stretch = max(-Self.stretchLimit, min(Self.stretchLimit, stretch + stretchVelocity * dt))
        if abs(stretch) < 0.0005 && abs(stretchVelocity) < 0.01 {
            stretch = 0
            stretchVelocity = 0
        }
    }

    private func coast(_ dt: Double) {
        // Exponential drag; the 2.6 time constant lands a hard flick in about
        // a second and a half, close to a list's own deceleration.
        velocity *= exp(-2.6 * dt)
        advance(to: raw + velocity * dt, click: true)
    }

    private func finish() {
        stopLink()
        haptic = nil
        drawn = .infinity   // land exactly, not on the last spring frame
        refresh()
        publish()
    }

    /// The display link is owned by the run loop, not by the motor, so the
    /// tick is what notices the motor has gone and pulls the plug.
    @MainActor
    private final class LinkProxy: NSObject {
        var tick: ((CADisplayLink) -> Void)?
        @objc func step(_ l: CADisplayLink) { tick?(l) }
    }
}

// MARK: - The wheel

/// A ribbed wheel sunk into a slot in the faceplate, of which only a strip
/// shows. Drag it and it turns; flick it and it coasts.
struct ThumbWheel: View {

    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let axis: Axis
    private let detents: Int
    private let onChanged: ((Double) -> Void)?
    private let style: ThumbWheelStyle
    private let label: String
    /// Points of surface travel past the end, from an outside overscroll.
    private let bounce: CGFloat

    @State private var motor = ThumbWheelMotor()
    @State private var lastDrag: CGFloat = 0
    @State private var dragging = false
    @FocusState private var focused: Bool
    @Environment(\.displayScale) private var displayScale

    init(value: Binding<Double>,
         in range: ClosedRange<Double> = 0...1,
         axis: Axis = .vertical,
         detents: Int = 0,
         onChanged: ((Double) -> Void)? = nil) {
        self.init(value: value, in: range, axis: axis, detents: detents,
                  label: "Wheel", style: .standard, onChanged: onChanged)
    }

    init(value: Binding<Double>,
         in range: ClosedRange<Double> = 0...1,
         axis: Axis = .vertical,
         detents: Int = 0,
         label: String,
         style: ThumbWheelStyle = .standard,
         bounce: CGFloat = 0,
         onChanged: ((Double) -> Void)? = nil) {
        _value = value
        self.range = range
        self.axis = axis
        self.detents = detents
        self.label = label
        self.style = style
        self.bounce = bounce
        self.onChanged = onChanged
    }

    /// Nonisolated: `onGeometryChange`'s transform runs off the main actor.
    nonisolated private var vertical: Bool { axis == .vertical }

    var body: some View {
        strip
            .frame(width: vertical ? style.breadth : nil,
                   height: vertical ? nil : style.breadth)
            .contentShape(Rectangle())
            .gesture(drag)
            .background(IndirectScroll { d in
                motor.scroll(by: vertical ? -d.height : d.width)
            })
            .focusable()
            .focused($focused)
            .onKeyPress(.upArrow) { motor.nudge(vertical ? 1 : -1); return .handled }
            .onKeyPress(.downArrow) { motor.nudge(vertical ? -1 : 1); return .handled }
            .onKeyPress(.leftArrow) { motor.nudge(-1); return .handled }
            .onKeyPress(.rightArrow) { motor.nudge(1); return .handled }
            .onGeometryChange(for: CGFloat.self) { vertical ? $0.size.height : $0.size.width } action: {
                motor.layout(length: $0, scale: displayScale)
            }
            .onAppear(perform: configure)
            .onChange(of: style) { _, s in motor.style = s }
            .onChange(of: detents) { _, d in motor.detents = d }
            .onChange(of: bounce) { _, b in motor.overshoot = Double(b) / motor.radius }
            .onChange(of: range) { _, r in
                motor.range = r
                motor.setValue(value)
            }
            .onChange(of: value) { _, v in
                guard v != motor.published else { return }
                motor.setValue(v)
            }
            .onChange(of: motor.value) { _, v in
                if value != v { value = v }
                // A value pushed in from outside is not news to whoever pushed it.
                if motor.echo { motor.echo = false } else { onChanged?(v) }
            }
            .onDisappear {
                motor.cancel()
                dragging = false
                lastDrag = 0
            }
            // A slider is what this is, to anyone who cannot see it: VoiceOver
            // gets real Increment and Decrement, one detent at a time, and so
            // do Switch Control and Full Keyboard Access.
            .accessibilityRepresentation {
                Slider(value: $value, in: range, step: accessibilityStep) { Text(label) }
                    .accessibilityValue(readout)
            }
    }

    /// One detent, or a twentieth of the range when there are none.
    private var accessibilityStep: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 1 }
        return detents > 0 ? span / Double(detents) : span / 20
    }

    private func configure() {
        motor.style = style
        motor.range = range
        motor.detents = detents
        motor.vertical = vertical
        motor.setValue(value)
    }

    private var readout: String {
        let lo = range.lowerBound, hi = range.upperBound
        guard hi > lo else { return "\(value)" }
        if detents > 0 {
            let i = Int(((value - lo) / (hi - lo) * Double(detents)).rounded())
            return "\(i) of \(detents)"
        }
        return "\(Int(((value - lo) / (hi - lo) * 100).rounded())) percent"
    }

    // MARK: Drawing

    private var slot: RoundedRectangle { RoundedRectangle(cornerRadius: style.corner, style: .continuous) }

    private var strip: some View {
        ZStack {
            chassis
            ribImage
                .clipShape(slot)
                .overlay(cheeks.clipShape(slot))
                .overlay(slotShadow.clipShape(slot))
            slot.strokeBorder(.black.opacity(0.85), lineWidth: 1)
                .blendMode(.multiply)
            lip
        }
        .compositingGroup()
        .shadow(color: .black.opacity(dragging ? 0.5 : 0.35), radius: 1.5, y: 1)
    }

    /// Dark metal around the cutout, so the wheel sits in something.
    private var chassis: some View {
        slot.fill(
            LinearGradient(colors: [style.chassis.color.opacity(0.0),
                                    style.chassis.color],
                           startPoint: .top, endPoint: .bottom))
        .background(Color.black.opacity(0.9).clipShape(slot))
    }

    @ViewBuilder
    private var ribImage: some View {
        if let cg = motor.ribs {
            Image(decorative: cg, scale: 1)
                .resizable()
                .interpolation(.low)
                .antialiased(false)
        } else {
            Color(style.tint.color)
        }
    }

    /// Along the flutes the wheel's cheeks fall away from the light.
    private var cheeks: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.30), location: 0),
            .init(color: .black.opacity(0.03), location: 0.16),
            .init(color: .clear, location: 0.5),
            .init(color: .black.opacity(0.05), location: 0.85),
            .init(color: .black.opacity(0.33), location: 1)
        ], startPoint: vertical ? .leading : .top, endPoint: vertical ? .trailing : .bottom)
        .blendMode(.multiply)
    }

    /// The chassis lip: shadow where the wheel goes in at the top, a wiped
    /// highlight on the far wall at the bottom.
    private var slotShadow: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.55), location: 0),
                .init(color: .clear, location: 0.10)
            ], startPoint: vertical ? .top : .leading, endPoint: vertical ? .bottom : .trailing)
            .blendMode(.multiply)

            LinearGradient(stops: [
                .init(color: .clear, location: 0.89),
                .init(color: .black.opacity(0.55), location: 1)
            ], startPoint: vertical ? .top : .leading, endPoint: vertical ? .bottom : .trailing)
            .blendMode(.multiply)

            LinearGradient(stops: [
                .init(color: .clear, location: 0.90),
                .init(color: .white.opacity(0.20), location: 0.955),
                .init(color: .clear, location: 1)
            ], startPoint: vertical ? .top : .leading, endPoint: vertical ? .bottom : .trailing)
            .blendMode(.screen)
        }
    }

    /// Bevel on the faceplate around the cutout.
    private var lip: some View {
        slot
            .inset(by: -1)
            .strokeBorder(
                LinearGradient(colors: [.white.opacity(0.22), .clear, .white.opacity(0.10)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 1)
    }

    // MARK: Gesture

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                if !dragging {
                    dragging = true
                    lastDrag = 0
                    motor.begin()
                }
                let now = vertical ? -g.translation.height : g.translation.width
                motor.drag(by: now - lastDrag)
                lastDrag = now
            }
            .onEnded { _ in
                dragging = false
                lastDrag = 0
                motor.release()
            }
    }
}

// MARK: - Indirect scroll

/// Two-finger trackpad and mouse-wheel scrolling. The recogniser is attached
/// to an ancestor so it sees indirect events aimed at the wheel, and it
/// refuses direct touches so the drag gesture keeps them.
private struct IndirectScroll: UIViewRepresentable {
    var onScroll: (CGSize) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScroll: onScroll) }

    func makeUIView(context: Context) -> UIView {
        let v = HostView()
        v.isUserInteractionEnabled = false
        v.attach = { [weak coordinator = context.coordinator] host in
            guard let coordinator, coordinator.pan == nil else { return }
            let pan = UIPanGestureRecognizer(target: coordinator,
                                             action: #selector(Coordinator.handle(_:)))
            pan.allowedScrollTypesMask = .all
            pan.delegate = coordinator
            coordinator.host = host
            (host.superview ?? host).addGestureRecognizer(pan)
            coordinator.pan = pan
        }
        return v
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.onScroll = onScroll
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        if let pan = coordinator.pan { pan.view?.removeGestureRecognizer(pan) }
        coordinator.pan = nil
        coordinator.host = nil
    }

    final class HostView: UIView {
        var attach: ((UIView) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { attach?(self) }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onScroll: (CGSize) -> Void
        var pan: UIPanGestureRecognizer?
        weak var host: UIView?
        private var last: CGPoint = .zero

        init(onScroll: @escaping (CGSize) -> Void) { self.onScroll = onScroll }

        @objc func handle(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            switch g.state {
            case .began: last = t
            case .changed:
                onScroll(CGSize(width: t.x - last.x, height: t.y - last.y))
                last = t
            default: last = .zero
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { false }

        /// The recogniser lives on an ancestor so it can see indirect events,
        /// so it has to turn away anything aimed outside the wheel itself.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let host, let parent = host.superview else { return false }
            return host.frame.contains(g.location(in: parent))
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

// MARK: - Wheel scroller

/// Shared state between the two sides of a `WheelScroller`. Deliberately not
/// nested in the generic: a `@State` of a `Content`-parameterised type drags
/// that conformance into main-actor contexts that cannot accept an isolated one.
@Observable
@MainActor
private final class ScrollLink {
    var progress: Double = 0
    /// List overscroll in points, negative past the top.
    var bounce: CGFloat = 0
    var reach: CGFloat = 0
    var inset: CGFloat = 0
    /// Not view state: nothing draws from it.
    @ObservationIgnored var pushedAt: CFTimeInterval = 0
    /// Observed, deliberately. `.scrollPosition` only acts on a value it
    /// is handed again, so a push that nothing observes is a push that
    /// never happens.
    var position = ScrollPosition()

    var positionBinding: Binding<ScrollPosition> {
        Binding { self.position } set: { self.position = $0 }
    }
}

/// A list with a thumb wheel beside it. Turning the wheel scrolls the list,
/// scrolling the list turns the wheel.
struct WheelScroller<Content: View>: View {

    private let axis: Axis
    private let detents: Int
    private let label: String
    private let spacing: CGFloat
    private let style: ThumbWheelStyle
    private let content: () -> Content

    @State private var link = ScrollLink()

    init(axis: Axis = .vertical,
         detents: Int = 0,
         label: String = "List position",
         spacing: CGFloat = 10,
         style: ThumbWheelStyle = .standard,
         @ViewBuilder content: @escaping () -> Content) {
        self.axis = axis
        self.detents = detents
        self.label = label
        self.spacing = spacing
        self.style = style
        self.content = content
    }

    private var vertical: Bool { axis == .vertical }

    var body: some View {
        // This body reads nothing on `link`. The two sides each read only what
        // they need, so a turn redraws the wheel and a push redraws the list.
        Group {
            if vertical {
                HStack(spacing: spacing) { list; wheel }
            } else {
                VStack(spacing: spacing) { list; wheel }
            }
        }
    }

    private var list: some View {
        ListSide(link: link, vertical: vertical, metrics: metrics, content: content)
    }

    private var wheel: some View {
        WheelSide(link: link, axis: axis, detents: detents, label: label, base: style)
    }

    /// The list, on its own, so a push from the wheel redraws it and not the
    /// wheel. It has to READ `link.position`, or the scroll never happens.
    private struct ListSide: View {
        let link: ScrollLink
        let vertical: Bool
        let metrics: (ScrollGeometry) -> Metrics
        let content: () -> Content

        var body: some View {
            ScrollView(vertical ? .vertical : .horizontal) { content() }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.always)
                .scrollPosition(link.positionBinding)
                .onScrollGeometryChange(for: Metrics.self, of: metrics) { _, m in
                    link.reach = m.reach
                    link.inset = m.inset
                    // The wheel rides the list's rubber band past either end.
                    let over = m.offset < 0 ? m.offset : max(0, m.offset - m.reach)
                    if over != link.bounce { link.bounce = over }
                    // Ignore the geometry our own push just caused.
                    guard CACurrentMediaTime() - link.pushedAt > 0.12 else { return }
                    let p = m.reach > 0 ? Double(m.offset / m.reach) : 0
                    if abs(p - link.progress) > 0.0005 { link.progress = min(1, max(0, p)) }
                }
        }
    }

    /// The wheel, on its own, so only it redraws while it turns.
    private struct WheelSide: View {
        let link: ScrollLink
        let axis: Axis
        let detents: Int
        let label: String
        let base: ThumbWheelStyle

        var body: some View {
            ThumbWheel(value: Binding { link.progress } set: { link.progress = $0 },
                       in: 0...1, axis: axis, detents: detents,
                       label: label, style: style,
                       bounce: link.bounce * Self.bounceGain) { p in
                // Nothing to scroll: keep the wheel where the list can follow.
                guard link.reach > 0 else { return }
                link.pushedAt = CACurrentMediaTime()
                let target = CGFloat(p) * link.reach - link.inset
                if axis == .vertical { link.position.scrollTo(y: target) }
                else { link.position.scrollTo(x: target) }
            }
            .disabled(link.reach <= 0)
        }

        /// Wheel surface travel per point of list overscroll.
        private static var bounceGain: CGFloat { 0.6 }

        /// Long lists need a lower gain, or the wheel spins for a week.
        private var style: ThumbWheelStyle {
            var s = base
            s.travel = min(1600, max(160, link.reach / 2.5))
            return s
        }
    }

    private func metrics(_ g: ScrollGeometry) -> Metrics {
        if vertical {
            let inset = g.contentInsets.top
            let reach = max(0, g.contentSize.height + inset + g.contentInsets.bottom - g.containerSize.height)
            return Metrics(offset: g.contentOffset.y + inset, reach: reach, inset: inset)
        } else {
            let inset = g.contentInsets.leading
            let reach = max(0, g.contentSize.width + inset + g.contentInsets.trailing - g.containerSize.width)
            return Metrics(offset: g.contentOffset.x + inset, reach: reach, inset: inset)
        }
    }

    private struct Metrics: Equatable {
        var offset: CGFloat
        var reach: CGFloat
        var inset: CGFloat
    }
}
