//  Emboss.metal
//  Lit bevel for rasterised glyph alpha, plus a paint-wear knockout.
//
//  Light convention: lightAngle is degrees, anticlockwise on screen,
//  0 = light from the right, 90 = light from above. The deck default of
//  128 therefore lights from the upper left, which is what puts the shadow
//  on an engraved cut's top-left wall.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// MARK: - Deterministic noise

// Pure function of position and seed, so worn paint never crawls between
// frames or launches.
static inline float hash21(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453123);
}

static inline float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static inline float fbm(float2 p) {
    float v = 0.0, amp = 0.5;
    for (int i = 0; i < 3; ++i) {
        v += amp * vnoise(p);
        p *= 2.07;
        amp *= 0.5;
    }
    return v / 0.875;
}

// Share of paint still on the surface. 1 is fresh, 0 is bare.
static inline float paintSurvival(float2 pos, float wear, float seed, float bias) {
    if (wear <= 0.0005) { return 1.0; }
    // Two decorrelated offsets, so two labels never share a patch of noise
    // just because their seeds are close.
    float2 jitter = float2(fract(seed * 0.1031), fract(seed * 0.0973)) * 128.0;
    float2 wp = pos * 0.55 + jitter;
    float grit = mix(fbm(wp), fbm(wp * 3.7 + 19.3), 0.42);
    float exposure = saturate(wear * bias);
    // At wear 0 the threshold sits below every possible noise value, so fresh
    // paint is untouched rather than merely almost untouched.
    float thr = mix(-0.30, 1.22, exposure);
    return smoothstep(thr - 0.11, thr + 0.11, grit);
}

// MARK: - Height field

// Twelve directions, used both to soften the alpha and to estimate its
// gradient from the same taps. A cross of four taps quantises into a
// staircase and the bevel collapses into a hard outline.
constant float2 kRing[12] = {
    float2( 1.000000,  0.000000), float2( 0.866025,  0.500000),
    float2( 0.500000,  0.866025), float2( 0.000000,  1.000000),
    float2(-0.500000,  0.866025), float2(-0.866025,  0.500000),
    float2(-1.000000,  0.000000), float2(-0.866025, -0.500000),
    float2(-0.500000, -0.866025), float2( 0.000000, -1.000000),
    float2( 0.500000, -0.866025), float2( 0.866025, -0.500000)
};

// Peak magnitude of the twelve tap gradient estimator across a clean step
// edge. The continuous limit is 2/pi; the discrete ring measures 0.622.
constant float kGradPeak = 0.6220;

struct Field {
    float h;     // softened coverage, about 0.5 on the glyph outline
    float2 g;    // gradient direction and strength, unit at a step edge
    float cov;   // untouched coverage at this pixel
};

static inline Field sampleField(SwiftUI::Layer layer, float2 p, float r) {
    float centre = float(layer.sample(p).a);
    float outer = 0.0, inner = 0.0;
    float2 grad = float2(0.0);
    for (int i = 0; i < 12; ++i) {
        float2 d = kRing[i];
        float a = float(layer.sample(p + d * r).a);
        outer += a;
        grad += a * d;
        inner += float(layer.sample(p + d * (r * 0.5)).a);
    }
    Field f;
    f.h = 0.24 * centre + 0.40 * (inner / 12.0) + 0.36 * (outer / 12.0);
    f.g = grad * (2.0 / 12.0) / kGradPeak;
    f.cov = centre;
    return f;
}

// MARK: - Emboss

// Reach is exactly r, so maxSampleOffset only has to cover r plus a pixel.
[[stitchable]] half4 embossLayer(float2 pos,
                                 SwiftUI::Layer layer,
                                 float radius,
                                 float depth,
                                 float angleDeg,
                                 float engraved,
                                 float4 paint,
                                 float wear,
                                 float seed)
{
    float r = max(radius, 0.5);
    Field f = sampleField(layer, pos, r);

    // Depth drives the relief twice over: the chamfer slope, which stops
    // steepening once the normals pass the diffuse peak, and the amplitude,
    // which keeps responding past that. Depth 0 leaves the surface untouched.
    float relief = max(depth, 0.0);
    float slopeCap = min(1.35, 0.90 + r * 0.30);
    float slope = clamp(relief * 1.35 / r, 0.0, slopeCap);
    float gain = clamp(relief * 0.90, 0.0, 1.70);

    float side = (engraved > 0.5) ? 1.0 : -1.0;
    float3 n = normalize(float3(side * f.g * slope, 1.0));

    float a = angleDeg * 0.017453292;
    // Anticlockwise on screen, so y is negated.
    float3 L = normalize(float3(cos(a) * 0.80, -sin(a) * 0.80, 0.60));
    float3 H = normalize(L + float3(0.0, 0.0, 1.0));

    float raw = dot(n, L) - L.z;
    float gm = length(f.g);
    float specular = pow(saturate(dot(n, H)), 42.0) * saturate(gm * 2.4) * 0.42;

    // Antialias in device pixels. fwidth(f.h) is the coverage change per pixel.
    float aa = max(fwidth(f.h), 0.002);

    // Paint sits on the floor of the cut and stops short of the rim, so the
    // wall shows bare surface. The band's half width comes from geometry, in
    // points, and aa only guarantees one device pixel of softness: sizing it
    // from aa alone made the inlay wider on a 2x screen than on a 3x one.
    float pw = max(0.30 / (2.0 * r), aa * 0.55);
    // Gated on real coverage as well as on the softened field, or paint lands
    // on bare surface in the notches of M, N and R.
    float paintCov = smoothstep(0.70 - pw, 0.70 + pw, f.h)
                   * smoothstep(0.15, 0.75, f.cov);
    float rim = 1.0 - smoothstep(0.66, 0.99, f.h);
    float litSide = saturate(raw * 2.0);
    // Rim and lit wall lose paint first, but wear 1 has to strip the floor too.
    float survival = paintSurvival(pos, wear, seed, 0.78 + 0.75 * rim + 0.55 * litSide);
    float pa = paintCov * paint.a * survival;

    float body = smoothstep(0.42 - aa, 0.88, f.h);
    float2 dir = (gm > 1e-4) ? f.g / gm : float2(0.0);
    float away = saturate(dot(-dir, -L.xy) * 1.25);
    float shoulder = smoothstep(0.06, 0.30, f.h) * (1.0 - smoothstep(0.30, 0.52, f.h));

    float ao, lip;
    if (engraved > 0.5) {
        // Occlusion on the floor, and a burr on the land away from the light.
        // The floor stays light handed and the walls carry the read: flat
        // darkening is invisible on a dark surface, one dark and one light
        // wall survive on any surface.
        ao = body * 0.13 * gain;
        lip = shoulder * away * gain * 0.32;
    } else {
        // A raised glyph casts its contact shadow on the side away from the
        // light. A ring that ignores the light vector does not move with it.
        float cast = (1.0 - body) * smoothstep(0.04, 0.44, f.h);
        ao = cast * (0.28 + 0.72 * away) * 0.34 * gain;
        lip = 0.0;
    }

    // Keep both walls inside the glyph coverage. Shading that reaches past the
    // outline reads as a drop shadow, not as a cut.
    float confine = smoothstep(0.10, 0.45, f.h);
    float dark = saturate(-raw * 0.92 * gain) * confine;
    float light = (saturate(raw * 1.55 * gain) * 0.80 + specular * gain) * confine + lip;

    // Front to back in premultiplied alpha, so the result composites onto
    // any background underneath.
    float3 pre = float3(0.0);
    float al = 0.0;

    pre *= (1.0 - ao);                        al = ao + al * (1.0 - ao);
    pre = paint.rgb * pa + pre * (1.0 - pa);  al = pa + al * (1.0 - pa);
    pre *= (1.0 - dark);                      al = dark + al * (1.0 - dark);
    float hi = saturate(light);
    pre = float3(1.0, 0.985, 0.95) * hi + pre * (1.0 - hi);
    al = hi + al * (1.0 - hi);

    return half4(half3(pre), half(al));
}

// MARK: - Paint wear for the native path

// Knocks holes in an already drawn paint fill. No neighbourhood access here,
// so this wear is uniform rather than edge weighted.
[[stitchable]] half4 paintWear(float2 pos, half4 color, float wear, float seed) {
    float keep = paintSurvival(pos, wear, seed, 1.05);
    return color * half(keep);
}
