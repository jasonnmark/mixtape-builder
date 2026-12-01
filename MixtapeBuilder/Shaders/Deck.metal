#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// Procedural deck surfaces. One [[stitchable]] colorEffect entry point per
// SurfaceSpec.Kind; everything above the entry points is shared.
//
// Argument packing (identical for every entry point):
//   bounds = .boundingRect          (origin.xy, size.zw) in points
//   tint   = (r, g, b, a)
//   a      = (roughness, grain, anisotropy, scratches)
//   b      = (dirt, bevel, corner, lightAngle)
//   c      = (gloss, pressed, pressOffset.x, pressOffset.y)
//
// Everything structural - rim, socket, lip, bezel, grain, scratches, grime -
// is measured in POINTS, so a view that grows does not restretch its texture.
// The sheen band and the vignette are the deliberate exceptions; see `sheenAxis`.

// MARK: - Noise

// Wrap the lattice before hashing. float32 fract() of ~7e5 has 16 levels.
inline float2 wrapCell(float2 i) {
    return i - 512.0 * floor(i * (1.0 / 512.0));
}

inline float hash21(float2 p) {
    float h = dot(wrapCell(p), float2(127.1, 311.7));
    return fract(sin(h) * 43758.5453123);
}

inline float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Three octaves. A fourth quantizes into a staircase in float32.
inline float fbm3(float2 p) {
    float s = vnoise(p) * 0.5;
    s += vnoise(p * 2.03 + 17.3) * 0.3;
    s += vnoise(p * 4.11 + 41.7) * 0.2;
    return s;
}

// Fade an octave whose cells are finer than a device pixel. Without this the
// finest octave is sub-pixel at 3x, which is not texture but fixed-pattern
// aliasing, and it would look different at 2x.
inline float octaveFade(float cellPoints, float px) {
    return smoothstep(0.55, 1.35, cellPoints / max(px, 1e-4));
}

// Grain height, smeared by `aniso` along x. aniso 1 is isotropic.
// `px` is points per device pixel, from fwidth.
inline float grainH(float2 p, float freq, float aniso, float px) {
    float a = max(aniso, 0.35);
    float2 q = float2(p.x * freq / a, p.y * freq);
    float cell = 1.0 / max(freq, 1e-4);
    float h  = vnoise(q) * 0.55 * octaveFade(cell, px);
    h += vnoise(q * float2(1.9, 2.4) + 9.1) * 0.30 * octaveFade(cell / 2.4, px);
    h += vnoise(q * float2(3.7, 5.3) + 23.7) * 0.15 * octaveFade(cell / 5.3, px);
    return h;
}

// Pebbled / vinyl-wrap height: isotropic domes with dark pits between them.
inline float pebbleH(float2 p, float freq, float aniso, float px) {
    float a = max(aniso, 0.35);
    float2 q = float2(p.x * freq / a, p.y * freq);
    float cell = 1.0 / max(freq, 1e-4);
    float h  = vnoise(q) * 0.5 * octaveFade(cell, px);
    h += vnoise(q * 2.1 + 5.5) * 0.3 * octaveFade(cell / 2.1, px);
    h += vnoise(q * 4.3 + 19.1) * 0.2 * octaveFade(cell / 4.3, px);
    return h * h * (3.0 - 2.0 * h);
}

// Sparse hairlines running along the brush axis. One explicit groove per
// occupied row: a dark core with a bright lip on one side, which is what makes
// a scratch read at half a point wide. Thresholding noise does not work here,
// because value noise almost never reaches a threshold tight enough to give a
// line that thin. Width is floored at one device pixel so it never aliases out.
inline float scratchH(float2 p, float aniso, float seed, float px) {
    float a = clamp(aniso, 1.0, 40.0);
    float2 q = float2(p.x / (a * 4.0), p.y * 0.55) + seed;   // rows are ~1.8pt
    float w = max(0.15, px * 0.55);                          // >= 1 device pixel
    float row = floor(q.y);
    float present = step(hash21(float2(row, seed)), 0.45);   // ~1 row in 2
    float centre  = row + 0.2 + hash21(float2(row, seed + 3.0)) * 0.6;
    float pol     = hash21(float2(row, seed + 7.0)) > 0.5 ? 1.0 : -1.0;
    float dy      = q.y - centre;
    float core    = 1.0 - smoothstep(0.0, w, abs(dy));
    float lip     = 1.0 - smoothstep(0.0, w * 0.87, abs(dy + w * 1.13 * pol));
    // Break the scratch up along its length so it is not a ruled line.
    float along = smoothstep(0.15, 0.62, vnoise(float2(q.x * 7.0, row * 3.1)));
    return (lip * 0.7 - core) * pol * along * present;
}

// Blotchy grime. Fixed at ~26pt cells, NOT relative to the frame: a plate that
// grows as its text wraps must reveal more grime, not rescale the grime it has.
inline float dirtH(float2 p) {
    return fbm3(p * (1.0 / 26.0) + 4.2);
}

// MARK: - Form

inline float sdRoundRect(float2 p, float2 b, float r) {
    r = clamp(r, 0.0, min(b.x, b.y));
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// Smooth outward direction. The true SDF gradient is piecewise constant and
// flips across the medial axis, so any wide directional band built on it
// creases diagonally corner to corner. Cubing a per-axis normalised position
// is continuous everywhere and still reads flat along a straight edge.
inline float2 smoothOut(float2 rel, float2 half_) {
    float2 v = rel / max(half_, float2(1e-3));
    float2 w = v * v * v;
    float l = length(w);
    return l > 1e-5 ? w / l : float2(0.0, -1.0);
}

// MARK: - Light

// Unit vector pointing at the light. lightAngle is the direction the light
// travels, 0 to the right and 90 downwards, so the source sits opposite.
inline float3 towardLight(float deg) {
    float r = deg * (M_PI_F / 180.0);
    return normalize(float3(-cos(r), -sin(r), 0.82));
}

// gloss -> (specular exponent, specular weight). The exponent is held in
// 9...16: past ~20 the lobe is narrower than a pixel and only clips to white.
// The weight stays small because pow(dot, 12) has a slope of ~3.8 near the
// flat normal: a weight of 1.0 turns a +-0.05 wobble in the normal into a
// +-0.19 swing in output and clips the panel to white. Gloss does most of its
// visible work through the sheen band instead.
inline float2 glossTerms(float gloss) {
    float t = saturate(gloss / 24.0);
    return float2(mix(9.0, 16.0, t), mix(0.02, 0.30, t));
}

// Diffuse relief, centred on 1.0 for an untilted facet so the tint survives
// whatever the light angle. Clamped Lambert biases the mean upwards; this
// does not.
inline float relief(float3 n, float3 L, float gain) {
    return 1.0 + (dot(n, L) - L.z) * gain;
}

// Specular, also centred on zero for an untilted facet, so `gloss` controls
// how hard the texture sparkles rather than how white the whole panel is.
inline float sparkle(float3 n, float3 L, float2 gl) {
    float3 H = normalize(L + float3(0.0, 0.0, 1.0));
    float flat_ = pow(saturate(H.z), gl.x);
    return (pow(saturate(dot(n, H)), gl.x) - flat_) * gl.y * 1.8;
}

inline float3 normalFromGrad(float2 grad, float depth) {
    // 3.0 is the ceiling: past it the normal swings through the diffuse peak
    // and a graded bevel turns into a bright-dim-bright doubled outline.
    return normalize(float3(-grad * depth * 3.0, 1.0));
}

// Position along the sheen band, swept by lightAngle.
//
// DELIBERATELY frame-relative, unlike every structural feature above. A sheen
// is the room reflected in the object, so it belongs to the object: one broad
// sweep across a faceplate, one small highlight on a key. Anchoring it to a
// fixed point grid would give a 40pt key a flat wash and a 320pt plate three
// repeating bars, which is not how hardware looks.
//
// It is normalised by WIDTH only. The plates that grow at runtime grow
// vertically as their text wraps, and width-anchoring keeps the highlight
// still while the user types. The same applies to the vignette.
inline float sheenAxis(float2 rel, float2 size, float3 L) {
    return dot(rel, L.xy) / max(size.x, 1.0);
}

// MARK: - Params

struct SP {
    float2 size;
    float3 tint;
    float alpha;
    float rough, grain, aniso, scratch, dirt, bevel, corner, angle, gloss;
    float pressed;
    float2 pressOff;
};

inline SP unpack(float4 bounds, float4 tint, float4 a, float4 b, float4 c) {
    SP s;
    s.size    = max(bounds.zw, float2(1.0));
    s.tint    = tint.rgb;
    s.alpha   = tint.a;
    s.rough   = a.x;
    s.grain   = max(a.y, 1.0);
    s.aniso   = max(a.z, 0.35);
    s.scratch = a.w;
    s.dirt    = b.x;
    s.bevel   = max(b.y, 0.5);
    s.corner  = max(b.z, 0.0);
    s.angle   = b.w;
    s.gloss   = c.x;
    s.pressed = c.y;
    s.pressOff = c.zw;
    return s;
}

// Premultiplied output, which is what a colorEffect layer expects.
inline half4 emit(float3 rgb, float a) {
    rgb = clamp(rgb, 0.0, 1.0);
    a = saturate(a);
    return half4(half3(rgb * a), half(a));
}

// Corner coverage, antialiased in device pixels via fwidth.
inline float coverage(float d) {
    float w = max(fwidth(d), 1e-4);
    return saturate(0.5 - d / w);
}

// Base grain frequency, capped so the coarsest octave never drops below about
// one device pixel. Past that cap `grain` cannot add detail, only aliasing.
inline float grainFreq(float grain, float divisor, float px) {
    return min(grain / divisor, 0.85 / max(px, 1e-4));
}

// Perimeter lip shared by the flat panels: a rolled edge lit by lightAngle
// plus a touch of contact darkening, so `bevel` widens a visible band. The
// band is capped at 45% of the half-size, because past the medial axis there
// is no longer an "outward" to light.
inline float panelLip(float d, float2 rel, float2 half_, float3 L,
                      float bevel, float strength) {
    float b = min(bevel, min(half_.x, half_.y) * 0.45);
    float t = saturate(-d / b);
    float band = 1.0 - t;
    float facing = dot(-smoothOut(rel, half_), L.xy);
    return 1.0 + facing * band * strength - band * band * strength * 0.5;
}

// MARK: - lightMetal : brushed aluminium faceplate

[[stitchable]] half4 surfaceLightMetal(float2 pos, half4 color,
                                       float4 bounds, float4 tint,
                                       float4 a, float4 b, float4 c) {
    SP s = unpack(bounds, tint, a, b, c);
    float2 p = pos - bounds.xy;
    float2 ctr = s.size * 0.5;
    float3 L = towardLight(s.angle);
    float px = max(fwidth(p.y), 1e-4);

    float freq = grainFreq(s.grain, 15.0, px);
    float depth = 0.05 + s.rough * 0.28;

    // Anisotropic grain -> height gradient -> normal.
    float h0 = grainH(p, freq, s.aniso, px);
    float hx = grainH(p + float2(0.75, 0.0), freq, s.aniso, px);
    float hy = grainH(p + float2(0.0, 0.75), freq, s.aniso, px);
    float2 grad = float2(hx - h0, hy - h0) / 0.75;
    float3 n = normalFromGrad(grad, depth);

    float2 gl = glossTerms(s.gloss);
    float glossT = saturate(s.gloss / 24.0);
    float lum = relief(n, L, 1.0);
    float spec = sparkle(n, L, gl) * 0.55;

    // Broad sheen, square to the light. Gloss narrows and brightens it.
    float2 rel = p - ctr;
    float band = sheenAxis(rel, s.size, L) * (2.0 + glossT * 4.0);
    // The 0.55 offset is the mean of exp(-band^2) across a panel, so the
    // sheen redistributes brightness instead of adding it.
    lum *= 1.0 + (exp(-band * band) - 0.55) * (0.07 + glossT * 0.34);

    // Hairline scratches, two passes at different densities. Amplitude is
    // high because the brush grain is competing with them.
    float sc = scratchH(p, s.aniso, 3.1, px)
             + scratchH(p * 1.9 + 61.0, s.aniso * 0.5, 11.7, px) * 0.7;
    lum += sc * s.scratch * 0.42;

    // Grime.
    float dg = dirtH(p);
    lum *= 1.0 - s.dirt * smoothstep(0.32, 0.9, dg) * 0.5;
    lum += s.dirt * smoothstep(0.62, 0.18, dg) * 0.04;

    float d = sdRoundRect(p - ctr, ctr, s.corner);
    lum *= panelLip(d, rel, ctr, L, s.bevel, 0.50);

    float3 rgb = s.tint * lum + spec;
    return emit(rgb, coverage(d) * s.alpha);
}

// MARK: - darkMetal : pebbled / vinyl-wrapped chassis

[[stitchable]] half4 surfaceDarkMetal(float2 pos, half4 color,
                                      float4 bounds, float4 tint,
                                      float4 a, float4 b, float4 c) {
    SP s = unpack(bounds, tint, a, b, c);
    float2 p = pos - bounds.xy;
    float2 ctr = s.size * 0.5;
    float3 L = towardLight(s.angle);
    float px = max(fwidth(p.y), 1e-4);

    float freq = grainFreq(s.grain, 26.0, px);
    float depth = 0.10 + s.rough * 0.50;

    float h0 = pebbleH(p, freq, s.aniso, px);
    float hx = pebbleH(p + float2(0.8, 0.0), freq, s.aniso, px);
    float hy = pebbleH(p + float2(0.0, 0.8), freq, s.aniso, px);
    float2 grad = float2(hx - h0, hy - h0) / 0.8;
    float3 n = normalFromGrad(grad, depth);

    float2 gl = glossTerms(s.gloss);
    // Gentler than it looks it should be: the tint is already near black, so
    // a large gain only crushes the pits to pure black.
    float lum = relief(n, L, 1.15);
    lum *= 1.0 - (1.0 - h0) * (0.03 + s.rough * 0.13);
    lum += 0.05;
    float spec = sparkle(n, L, gl) * 0.45;

    float dg = dirtH(p);
    float sc = scratchH(p * 0.5, max(s.aniso, 2.0) * 3.0, 19.3, px);

    // On a tint this dark a multiplicative scuff or smear is invisible, so
    // both are added in absolute terms: scuffs and dust are LIGHTER than the
    // vinyl, which is also what they look like in life.
    float3 add = float3(0.0);
    add += max(sc, 0.0) * s.scratch * 0.20;                    // scuffed sheen
    add += smoothstep(0.35, 0.92, dg) * s.dirt * 0.16;         // settled dust
    lum *= 1.0 - s.dirt * smoothstep(0.30, 0.88, dg) * 0.18;   // and it dulls

    float d = sdRoundRect(p - ctr, ctr, s.corner);
    lum *= panelLip(d, p - ctr, ctr, L, s.bevel, 0.45);

    float3 rgb = s.tint * lum + spec + add;
    return emit(rgb, coverage(d) * s.alpha);
}

// MARK: - key : moulded plastic key with a bevelled rim

[[stitchable]] half4 surfaceKey(float2 pos, half4 color,
                                float4 bounds, float4 tint,
                                float4 a, float4 b, float4 c) {
    SP s = unpack(bounds, tint, a, b, c);
    float2 p = pos - bounds.xy;
    float2 ctr = s.size * 0.5;
    float3 L = towardLight(s.angle);
    float px = max(fwidth(p.y), 1e-4);
    bool down = s.pressed > 0.5;

    float shortSide = min(s.size.x, s.size.y);

    // Travel scales with the key, so a 2pt throw on a 20pt key is not a
    // proportionally enormous lurch. At 40pt and above it is used verbatim.
    float2 want = s.pressOff * min(1.0, shortSide / 40.0);
    float need = max(abs(want.x), abs(want.y));

    // The frame is the socket; the key body sits inside it with room to move.
    // The ring is capped as a FRACTION of the key, or a small key is mostly
    // ring and reads as a bead rather than a key.
    float lip = clamp(need + 0.8, 1.0, max(shortSide * 0.13, 1.0));
    float2 bodyHalf = max(ctr - lip, float2(1.0));

    // Clamp the travel to the gap. Without this a large pressOffset walks the
    // body clean out of its socket and the socket clip eats the key.
    float2 off = down ? clamp(want, -(lip - 0.4), lip - 0.4) : float2(0.0);
    float2 bodyCtr = ctr + off;

    // Both clamps are fractions of the body, so a small key keeps a flat face
    // instead of collapsing into a dome inside a circle. They relax with size,
    // so a large key can still be asked for a fully round button.
    float grow = saturate((shortSide - 20.0) / 30.0);
    float minHalf = min(bodyHalf.x, bodyHalf.y);
    float bodyR = min(s.corner, minHalf * mix(0.55, 1.0, grow));
    float bevel = min(s.bevel, minHalf * mix(0.38, 0.55, grow));

    float2 q = p - bodyCtr;
    float dBody = sdRoundRect(q, bodyHalf, bodyR);
    float2 bg = smoothOut(q, bodyHalf);          // outward, continuous

    // --- socket floor, seen in the gap the key leaves behind ---
    // Socket corner follows the CLAMPED body corner, or a clamped body leaves
    // dark square corners showing inside a round socket.
    float dSock = sdRoundRect(p - ctr, ctr, bodyR + lip);
    float gapT = saturate(dBody / max(lip, 0.5));
    float3 socket = s.tint * (0.13 + 0.14 * gapT);
    socket *= 1.0 + dot(-bg, L.xy) * 0.30;       // the far wall catches a sliver

    // --- key face ---
    // Rim height rises from the edge inward over `bevel` points.
    float rimT = saturate(-dBody / bevel);
    // Rolled shoulder: steepest just inside the outer edge, easing to flat at
    // the foot. A slope that peaks mid-rim instead gives the bright-dim-bright
    // doubled outline.
    float slope = smoothstep(0.0, 0.16, rimT) * pow(1.0 - rimT, 1.4) * 1.9;
    float2 rimTilt = bg * slope * 0.46;

    // Dome: the face bulges very slightly.
    float2 dn = q / bodyHalf;
    // Flatten the dome on a small key, or the rim and the dome meet in the
    // middle and it reads as a bead.
    float2 domeTilt = dn * (0.10 + s.rough * 0.06) * min(1.0, shortSide / 34.0);

    // Moulding speckle.
    float freq = grainFreq(s.grain, 18.0, px);
    float depth = 0.05 + s.rough * 0.18;
    float g0 = grainH(p, freq, s.aniso, px);
    float gx = grainH(p + float2(0.7, 0.0), freq, s.aniso, px);
    float gy = grainH(p + float2(0.0, 0.7), freq, s.aniso, px);
    float2 speckle = -float2(gx - g0, gy - g0) / 0.7 * depth * 3.0;

    // Pressed: the rim tilt flips, so highlight and shadow swap sides.
    float2 tiltXY = rimTilt * (down ? -1.0 : 1.0)
                  + domeTilt * (down ? 0.3 : 1.0)
                  + speckle;
    float3 n = normalize(float3(tiltXY, 1.0));

    float2 gl = glossTerms(s.gloss);
    float glossT = saturate(s.gloss / 24.0);
    float lum = relief(n, L, 1.05);
    float spec = sparkle(n, L, gl) * 0.5;

    // Ambient occlusion where the face meets the rim foot.
    lum *= 1.0 - (1.0 - rimT) * (1.0 - rimT) * 0.10;

    // A specular band across the face, killed when pressed.
    float bandT = sheenAxis(q, s.size, L) * (2.4 + glossT * 3.0);
    float bandAmt = (exp(-bandT * bandT) - 0.45) * (0.05 + glossT * 0.26);
    if (down) { spec *= 0.10; bandAmt *= 0.08; }
    lum += bandAmt * smoothstep(0.0, 0.5, rimT);

    // Face darkens as it sinks into the recess.
    if (down) lum *= 0.78;

    float sc = scratchH(p, s.aniso, 5.9, px);
    lum += sc * s.scratch * 0.30;
    float dg = dirtH(p);
    lum *= 1.0 - s.dirt * smoothstep(0.35, 0.92, dg) * 0.38;

    // Contact shadow: the key has sunk away from the socket wall, so the side
    // it moved away from sits in that wall's shadow.
    if (down) {
        float moved = length(off);
        // With no lateral travel there is no far side, so the shadow becomes an
        // even ring and the key still reads as sunk.
        float dirW = saturate(moved / 1.2);
        float2 away = moved > 1e-3 ? normalize(-off) : float2(0.0, -1.0);
        // Angular falloff from the body's own centre, not from the SDF
        // gradient, whose medial-axis seam shows as a hard chevron.
        float2 dir = normalize(q / bodyHalf + float2(1e-5, 1e-5));
        float side = mix(1.0, saturate(dot(dir, away)), dirW);
        float inward = max(-dBody, 0.0);
        float near = exp(-inward / max(bevel * 1.1, 0.8));
        lum *= 1.0 - side * side * near * 0.70;
    }

    float3 face = s.tint * lum + spec;

    // Composite: face over socket floor, both clipped to the socket outline.
    float faceA = coverage(dBody);
    float3 rgb = mix(socket, face, faceA);
    return emit(rgb, coverage(dSock) * s.alpha);
}

// MARK: - plate : matte painted label plate

[[stitchable]] half4 surfacePlate(float2 pos, half4 color,
                                  float4 bounds, float4 tint,
                                  float4 a, float4 b, float4 c) {
    SP s = unpack(bounds, tint, a, b, c);
    float2 p = pos - bounds.xy;
    float2 ctr = s.size * 0.5;
    float3 L = towardLight(s.angle);
    float px = max(fwidth(p.y), 1e-4);

    float freq = grainFreq(s.grain, 11.0, px);   // paper tooth is coarser
    float depth = 0.06 + s.rough * 0.26;

    float h0 = grainH(p, freq, s.aniso, px);
    float hx = grainH(p + float2(0.6, 0.0), freq, s.aniso, px);
    float hy = grainH(p + float2(0.0, 0.6), freq, s.aniso, px);
    float2 grad = float2(hx - h0, hy - h0) / 0.6;
    float3 n = normalFromGrad(grad, depth);

    // Matte: nearly all diffuse.
    float2 gl = glossTerms(s.gloss);
    float glossT = saturate(s.gloss / 24.0);
    float lum = relief(n, L, 1.0);
    float spec = sparkle(n, L, gl) * 0.3;

    // Satin sheen. Weak, because the paint is matte, but enough that `gloss`
    // is not a dead control on this kind.
    float band = sheenAxis(p - ctr, s.size, L) * (2.2 + glossT * 3.0);
    lum *= 1.0 + (exp(-band * band) - 0.5) * (0.02 + glossT * 0.20);

    // Fibre flecks.
    lum += (h0 - 0.5) * s.rough * 0.09;

    float sc = scratchH(p * 0.8, max(s.aniso, 1.0), 27.1, px);
    lum += sc * s.scratch * 0.30;

    // Foxing and age blotches.
    float dg = dirtH(p);
    lum *= 1.0 - s.dirt * smoothstep(0.3, 0.92, dg) * 0.3;

    float d = sdRoundRect(p - ctr, ctr, s.corner);

    // Edge wear: paint rubbed thin near the perimeter, breaking up where the
    // grain is high so the wear has a ragged edge rather than a clean band.
    float edge = saturate(1.0 + d / (s.bevel * 2.2));
    float ragged = saturate(edge * (0.55 + h0 * 0.9) - 0.2);
    lum *= 1.0 - ragged * (0.08 + s.dirt * 0.3);
    lum += ragged * 0.12 * smoothstep(0.5, 0.95, h0);

    lum *= panelLip(d, p - ctr, ctr, L, s.bevel, 0.20);

    float3 rgb = s.tint * lum + spec;
    return emit(rgb, coverage(d) * s.alpha);
}

// MARK: - screen : recessed dark glass readout

[[stitchable]] half4 surfaceScreen(float2 pos, half4 color,
                                   float4 bounds, float4 tint,
                                   float4 a, float4 b, float4 c) {
    SP s = unpack(bounds, tint, a, b, c);
    float2 p = pos - bounds.xy;
    float2 ctr = s.size * 0.5;
    float3 L = towardLight(s.angle);
    float px = max(fwidth(p.y), 1e-4);

    float d = sdRoundRect(p - ctr, ctr, s.corner);
    float2 eg = smoothOut(p - ctr, ctr);

    // Glass micro-texture. It is faint on the body but drives the reflection
    // hard, which is how `grain` and `anisotropy` earn their keep here: they
    // break up and smear what the glass reflects rather than roughening it.
    float freq = grainFreq(s.grain, 30.0, px);
    float depth = 0.015 + s.rough * 0.09;
    float h0 = grainH(p, freq, s.aniso, px);
    float hx = grainH(p + float2(0.7, 0.0), freq, s.aniso, px);
    float hy = grainH(p + float2(0.0, 0.7), freq, s.aniso, px);
    float2 grad = float2(hx - h0, hy - h0) / 0.7;
    float3 n = normalFromGrad(grad, depth);

    float2 gl = glossTerms(s.gloss);
    float body = relief(n, L, 0.9);

    // Dark glass is mostly what it reflects, so the room is a separate
    // additive layer rather than a multiplier on a near-black tint.
    float glossT = saturate(s.gloss / 24.0);
    float refl = 0.012 + glossT * 0.022;

    // Sheen: two soft bands, swept around by lightAngle rather than pinned to
    // a fixed fraction of the width.
    float sx = sheenAxis(p - ctr, s.size, L);
    float s1 = (sx - 0.16) * 4.0;
    float s2 = (sx + 0.24) * 8.0;
    refl += (exp(-s1 * s1) * 0.105 + exp(-s2 * s2) * 0.05) * (0.35 + glossT);
    // Micro-texture scatters the reflection: fine grain stipples it, high
    // anisotropy draws it into streaks.
    refl += sparkle(n, L, gl) * 0.7;
    refl *= 1.0 + (h0 - 0.5) * (0.7 + s.rough * 2.0);
    // Absolute, not roughness-proportional: on glass `grain` and `anisotropy`
    // have almost no relief to act on, so they must reach the reflection.
    refl += (h0 - 0.5) * (0.025 + s.rough * 0.12);

    // Inner shadow cast by the surrounding bezel, over `bevel` points.
    float bev = min(s.bevel, min(ctr.x, ctr.y) * 0.9);
    float t = saturate(-d / bev);
    float wall = (1.0 - t) * (1.0 - t);
    float facing = saturate(dot(eg, L.xy));       // this edge stands in the light
    // Weighted towards the directional half, or rotating lightAngle leaves a
    // recessed well looking identical at every angle.
    body *= 1.0 - wall * (0.32 + facing * 0.66);
    refl *= 1.0 - wall * 0.92;
    // The opposite wall throws a bounce onto the glass.
    refl += wall * wall * saturate(dot(-eg, L.xy)) * 0.15;

    // Vignette. Frame-relative on purpose, for the reason given on `sheenAxis`.
    float2 rel = (p - ctr) / ctr;
    float vig = saturate(dot(rel, rel));
    body *= 1.0 - vig * 0.32;
    refl *= 1.0 - vig * 0.45;

    // Dust on the glass and the odd wipe mark. Dust is added, not multiplied:
    // a haze on near-black glass is light, and a multiplier would vanish.
    float dg = dirtH(p);
    float haze = smoothstep(0.35, 0.95, dg);
    refl += haze * s.dirt * 0.17;
    body *= 1.0 - s.dirt * haze * 0.25;
    refl += scratchH(p, max(s.aniso, 1.0) * 6.0, 31.7, px) * s.scratch * 0.10;

    float3 rgb = s.tint * body + float3(0.80, 0.86, 0.95) * max(refl, 0.0);
    return emit(rgb, coverage(d) * s.alpha);
}
