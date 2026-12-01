import SwiftUI

/// A deck surface drawn entirely in Metal from a `SurfaceSpec`. Fills whatever
/// frame it is given, at any size or aspect ratio. No bitmaps involved.
struct ProceduralSurface: View {
    var spec: SurfaceSpec
    var cornerOverride: CGFloat? = nil

    init(_ spec: SurfaceSpec, cornerOverride: CGFloat? = nil) {
        self.spec = spec
        self.cornerOverride = cornerOverride
    }

    var body: some View {
        // The fill is replaced wholesale by the colour effect; it exists only
        // to give the shader a layer the size of the frame.
        Rectangle()
            .fill(.black)
            .colorEffect(Self.shader(spec, corner: cornerOverride))
            .compositingGroup()
            .allowsHitTesting(false)
    }

    // MARK: - Warm up

    /// Compile every surface shader off the first-use path. Call once at launch.
    @MainActor
    static func warm() {
        let shaders = SurfaceSpec.Kind.allCases.map {
            var s = SurfaceSpec.lightMetal
            s.kind = $0
            return Self.shader(s, corner: nil)
        }
        Task.detached(priority: .utility) {
            for shader in shaders {
                try? await shader.compile(as: .colorEffect)
            }
        }
    }

    // MARK: - Shader

    private static let library = ShaderLibrary.default

    private static func function(for kind: SurfaceSpec.Kind) -> ShaderFunction {
        switch kind {
        case .lightMetal: library.surfaceLightMetal
        case .darkMetal:  library.surfaceDarkMetal
        case .key:        library.surfaceKey
        case .plate:      library.surfacePlate
        case .screen:     library.surfaceScreen
        }
    }

    static func shader(_ spec: SurfaceSpec, corner: CGFloat?) -> Shader {
        let t = spec.tint.simd
        let corner = Float(corner ?? CGFloat(spec.corner))
        return Shader(
            function: function(for: spec.kind),
            arguments: [
                .boundingRect,
                .float4(t.0, t.1, t.2, t.3),
                .float4(Float(spec.roughness),
                        Float(spec.grain),
                        Float(spec.anisotropy),
                        Float(spec.scratches)),
                .float4(Float(spec.dirt),
                        Float(spec.bevel),
                        corner,
                        Float(spec.lightAngle)),
                .float4(Float(spec.gloss),
                        spec.pressed ? 1 : 0,
                        Float(spec.pressOffset.width),
                        Float(spec.pressOffset.height)),
            ])
    }
}

#Preview {
    VStack(spacing: 12) {
        ProceduralSurface(.lightMetal).frame(height: 90)
        ProceduralSurface(.darkMetal).frame(height: 70)
        HStack(spacing: 12) {
            ProceduralSurface(.key).frame(width: 48, height: 48)
            ProceduralSurface({ var s = SurfaceSpec.key; s.pressed = true; return s }())
                .frame(width: 48, height: 48)
            ProceduralSurface(.redKey).frame(width: 48, height: 48)
        }
        ProceduralSurface(.plate).frame(height: 44)
        ProceduralSurface(.screen).frame(height: 60)
    }
    .padding()
}
