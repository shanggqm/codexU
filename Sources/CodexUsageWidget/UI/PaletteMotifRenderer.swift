import AppKit
import Metal
import QuartzCore
import SwiftUI

enum PaletteArtworkAnimationPolicy {
    static func shouldAnimate(
        isHovering: Bool,
        reduceMotion: Bool,
        isLowPowerModeEnabled: Bool,
        thermalState: ProcessInfo.ThermalState,
        appIsActive: Bool,
        appIsHidden: Bool,
        appIsFrontmost: Bool,
        windowIsVisible: Bool,
        windowIsMiniaturized: Bool,
        windowIsKey: Bool,
        windowIsOnActiveSpace: Bool,
        windowIsOccluded: Bool
    ) -> Bool {
        isHovering
            && !reduceMotion
            && !isLowPowerModeEnabled
            && thermalState == .nominal
            && appIsActive
            && !appIsHidden
            && appIsFrontmost
            && windowIsVisible
            && !windowIsMiniaturized
            && windowIsKey
            && windowIsOnActiveSpace
            && !windowIsOccluded
    }

    static func canWindowAnimate(
        window: NSWindow?,
        reduceMotion: Bool
    ) -> Bool {
        guard let window else { return false }
        let processInfo = ProcessInfo.processInfo
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return shouldAnimate(
            isHovering: true,
            reduceMotion: reduceMotion,
            isLowPowerModeEnabled: processInfo.isLowPowerModeEnabled,
            thermalState: processInfo.thermalState,
            appIsActive: NSApp.isActive,
            appIsHidden: NSApp.isHidden,
            appIsFrontmost: frontmostPID == processInfo.processIdentifier,
            windowIsVisible: window.isVisible,
            windowIsMiniaturized: window.isMiniaturized,
            windowIsKey: window.isKeyWindow,
            windowIsOnActiveSpace: window.isOnActiveSpace,
            windowIsOccluded: !window.occlusionState.contains(.visible)
        )
    }
}

struct PaletteMotifUniforms {
    var resTimeEnergy: SIMD4<Float>
    var pulseEntryUnused: SIMD4<Float>
    var mouseDrift: SIMD4<Float>
    var seedA: SIMD4<Float>
    var seedB: SIMD4<Float>
    var lPrimary: SIMD4<Float>
    var lPrimaryStrong: SIMD4<Float>
    var lPrimaryLight: SIMD4<Float>
    var lSecondary: SIMD4<Float>
    var lSecondaryStrong: SIMD4<Float>
    var lHighlight: SIMD4<Float>
    var lMetal: SIMD4<Float>
    var dPrimary: SIMD4<Float>
    var dPrimaryStrong: SIMD4<Float>
    var dPrimaryLight: SIMD4<Float>
    var dSecondary: SIMD4<Float>
    var dSecondaryStrong: SIMD4<Float>
    var dHighlight: SIMD4<Float>
    var dMetal: SIMD4<Float>

    static func colorVec(_ color: PaletteColor) -> SIMD4<Float> {
        SIMD4<Float>(Float(color.red), Float(color.green), Float(color.blue), 1)
    }
}

struct PaletteMotifSeed {
    var flowAngle: Float
    var spinDir: Float
    var phase1: Float
    var phase2: Float
    var focusX: Float
    var focusY: Float
    var scaleMod: Float
    var speedMod: Float

    static func resting(for paletteID: String) -> PaletteMotifSeed {
        var hash: UInt32 = 2_166_136_261
        for byte in paletteID.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        func unit(_ shift: UInt32) -> Float {
            Float((hash >> shift) & 0xFF) / 255.0
        }
        return PaletteMotifSeed(
            flowAngle: unit(0) * Float.pi * 2,
            spinDir: unit(4) > 0.5 ? 1 : -1,
            phase1: unit(8) * Float.pi * 2,
            phase2: unit(12) * Float.pi * 2,
            focusX: 0.25 + unit(16) * 0.50,
            focusY: 0.25 + unit(20) * 0.50,
            scaleMod: 0.95 + unit(24) * 0.16,
            speedMod: 1.0
        )
    }

    static func random(preservingPhasesFrom current: PaletteMotifSeed) -> PaletteMotifSeed {
        PaletteMotifSeed(
            flowAngle: Float.random(in: 0...(Float.pi * 2)),
            spinDir: Bool.random() ? 1 : -1,
            phase1: current.phase1,
            phase2: current.phase2,
            focusX: Float.random(in: 0.18...0.82),
            focusY: Float.random(in: 0.18...0.82),
            scaleMod: Float.random(in: 0.86...1.20),
            speedMod: Float.random(in: 0.88...1.42)
        )
    }
}

final class PaletteMotifMetalEngine {
    static let shared = PaletteMotifMetalEngine()

    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    private let pipelines: [PaletteArtworkMotif: MTLRenderPipelineState]
    private let snapshotCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        return cache
    }()

    var isAvailable: Bool {
        device != nil && commandQueue != nil && pipelines[.prism] != nil
    }

    var compiledMotifCount: Int {
        pipelines.count
    }

    private init() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue() else {
            self.device = nil
            self.commandQueue = nil
            self.pipelines = [:]
            return
        }

        var built: [PaletteArtworkMotif: MTLRenderPipelineState] = [:]
        if let library = try? device.makeLibrary(source: Self.metalShaderSource, options: nil),
           let vertexFunction = library.makeFunction(name: "motif_vertex") {
            for motif in PaletteArtworkMotif.allCases {
                guard let fragmentFunction = library.makeFunction(name: "motif_\(motif.rawValue)") else { continue }
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertexFunction
                descriptor.fragmentFunction = fragmentFunction
                descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                if let state = try? device.makeRenderPipelineState(descriptor: descriptor) {
                    built[motif] = state
                }
            }
        }

        self.device = device
        self.commandQueue = commandQueue
        self.pipelines = built
    }

    func pipeline(for motif: PaletteArtworkMotif) -> MTLRenderPipelineState? {
        pipelines[motif] ?? pipelines[.prism]
    }

    func releaseTransientCache() {
        snapshotCache.removeAllObjects()
    }

    func restingSnapshot(
        paletteID: String,
        motif: PaletteArtworkMotif,
        light: ResolvedVisualTokens,
        dark: ResolvedVisualTokens,
        pixelWidth: Int = 380,
        pixelHeight: Int = 176
    ) -> NSImage? {
        let key = "\(paletteID):\(motif.rawValue):\(light.identity.packageVersion):\(pixelWidth)x\(pixelHeight)" as NSString
        if let cached = snapshotCache.object(forKey: key) {
            return cached
        }
        guard let device,
              let commandQueue,
              let pipeline = pipeline(for: motif) else {
            return nil
        }

        return autoreleasepool {
            let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: pixelWidth,
                height: pixelHeight,
                mipmapped: false
            )
            textureDescriptor.usage = [.renderTarget]
            textureDescriptor.storageMode = .shared
            guard let texture = device.makeTexture(descriptor: textureDescriptor),
                  let commandBuffer = commandQueue.makeCommandBuffer() else {
                return nil
            }

            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

            var uniforms = Self.makeUniforms(
                width: Float(pixelWidth),
                height: Float(pixelHeight),
                time: 0,
                energy: 0,
                pulse: 1,
                entry: SIMD2<Float>(0.5, 0.5),
                mouse: SIMD2<Float>(0.5, 0.5),
                drift: SIMD2<Float>(0, 0),
                seed: .resting(for: paletteID),
                light: light,
                dark: dark
            )

            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<PaletteMotifUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()

            let bytesPerRow = pixelWidth * 4
            var data = Data(count: bytesPerRow * pixelHeight)
            data.withUnsafeMutableBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress else { return }
                texture.getBytes(
                    baseAddress,
                    bytesPerRow: bytesPerRow,
                    from: MTLRegionMake2D(0, 0, pixelWidth, pixelHeight),
                    mipmapLevel: 0
                )
            }

            guard let provider = CGDataProvider(data: data as CFData),
                  let cgImage = CGImage(
                    width: pixelWidth,
                    height: pixelHeight,
                    bitsPerComponent: 8,
                    bitsPerPixel: 32,
                    bytesPerRow: bytesPerRow,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                    provider: provider,
                    decode: nil,
                    shouldInterpolate: true,
                    intent: .defaultIntent
                  ) else {
                return nil
            }

            let image = NSImage(
                cgImage: cgImage,
                size: NSSize(width: CGFloat(pixelWidth) / 2.0, height: CGFloat(pixelHeight) / 2.0)
            )
            snapshotCache.setObject(image, forKey: key)
            return image
        }
    }

    static func makeUniforms(
        width: Float,
        height: Float,
        time: Float,
        energy: Float,
        pulse: Float,
        entry: SIMD2<Float>,
        mouse: SIMD2<Float>,
        drift: SIMD2<Float>,
        seed: PaletteMotifSeed,
        light: ResolvedVisualTokens,
        dark: ResolvedVisualTokens
    ) -> PaletteMotifUniforms {
        PaletteMotifUniforms(
            resTimeEnergy: SIMD4<Float>(width, height, time, energy),
            pulseEntryUnused: SIMD4<Float>(pulse, entry.x, entry.y, 0),
            mouseDrift: SIMD4<Float>(mouse.x, mouse.y, drift.x, drift.y),
            seedA: SIMD4<Float>(seed.flowAngle, seed.spinDir, seed.phase1, seed.phase2),
            seedB: SIMD4<Float>(seed.focusX, seed.focusY, seed.scaleMod, seed.speedMod),
            lPrimary: PaletteMotifUniforms.colorVec(light.accent.primary),
            lPrimaryStrong: PaletteMotifUniforms.colorVec(light.accent.primaryStrong),
            lPrimaryLight: PaletteMotifUniforms.colorVec(light.accent.primaryLight),
            lSecondary: PaletteMotifUniforms.colorVec(light.accent.secondary),
            lSecondaryStrong: PaletteMotifUniforms.colorVec(light.accent.secondaryStrong),
            lHighlight: PaletteMotifUniforms.colorVec(light.accent.highlight),
            lMetal: PaletteMotifUniforms.colorVec(light.ornament.metal),
            dPrimary: PaletteMotifUniforms.colorVec(dark.accent.primary),
            dPrimaryStrong: PaletteMotifUniforms.colorVec(dark.accent.primaryStrong),
            dPrimaryLight: PaletteMotifUniforms.colorVec(dark.accent.primaryLight),
            dSecondary: PaletteMotifUniforms.colorVec(dark.accent.secondary),
            dSecondaryStrong: PaletteMotifUniforms.colorVec(dark.accent.secondaryStrong),
            dHighlight: PaletteMotifUniforms.colorVec(dark.accent.highlight),
            dMetal: PaletteMotifUniforms.colorVec(dark.ornament.metal)
        )
    }

    private static let metalShaderSource: String = #"""
#include <metal_stdlib>
using namespace metal;

struct MotifUniforms {
    float4 resTimeEnergy;
    float4 pulseEntryUnused;
    float4 mouseDrift;
    float4 seedA;
    float4 seedB;
    float4 lPrimary;
    float4 lPrimaryStrong;
    float4 lPrimaryLight;
    float4 lSecondary;
    float4 lSecondaryStrong;
    float4 lHighlight;
    float4 lMetal;
    float4 dPrimary;
    float4 dPrimaryStrong;
    float4 dPrimaryLight;
    float4 dSecondary;
    float4 dSecondaryStrong;
    float4 dHighlight;
    float4 dMetal;
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut motif_vertex(uint vid [[vertex_id]]) {
    float2 pos[3] = {
        float2(-1.0f, -1.0f),
        float2( 3.0f, -1.0f),
        float2(-1.0f,  3.0f)
    };
    VertexOut out;
    out.position = float4(pos[vid], 0.0f, 1.0f);
    out.uv = float2(pos[vid].x * 0.5f + 0.5f, 0.5f - pos[vid].y * 0.5f);
    return out;
}

inline float sq(float x) { return x * x; }

inline float sstep(float a, float b, float x) {
    float t = clamp((x - a) / (b - a), 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}

inline float2 rot2(float2 v, float a) {
    float s = sin(a);
    float c = cos(a);
    return float2(c * v.x - s * v.y, s * v.x + c * v.y);
}

inline float hash11(float p) {
    p = fract(p * 0.1031f);
    p *= p + 33.33f;
    p *= p + p;
    return fract(p);
}

inline float hash21(float2 p) {
    p = fract(p * float2(123.34f, 456.21f));
    p += dot(p, p + 45.32f);
    return fract(p.x * p.y);
}

inline float2 hash22(float2 p) {
    float3 p3 = fract(float3(p.x, p.y, p.x) * float3(0.1031f, 0.1030f, 0.0973f));
    p3 += dot(p3, p3.yzx + 33.33f);
    return fract((p3.xx + p3.yz) * p3.zy);
}

inline float noise2(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0f - 2.0f * f);
    return mix(
        mix(hash21(i), hash21(i + float2(1.0f, 0.0f)), u.x),
        mix(hash21(i + float2(0.0f, 1.0f)), hash21(i + float2(1.0f, 1.0f)), u.x),
        u.y
    );
}

inline float fbm(float2 p) {
    float v = 0.0f;
    float a = 0.52f;
    for (int i = 0; i < 4; i++) {
        v += a * noise2(p);
        p = float2(0.80f * p.x - 0.60f * p.y, 0.60f * p.x + 0.80f * p.y) * 2.02f + float2(1.7f, 9.2f);
        a *= 0.50f;
    }
    return v;
}

struct PaletteContext {
    float2 uv;
    float2 p;
    float aspect;
    bool isDark;
    float t;
    float energy;
    float pulse;
    float2 entry;
    float2 mouse;
    float2 drift;
    float4 seedA;
    float4 seedB;
    float3 cPrim;
    float3 cPrimS;
    float3 cPrimL;
    float3 cSec;
    float3 cSecS;
    float3 cHigh;
    float3 cMetal;
};

inline PaletteContext makeContext(float2 uv, constant MotifUniforms& u) {
    PaletteContext ctx;
    ctx.uv = uv;
    ctx.aspect = u.resTimeEnergy.x / max(u.resTimeEnergy.y, 1.0f);
    ctx.p = (uv - 0.5f) * float2(ctx.aspect, 1.0f);
    ctx.isDark = uv.x >= 0.5f;
    ctx.t = u.resTimeEnergy.z;
    ctx.energy = u.resTimeEnergy.w;
    ctx.pulse = u.pulseEntryUnused.x;
    ctx.entry = u.pulseEntryUnused.yz;
    ctx.mouse = u.mouseDrift.xy;
    ctx.drift = u.mouseDrift.zw;
    ctx.seedA = u.seedA;
    ctx.seedB = u.seedB;
    ctx.cPrim  = ctx.isDark ? u.dPrimary.rgb         : u.lPrimary.rgb;
    ctx.cPrimS = ctx.isDark ? u.dPrimaryStrong.rgb   : u.lPrimaryStrong.rgb;
    ctx.cPrimL = ctx.isDark ? u.dPrimaryLight.rgb    : u.lPrimaryLight.rgb;
    ctx.cSec   = ctx.isDark ? u.dSecondary.rgb       : u.lSecondary.rgb;
    ctx.cSecS  = ctx.isDark ? u.dSecondaryStrong.rgb : u.lSecondaryStrong.rgb;
    ctx.cHigh  = ctx.isDark ? u.dHighlight.rgb       : u.lHighlight.rgb;
    ctx.cMetal = ctx.isDark ? u.dMetal.rgb           : u.lMetal.rgb;
    return ctx;
}

inline float4 finishCard(float3 col, PaletteContext ctx, constant MotifUniforms& u) {
    float2 ePos = (ctx.entry - 0.5f) * float2(ctx.aspect, 1.0f);
    float eDist = length(ctx.p - ePos);
    float waveR = ctx.pulse * 2.35f;
    float waveBand = exp(-sq((eDist - waveR) * 5.2f)) * (1.0f - sstep(0.55f, 1.0f, ctx.pulse)) * ctx.energy;
    col += mix(ctx.cMetal, float3(1.0f), 0.55f) * waveBand * (ctx.isDark ? 0.48f : 0.34f);

    float2 mPos = (ctx.mouse - 0.5f) * float2(ctx.aspect, 1.0f);
    float mDist = length(ctx.p - mPos);
    float spot = exp(-mDist * mDist * 6.0f) * ctx.energy;
    col += (ctx.isDark ? mix(ctx.cPrimL, float3(1.0f), 0.45f) : float3(1.0f)) * spot * (ctx.isDark ? 0.16f : 0.22f);

    col = mix(col, float3(1.0f), sstep(0.50f, 0.0f, ctx.uv.y) * (ctx.isDark ? 0.08f : 0.18f));
    col *= (1.0f - sstep(0.60f, 1.0f, ctx.uv.y) * (ctx.isDark ? 0.16f : 0.04f));

    float seamLine = exp(-sq((ctx.uv.x - 0.5f) * u.resTimeEnergy.x * 0.65f));
    col = mix(col, float3(1.0f), seamLine * (0.28f + 0.18f * ctx.energy));

    col = col / (1.0f + max(float3(0.0f), col - 0.93f) * 0.45f);
    return float4(clamp(col, 0.0f, 1.0f), 1.0f);
}

// 1. DEFAULT: Liquid Prism
fragment float4 motif_prism(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float2 dir = float2(cos(c.seedA.x), sin(c.seedA.x));
    float2 qCoord = c.p * 1.45f - c.drift * 0.9f;
    float2 q = float2(
        fbm(qCoord + dir * c.t * 0.28f + c.seedA.z),
        fbm(qCoord + float2(5.2f, 1.3f) - float2(dir.y, dir.x) * c.t * 0.30f + c.seedA.w)
    );
    float2 r = float2(
        fbm(qCoord + (2.4f + 1.6f * c.energy) * q + float2(1.7f, 9.2f) + 0.35f * c.t * dir),
        fbm(qCoord + (2.2f + 1.5f * c.energy) * q + float2(8.3f, 2.8f) - 0.32f * c.t * float2(dir.y, dir.x))
    );
    float f = fbm(qCoord + (2.0f + 1.2f * c.energy) * r);
    float caustic = pow(max(0.0001f, 1.0f - abs(sin((f * 4.4f + r.x * 2.6f - r.y * 2.2f + c.t * 0.6f * c.seedA.y) * 3.14159f))), 6.0f);
    float prism = pow(max(0.0001f, 1.0f - abs(sin((q.x * 5.0f - r.y * 4.0f + c.t * 0.8f) * 3.14159f))), 10.0f);

    float3 col;
    if (!c.isDark) {
        float3 base = mix(float3(0.97f, 0.98f, 1.0f), c.cPrimL, 0.35f);
        col = mix(base, c.cPrimL, sstep(0.18f, 0.72f, f));
        col = mix(col, c.cSec, sstep(0.30f, 0.80f, r.x) * 0.85f);
        col = mix(col, c.cPrim, sstep(0.42f, 0.86f, r.y) * 0.88f);
        col = mix(col, mix(float3(1.0f), c.cHigh, 0.55f), caustic * (0.35f + 0.45f * c.energy));
        col = mix(col, float3(1.0f), prism * (0.28f + 0.52f * c.energy));
    } else {
        float3 base = mix(float3(0.03f, 0.04f, 0.08f), c.cPrimS * 0.32f, 0.7f);
        col = mix(base, c.cPrimS * 0.85f, sstep(0.16f, 0.72f, f));
        col = mix(col, c.cSecS * 0.95f, sstep(0.28f, 0.82f, r.x) * 0.9f);
        col = mix(col, c.cPrim, sstep(0.44f, 0.88f, r.y) * 0.9f);
        col += c.cHigh * caustic * (0.24f + 0.42f * c.energy);
        col += mix(c.cPrimL, float3(1.0f), 0.5f) * prism * (0.25f + 0.55f * c.energy);
    }
    return finishCard(col, c, u);
}

// 2. PORCELAIN: Cobalt Glaze + Gold-Lit Voronoi Crackle
fragment float4 motif_porcelain(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float2 dir = float2(cos(c.seedA.x), sin(c.seedA.x));
    float2 gp = c.p * 1.4f - c.drift * 0.65f;
    float2 q = float2(fbm(gp + c.seedA.z), fbm(gp + float2(4.1f, 2.7f) + c.seedA.w));
    float glaze = fbm(gp + 2.2f * q + dir * c.t * 0.22f);
    float lotusWave = 0.5f + 0.5f * sin(glaze * 7.5f + q.x * 3.0f - c.t * 0.5f * c.seedA.y);

    float2 vp = c.p * 4.2f + q * (0.35f + 0.18f * c.energy) - c.drift * 0.14f;
    float2 n = floor(vp);
    float2 f = fract(vp);
    float d1 = 8.0f;
    float d2 = 8.0f;
    float2 bestId = float2(0.0f);
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 g = float2(float(i), float(j));
            float2 o = hash22(n + g);
            o = 0.5f + 0.42f * sin(c.seedA.z + 6.2831f * o + c.t * 0.25f * c.energy);
            float2 r = g + o - f;
            float d = dot(r, r);
            if (d < d1) {
                d2 = d1;
                d1 = d;
                bestId = n + g;
            } else if (d < d2) {
                d2 = d;
            }
        }
    }
    float edgeDist = sqrt(d2) - sqrt(d1);
    float crack = sstep(0.068f, 0.012f, edgeDist);
    float fineCrack = sstep(0.028f, 0.004f, edgeDist);
    float sweepPhase = dot(c.p, dir) * 2.2f - c.t * 1.35f + fbm(c.p * 2.0f) * 1.1f;
    float goldPulse = pow(max(0.0001f, 0.5f + 0.5f * sin(sweepPhase)), 4.0f) * (0.28f + 0.95f * c.energy);
    float cellTint = hash21(bestId) * 0.10f;

    float3 col;
    if (!c.isDark) {
        float3 white = float3(0.955f, 0.972f, 0.985f) - cellTint * 0.08f;
        col = mix(white, c.cPrimL, sstep(0.28f, 0.78f, glaze) * 0.85f);
        col = mix(col, c.cPrim, sstep(0.45f, 0.88f, lotusWave * glaze * 1.25f) * 0.92f);
        col = mix(col, c.cSec, sstep(0.55f, 0.92f, q.y) * 0.52f);
        col = mix(col, c.cSecS * 0.85f, crack * 0.32f);
        col = mix(col, c.cMetal, fineCrack * (0.28f + 0.72f * goldPulse));
        col += float3(1.0f, 0.96f, 0.86f) * fineCrack * goldPulse * 0.45f * c.energy;
    } else {
        float3 kiln = mix(float3(0.032f, 0.052f, 0.085f), c.cPrimS * 0.35f, 0.65f) + cellTint * 0.05f;
        col = mix(kiln, c.cPrimS, sstep(0.22f, 0.76f, glaze) * 0.90f);
        col = mix(col, c.cPrim, sstep(0.46f, 0.88f, lotusWave * glaze * 1.30f) * 0.85f);
        col = mix(col, c.cSecS, sstep(0.50f, 0.90f, q.x) * 0.62f);
        col = mix(col, c.cPrimL * 0.7f, crack * 0.25f);
        col += c.cMetal * fineCrack * (0.35f + 1.05f * goldPulse);
        col += float3(1.0f, 0.95f, 0.82f) * fineCrack * goldPulse * 0.45f * c.energy;
    }
    return finishCard(col, c, u);
}

// 3. DUNHUANG: Flying S-Curve Silk Ribbons + Swirling Sand Gold
fragment float4 motif_dunhuang(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float wash = fbm(c.p * 1.8f - c.drift * 0.4f + c.seedA.z);
    float3 col = c.isDark
        ? mix(float3(0.055f, 0.045f, 0.042f), mix(c.cPrimS, c.cSecS, wash) * 0.42f, 0.78f)
        : mix(float3(0.965f, 0.935f, 0.875f), mix(c.cPrimL, c.cMetal, wash * 0.6f) * 0.55f + float3(0.42f), 0.55f);

    float2 rp = rot2(c.p, sin(c.seedA.x) * 0.28f);
    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float dirSign = (i % 2 == 0) ? 1.0f : -1.0f;
        float flow = c.t * (0.95f + fi * 0.28f) * c.seedA.y * dirSign;
        float wave = sin(rp.x * (2.3f + fi * 0.55f) - flow + c.seedA.z + fi * 2.2f) * (0.20f + 0.08f * c.energy)
                   + cos(rp.x * 1.15f + flow * 0.65f + c.seedA.w + fi) * 0.10f;
        float yOff = -0.18f + fi * 0.18f + wave;
        float dist = abs(rp.y - yOff);
        float twist = 0.28f + 0.72f * abs(sin(rp.x * 1.75f - flow * 0.75f + fi * 1.8f));
        float halfW = (0.075f + 0.022f * c.energy) * twist;
        float body = sstep(halfW + 0.018f, halfW * 0.35f, dist);
        float hem = exp(-sq((dist - halfW * 0.85f) * 48.0f)) * (0.45f + 0.75f * c.energy);
        float silkSheen = exp(-sq((dist / max(halfW, 0.015f)) * 2.1f));

        float3 rCol = (i == 0) ? c.cPrim : ((i == 1) ? c.cSec : mix(c.cPrim, c.cMetal, 0.52f));
        float3 rEdge = mix(c.cMetal, float3(1.0f, 0.94f, 0.76f), 0.45f);
        if (!c.isDark) {
            col = mix(col, mix(rCol, c.cPrimL, silkSheen * 0.32f), body * 0.84f);
            col = mix(col, rEdge, clamp(hem * 0.88f, 0.0f, 0.95f));
        } else {
            col = mix(col, mix(rCol, rEdge, silkSheen * 0.30f), body * 0.86f);
            col += rEdge * hem * (0.55f + 0.55f * c.energy);
        }
    }

    for (int k = 0; k < 2; k++) {
        float fk = float(k);
        float2 sp = c.p * (11.0f + fk * 7.0f) - c.drift * (3.2f + fk * 1.8f) - float2(0.0f, c.t * (0.8f + fk * 0.5f));
        sp.y += sin(sp.x * 0.6f + c.t * 1.4f) * 0.45f;
        float2 cell = floor(sp);
        float2 loc = fract(sp) - 0.5f;
        float rnd = hash21(cell + fk * 41.0f);
        if (rnd > 0.62f) {
            float2 jit = (hash22(cell + 17.3f) - 0.5f) * 0.62f;
            float d = length(loc - jit);
            float twinkle = 0.45f + 0.55f * sin(c.t * (4.5f + fk * 2.0f) + rnd * 50.0f);
            float spark = sstep(0.14f, 0.0f, d) * twinkle * (0.30f + 0.95f * c.energy);
            col += mix(c.cMetal, float3(1.0f, 0.96f, 0.80f), 0.48f) * spark * (c.isDark ? 1.05f : 0.75f);
        }
    }
    return finishCard(col, c, u);
}

// 4. FORBIDDEN CITY: Diagonal Palace Sunbeams & Gold Dust
fragment float4 motif_palace(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float beamAngle = -0.58f + sin(c.seedA.x) * 0.22f;
    float2 bp = rot2(c.p, beamAngle);
    float plaster = fbm(c.p * 3.2f + float2(c.seedA.z, c.seedA.w) - c.drift * 0.25f);
    float cloudScroll = fbm(c.p * 1.6f + float2(plaster * 1.4f, -c.t * 0.18f));

    float3 col;
    if (!c.isDark) {
        float3 wall = mix(float3(0.95f, 0.89f, 0.83f), c.cPrimL, 0.42f + 0.35f * plaster);
        col = mix(wall, c.cPrim, sstep(0.28f, 0.82f, cloudScroll) * 0.82f);
        col = mix(col, c.cPrimS, sstep(0.55f, 0.96f, c.uv.y + plaster * 0.25f) * 0.52f);
    } else {
        float3 wall = mix(float3(0.08f, 0.03f, 0.03f), c.cPrimS * 0.65f, 0.55f + 0.45f * plaster);
        col = mix(wall, c.cPrim * 0.78f, sstep(0.32f, 0.85f, cloudScroll) * 0.72f);
    }

    float beamSum = 0.0f;
    for (int i = 0; i < 5; i++) {
        float fi = float(i);
        float xPos = -0.95f + fi * 0.46f + sin(c.t * (0.45f + fi * 0.11f) * c.seedA.y + c.seedA.z + fi * 1.4f) * (0.12f + 0.16f * c.energy);
        float width = 0.13f + 0.04f * sin(c.t * 0.7f + fi * 2.1f);
        float ray = exp(-sq((bp.x - xPos) / width));
        float fadeDown = sstep(0.75f, -0.55f, bp.y);
        float shimmer = 0.65f + 0.35f * sin(c.t * 1.6f + fi * 2.5f);
        beamSum += ray * fadeDown * shimmer * (0.42f + 0.58f * ((i % 2 == 0) ? 1.0f : 0.7f));
    }
    beamSum = clamp(beamSum, 0.0f, 1.45f);
    float3 sunGold = mix(c.cSec, c.cMetal, 0.62f);
    if (!c.isDark) {
        col = mix(col, mix(sunGold, float3(1.0f, 0.96f, 0.84f), 0.52f), beamSum * (0.30f + 0.36f * c.energy));
    } else {
        col += sunGold * beamSum * (0.34f + 0.46f * c.energy);
        col += float3(1.0f, 0.92f, 0.72f) * sq(beamSum) * (0.14f + 0.22f * c.energy);
    }

    float2 dp = c.p * 12.0f - float2(cos(beamAngle), sin(beamAngle)) * c.t * 0.9f - float2(0.0f, c.t * 0.55f);
    float2 cell = floor(dp);
    float2 loc = fract(dp) - 0.5f;
    float rnd = hash21(cell + 7.1f);
    if (rnd > 0.64f) {
        float2 off = (hash22(cell + 19.3f) - 0.5f) * 0.6f;
        float d = length(loc - off);
        float mote = sstep(0.14f, 0.0f, d) * (0.4f + 0.6f * sin(c.t * 4.2f + rnd * 30.0f));
        col += float3(1.0f, 0.93f, 0.72f) * mote * (0.25f + beamSum * 0.95f) * (0.25f + 0.95f * c.energy);
    }
    return finishCard(col, c, u);
}

// 5. MONTEREY DAWN: 5-Layer Velvet Canyon Waves
fragment float4 motif_monterey(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float2 wp = rot2(c.p, -0.18f + sin(c.seedA.x) * 0.12f);
    float3 col = c.isDark
        ? mix(float3(0.05f, 0.03f, 0.10f), c.cPrimS * 0.55f, sstep(-0.5f, 0.5f, wp.y))
        : mix(float3(0.98f, 0.94f, 0.98f), c.cPrimL * 0.62f + float3(0.38f), sstep(-0.5f, 0.5f, wp.y));

    for (int i = 0; i < 5; i++) {
        float fi = float(i);
        float speed = (0.45f + fi * 0.16f) * c.seedA.y;
        float yBase = -0.34f + fi * 0.17f;
        float wave = sin(wp.x * (1.7f + fi * 0.28f) + c.t * speed + c.seedA.z + fi * 1.15f) * (0.11f + 0.05f * c.energy)
                   + cos(wp.x * (0.95f + fi * 0.2f) - c.t * speed * 0.75f + c.seedA.w) * (0.06f + 0.03f * c.energy);
        float edge = wp.y - (yBase + wave);
        float mask = sstep(-0.025f, 0.015f, edge);
        float rim = exp(-sq(edge * 26.0f));
        float gradDown = clamp(edge * 2.2f, 0.0f, 1.0f);

        float3 layerTop, layerBot;
        if (i == 0) { layerTop = c.cPrimL; layerBot = c.cPrim; }
        else if (i == 1) { layerTop = c.cPrim; layerBot = c.cPrimS; }
        else if (i == 2) { layerTop = c.cSec; layerBot = c.cPrimS; }
        else if (i == 3) { layerTop = mix(c.cSec, c.cHigh, 0.45f); layerBot = c.cSecS; }
        else { layerTop = c.cHigh; layerBot = c.cSec; }

        float3 layerCol = mix(layerTop, layerBot, gradDown * (c.isDark ? 0.78f : 0.62f));
        if (c.isDark) layerCol *= (0.72f + fi * 0.07f);
        col = mix(col, layerCol, mask);
        float3 rimCol = mix(layerTop, float3(1.0f, 0.94f, 0.96f), c.isDark ? 0.35f : 0.58f);
        col += rimCol * rim * (0.28f + 0.42f * c.energy) * (c.isDark ? 0.85f : 0.55f);
    }
    return finishCard(col, c, u);
}

// 6. THOUSAND-LI LANDSCAPE: 4-Layer Mineral Mountains + Valley Mist + Gold Crests
fragment float4 motif_landscape(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float wind = (c.seedA.y >= 0.0f) ? 1.0f : -1.0f;
    float3 col = c.isDark
        ? mix(float3(0.035f, 0.065f, 0.088f), c.cPrimS * 0.48f, sstep(-0.5f, 0.4f, c.p.y))
        : mix(float3(0.95f, 0.935f, 0.875f), mix(c.cPrimL, float3(0.94f, 0.92f, 0.85f), 0.65f), sstep(-0.5f, 0.4f, c.p.y));

    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float px = c.p.x * (1.8f + fi * 0.45f) + fi * 2.7f + c.seedA.z * 0.35f - c.drift.x * (0.12f + fi * 0.08f);
        float peak1 = 1.0f - abs(sin(px * 1.15f + fi * 1.4f));
        float peak2 = 1.0f - abs(sin(px * 2.35f - fi * 0.9f + 1.2f));
        float ridgeH = -0.26f + fi * 0.16f - (peak1 * 0.17f + peak2 * 0.075f) * (1.0f - fi * 0.08f);
        float d = c.p.y - ridgeH;

        float mtnMask = sstep(-0.012f, 0.012f, d);
        float crest = exp(-sq(d * 42.0f));
        float slope = clamp(d * 3.0f, 0.0f, 1.0f);

        float3 mTop = (i % 2 == 0) ? c.cPrim : c.cSec;
        float3 mBot = (i % 2 == 0) ? c.cPrimS : c.cSecS;
        if (!c.isDark) {
            mTop = mix(mTop, float3(0.92f, 0.93f, 0.88f), (3.0f - fi) * 0.12f);
        } else {
            mTop *= (0.68f + fi * 0.10f);
            mBot *= (0.48f + fi * 0.10f);
        }
        col = mix(col, mix(mTop, mBot, slope * 0.72f), mtnMask);
        col = mix(col, c.cMetal, crest * (0.35f + 0.50f * c.energy));

        float2 mistCoord = float2(c.p.x * (2.0f + fi * 0.5f) - c.t * wind * (0.28f + fi * 0.11f) - c.drift.x * 0.45f, c.p.y * 3.8f + fi * 2.3f);
        float mistNoise = fbm(mistCoord + float2(fbm(mistCoord * 1.3f + c.t * 0.12f), 0.0f));
        float mistBand = exp(-sq((c.p.y - (ridgeH + 0.14f)) * 5.2f)) * sstep(0.32f, 0.78f, mistNoise);
        float3 mistCol = c.isDark ? mix(c.cPrimL, c.cMetal, 0.25f) : float3(0.975f, 0.962f, 0.92f);
        col = mix(col, mistCol, mistBand * (0.42f + 0.34f * c.energy) * (c.isDark ? 0.52f : 0.82f));
    }
    return finishCard(col, c, u);
}

// 7. INK & XUAN: Sumi Ink Diffusion on Xuan Paper
fragment float4 motif_ink(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float grain = (noise2(c.p * 42.0f) * 0.6f + noise2(c.p * float2(18.0f, 95.0f)) * 0.4f) - 0.5f;
    float2 drop1 = (c.entry - 0.5f) * float2(c.aspect, 1.0f);
    float2 drop2 = (c.seedB.xy - 0.5f) * float2(c.aspect * 0.7f, 0.7f);

    float2 warp = float2(
        fbm(c.p * 2.2f - c.drift * 0.45f + c.seedA.z),
        fbm(c.p * 2.2f + float2(6.4f, 2.1f) + float2(c.drift.y, c.drift.x) * 0.38f + c.seedA.w)
    );
    float2 wp = c.p + (warp - 0.5f) * (0.48f + 0.32f * c.energy);
    float tendril = fbm(wp * 3.2f - c.drift * 0.55f);

    float r1 = length(wp - drop1);
    float r2 = length(wp - drop2);
    float spread1 = 0.38f + 0.62f * sstep(0.0f, 1.0f, c.pulse) * c.energy + 0.25f * c.energy;
    float bloom1 = sstep(spread1 + 0.35f, 0.04f, r1 - tendril * 0.38f);
    float bloom2 = sstep(0.72f, 0.08f, r2 - tendril * 0.42f);
    float inkDensity = clamp(max(bloom1 * (0.45f + 0.75f * c.energy), bloom2 * 0.85f) + (tendril - 0.45f) * 0.45f, 0.0f, 1.0f);
    float inkRing = pow(max(0.0001f, 1.0f - abs(sin((inkDensity * 3.8f + warp.x * 2.2f + c.t * 0.35f) * 3.14159f))), 9.0f);

    float3 col;
    if (!c.isDark) {
        float3 paper = float3(0.962f, 0.956f, 0.940f) + grain * 0.032f;
        col = mix(paper, c.cPrimL, sstep(0.10f, 0.48f, inkDensity) * 0.72f);
        col = mix(col, c.cSec, sstep(0.32f, 0.68f, inkDensity) * 0.80f);
        col = mix(col, c.cPrim, sstep(0.50f, 0.84f, inkDensity) * 0.90f);
        col = mix(col, c.cPrimS, sstep(0.72f, 0.96f, inkDensity) * 0.92f);
        col = mix(col, c.cMetal, inkRing * (0.30f + 0.58f * c.energy) * sstep(0.25f, 0.7f, inkDensity));
    } else {
        float3 stone = float3(0.038f, 0.044f, 0.056f) + grain * 0.022f;
        col = mix(stone, c.cSecS, sstep(0.12f, 0.50f, inkDensity) * 0.85f);
        col = mix(col, c.cPrimS, sstep(0.35f, 0.72f, inkDensity) * 0.88f);
        col = mix(col, c.cPrim, sstep(0.58f, 0.92f, inkDensity) * 0.82f);
        col += c.cPrimL * sstep(0.78f, 0.98f, inkDensity) * 0.25f;
        col += c.cMetal * inkRing * (0.35f + 0.72f * c.energy) * sstep(0.2f, 0.8f, inkDensity);
    }
    return finishCard(col, c, u);
}

// 8. GILDED GINKGO: Autumn Bokeh + 3D Tumbling SDF Ginkgo Leaves
inline float ginkgoLeaf(float2 q, float R, float tumble) {
    q.x /= mix(0.38f, 1.0f, 0.5f + 0.5f * cos(tumble));
    float r = length(q);
    float ang = atan2(q.x, q.y + 0.00001f);
    float notch = 0.16f * exp(-sq(ang * 7.2f));
    float ripple = 0.035f * cos(ang * 10.0f);
    float edgeR = R * (1.0f - notch + ripple);
    float fanMask = sstep(edgeR + 0.008f, edgeR - 0.008f, r)
                  * sstep(1.02f, 0.86f, abs(ang))
                  * sstep(-0.01f, 0.015f, q.y);
    float stem = sstep(0.011f, 0.003f, abs(q.x - q.y * q.y * 1.1f))
               * sstep(-R * 0.55f, -R * 0.45f, q.y)
               * sstep(0.01f, -0.01f, q.y);
    return clamp(max(fanMask, stem), 0.0f, 1.0f);
}

fragment float4 motif_ginkgo(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float windDir = (c.seedA.y >= 0.0f) ? 1.0f : -1.0f;
    float2 bp = c.p * 1.4f - c.drift * 0.45f;
    float f = fbm(bp + float2(fbm(bp + c.seedA.z), fbm(bp + c.seedA.w)));

    float3 col;
    if (!c.isDark) {
        col = mix(float3(0.985f, 0.955f, 0.89f), c.cPrimL, sstep(0.20f, 0.78f, f) * 0.72f);
        col = mix(col, c.cSec, sstep(0.45f, 0.90f, fbm(bp * 1.5f + 3.1f)) * 0.52f);
    } else {
        col = mix(float3(0.065f, 0.038f, 0.042f), c.cSecS * 0.65f, sstep(0.18f, 0.75f, f) * 0.85f);
        col = mix(col, c.cPrimS * 0.85f, sstep(0.42f, 0.88f, fbm(bp * 1.4f + 2.2f)) * 0.75f);
    }

    for (int b = 0; b < 5; b++) {
        float fb = float(b);
        float2 orb = float2(
            sin(fb * 2.3f + c.seedA.z + c.t * 0.25f * windDir) * c.aspect * 0.45f,
            cos(fb * 1.9f + c.seedA.w + c.t * 0.20f) * 0.42f
        );
        float bokeh = sstep(0.32f, 0.02f, length(c.p - orb)) * (0.20f + 0.18f * c.energy);
        col += mix(c.cMetal, c.cPrimL, 0.4f) * bokeh * (c.isDark ? 0.55f : 0.45f);
    }

    for (int i = 0; i < 11; i++) {
        float fi = float(i);
        float r1 = hash11(fi * 17.3f + 1.1f);
        float r2 = hash11(fi * 31.7f + 4.7f);
        float r3 = hash11(fi * 53.1f + 9.2f);
        float speed = (0.28f + r1 * 0.34f) * (0.25f + 1.15f * c.energy);
        float lx = fract(r2 + c.t * speed * windDir * 0.55f + sin(c.t * 0.9f + fi) * 0.04f) * (c.aspect + 0.5f) - (c.aspect * 0.5f + 0.25f);
        float ly = fract(r3 + c.t * speed * 0.42f) * 1.45f - 0.72f;
        float2 lp = c.p - float2(lx, ly);
        float rotAng = r1 * 6.28f + sin(c.t * (1.1f + r2) + fi) * (0.65f + 0.65f * c.energy) + c.t * 0.4f * windDir;
        lp = rot2(lp, rotAng);

        float leafSize = 0.085f + r1 * 0.065f;
        float tumble = c.t * (1.8f + r3 * 1.6f) * c.energy + fi * 2.1f;
        float leaf = ginkgoLeaf(lp, leafSize, tumble);
        if (leaf > 0.001f) {
            float vein = 0.5f + 0.5f * sin(atan2(lp.x, lp.y + 0.00001f) * 20.0f);
            float glint = 0.5f + 0.5f * sin(tumble + 0.8f);
            float3 leafCol = mix(c.cPrim, c.cMetal, (c.isDark ? 0.48f : 0.35f) + 0.44f * glint + 0.10f * vein);
            if (c.isDark) leafCol = mix(leafCol, float3(1.0f, 0.95f, 0.74f), 0.25f * glint);
            col = mix(col, leafCol, leaf * (0.55f + 0.42f * r1) * (0.68f + 0.32f * c.energy));
        }
    }
    return finishCard(col, c, u);
}

// 9. SAKURA MIST: Iris Mist Veil + Depth-of-Field Notched Sakura Petals
inline float sakuraPetal(float2 q, float R, float flutter, float softness) {
    q.x /= mix(0.36f, 1.0f, 0.5f + 0.5f * cos(flutter));
    float2 s = float2(q.x * 1.38f, q.y);
    s.x /= mix(0.58f, 1.15f, sstep(-R, R, q.y));
    float tipNotch = 0.28f * R * exp(-sq(q.x / max(0.28f * R, 0.001f))) * sstep(0.0f, R, q.y);
    float d = length(s) - (R * 0.80f - tipNotch);
    return sstep(softness, -softness * 0.5f, d);
}

fragment float4 motif_sakura(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float wind = (c.seedA.y >= 0.0f) ? 1.0f : -1.0f;
    float2 mp = c.p * 1.35f - c.drift * 0.55f;
    float mist1 = fbm(mp + float2(fbm(mp + c.seedA.z), fbm(mp + c.seedA.w)));
    float mist2 = fbm(mp * 1.6f - float2(c.t * 0.25f * wind, -c.t * 0.12f));

    float3 col;
    if (!c.isDark) {
        col = mix(float3(0.992f, 0.955f, 0.972f), c.cPrimL, sstep(0.18f, 0.78f, mist1) * 0.65f);
        col = mix(col, c.cSec, sstep(0.38f, 0.88f, mist2) * 0.45f);
        col = mix(col, float3(1.0f, 0.97f, 0.98f), sstep(0.55f, 0.92f, mist1 * mist2 * 1.8f) * 0.55f);
    } else {
        col = mix(float3(0.052f, 0.045f, 0.095f), c.cSecS * 0.78f, sstep(0.15f, 0.76f, mist2) * 0.85f);
        col = mix(col, c.cPrimS * 0.82f, sstep(0.32f, 0.86f, mist1) * 0.78f);
        col += c.cMetal * sstep(0.62f, 0.95f, mist1 * mist2 * 1.9f) * (0.18f + 0.18f * c.energy);
    }

    for (int i = 0; i < 14; i++) {
        float fi = float(i);
        float r1 = hash11(fi * 19.1f + 2.3f);
        float r2 = hash11(fi * 37.7f + 5.9f);
        float r3 = hash11(fi * 61.3f + 8.1f);
        bool isNear = i >= 7;
        float depth = isNear ? (0.75f + 0.25f * r1) : (0.38f + 0.28f * r1);
        float speed = (0.34f + depth * 0.42f) * (0.22f + 1.25f * c.energy);
        float px = fract(r2 + c.t * speed * wind * 0.65f + sin(c.t * 1.2f + fi) * 0.05f) * (c.aspect + 0.5f) - (c.aspect * 0.5f + 0.25f);
        float py = fract(r3 + c.t * speed * 0.36f + cos(c.t * 0.9f + fi * 1.5f) * 0.04f) * 1.45f - 0.72f;
        float2 pp = c.p - float2(px, py);
        pp = rot2(pp, r1 * 6.28f + c.t * (0.7f + r2 * 0.8f) * wind + sin(c.t * 1.6f + fi) * 0.5f);

        float radius = 0.042f + depth * 0.042f;
        float softness = isNear ? 0.005f : 0.016f;
        float flutter = c.t * (2.4f + r3 * 2.0f) * c.energy + fi * 1.7f;
        float petal = sakuraPetal(pp, radius, flutter, softness);
        if (petal > 0.001f) {
            float3 pCol = c.isDark
                ? mix(c.cPrim, float3(1.0f, 0.94f, 0.97f), 0.35f + 0.35f * depth)
                : mix(c.cPrim, float3(1.0f, 0.93f, 0.96f), 0.52f + 0.28f * depth);
            col = mix(col, pCol, petal * (isNear ? 0.88f : 0.46f) * (0.65f + 0.35f * c.energy));
        }
    }
    return finishCard(col, c, u);
}

// 10. ARCTIC AURORA: Vertical Ray-Streak Polar Aurora Curtains
fragment float4 motif_aurora(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float wind = (c.seedA.y >= 0.0f) ? 1.0f : -1.0f;
    float3 col = c.isDark
        ? mix(float3(0.016f, 0.032f, 0.068f), c.cSecS * 0.36f, sstep(0.5f, -0.5f, c.p.y))
        : mix(float3(0.93f, 0.98f, 0.995f), mix(c.cPrimL, c.cSec, 0.38f) * 0.42f + float3(0.58f), sstep(0.5f, -0.5f, c.p.y));

    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float drift = c.t * (0.42f + fi * 0.16f) * wind + c.drift.x * 0.45f;
        float curveY = -0.05f + fi * 0.14f
                     + sin(c.p.x * (1.8f + fi * 0.55f) - drift * 1.3f + c.seedA.z + fi * 2.0f) * (0.13f + 0.07f * c.energy)
                     + (noise2(float2(c.p.x * 1.5f - drift, fi * 4.1f)) - 0.5f) * 0.18f;
        float dy = c.p.y - curveY;

        float rays = fbm(float2(c.p.x * (7.2f + fi * 2.2f) - drift * 2.1f, c.p.y * 1.15f - c.t * 0.35f + fi * 3.3f));
        float fineRays = 0.5f + 0.5f * sin(c.p.x * (24.0f + fi * 7.0f) - drift * 4.5f + rays * 6.0f);
        float streak = pow(max(0.0001f, rays * (0.65f + 0.35f * fineRays)), 1.55f);

        float lowerRim = exp(-sq(dy * 14.0f));
        float upperCurtain = exp(-max(0.0f, -dy) * (3.2f - 0.8f * c.energy)) * sstep(0.08f, -0.02f, dy);
        float curtain = (lowerRim * 0.85f + upperCurtain * 0.95f) * streak * (0.65f + 0.85f * c.energy);
        float vertMix = clamp(-dy * 2.4f, 0.0f, 1.0f);
        float3 auroraCol = mix(mix(c.cPrim, c.cHigh, 0.45f), c.cSec, vertMix);

        if (!c.isDark) {
            col = mix(col, auroraCol, clamp(curtain * 0.72f, 0.0f, 0.86f));
            col += float3(0.92f, 1.0f, 1.0f) * lowerRim * streak * 0.25f * c.energy;
        } else {
            col += auroraCol * curtain * 0.88f;
            col += mix(c.cHigh, c.cMetal, 0.45f) * lowerRim * streak * (0.38f + 0.55f * c.energy);
        }
    }

    float2 st = c.p * 18.0f;
    float2 cell = floor(st);
    float2 loc = fract(st) - 0.5f;
    float rnd = hash21(cell + 3.7f);
    if (rnd > 0.82f) {
        float2 off = (hash22(cell + 11.2f) - 0.5f) * 0.65f;
        float star = sstep(0.11f, 0.0f, length(loc - off)) * (0.45f + 0.55f * sin(c.t * 4.5f + rnd * 50.0f));
        col += (c.isDark ? float3(0.92f, 0.98f, 1.0f) : c.cPrimS) * star * (c.isDark ? (0.45f + 0.55f * c.energy) : 0.22f);
    }
    return finishCard(col, c, u);
}

// 11. CELESTIAL INDIGO: Rotating Astrolabe Rings + Shooting Stars
fragment float4 motif_celestial(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float2 np = c.p * 1.5f - c.drift * 0.35f;
    float neb = fbm(np + float2(fbm(np + c.seedA.z), fbm(np + c.seedA.w)));

    float3 col;
    if (!c.isDark) {
        col = mix(float3(0.935f, 0.955f, 0.992f), c.cPrimL, sstep(0.18f, 0.78f, neb) * 0.78f);
        col = mix(col, c.cPrim, sstep(0.45f, 0.90f, neb) * 0.62f);
    } else {
        col = mix(float3(0.022f, 0.032f, 0.078f), c.cPrimS * 0.75f, sstep(0.16f, 0.76f, neb) * 0.90f);
        col = mix(col, c.cPrim * 0.58f, sstep(0.48f, 0.92f, neb) * 0.68f);
    }

    float2 center = float2(sin(c.seedA.z) * 0.16f, cos(c.seedA.w) * 0.08f);
    float2 ap = c.p - center;
    float r = length(ap);
    float ang = atan2(ap.y, ap.x + 0.00001f);
    float3 goldCol = mix(c.cSec, c.cMetal, 0.62f);

    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float rad = 0.24f + fi * 0.22f;
        float dirSign = (i % 2 == 0) ? 1.0f : -1.0f;
        float ringRot = ang + c.t * (0.45f - fi * 0.12f) * c.seedA.y * dirSign * (0.25f + 1.15f * c.energy);
        float ringLine = sstep(0.0085f, 0.0018f, abs(r - rad));
        float arcFade = 0.42f + 0.58f * sstep(-0.2f, 0.85f, sin(ringRot * (1.0f + fi) + c.seedA.z));
        float tick = sstep(0.022f, 0.004f, abs(r - rad)) * sstep(0.88f, 0.97f, sin(ringRot * 36.0f)) * 0.65f;
        float nodeAng = c.t * (0.85f - fi * 0.20f) * c.seedA.y * (0.3f + 1.1f * c.energy) + fi * 2.1f + c.seedA.z;
        float2 nodePos = float2(cos(nodeAng), sin(nodeAng)) * rad;
        float node = sstep(0.028f, 0.006f, length(ap - nodePos));
        float nodeHalo = exp(-length(ap - nodePos) * 20.0f) * (0.4f + 0.6f * c.energy);

        float intensity = (ringLine * arcFade + tick) * (0.45f + 0.55f * c.energy);
        if (!c.isDark) {
            col = mix(col, goldCol, clamp(intensity * 0.82f, 0.0f, 0.92f));
            col = mix(col, mix(goldCol, float3(1.0f), 0.35f), clamp(node + nodeHalo * 0.4f, 0.0f, 1.0f));
        } else {
            col += goldCol * intensity * 0.95f;
            col += mix(goldCol, float3(1.0f, 0.97f, 0.86f), 0.5f) * (node * 0.95f + nodeHalo * 0.65f);
        }
    }

    float2 st = c.p * 16.0f;
    float2 sc = floor(st);
    float2 sl = fract(st) - 0.5f;
    float sr = hash21(sc + 13.4f);
    if (sr > 0.78f) {
        float sd = length(sl - (hash22(sc + 2.9f) - 0.5f) * 0.65f);
        float tw = 0.4f + 0.6f * sin(c.t * 4.8f + sr * 40.0f);
        col += (c.isDark ? mix(c.cMetal, float3(1.0f), 0.55f) : float3(1.0f)) * sstep(0.11f, 0.0f, sd) * tw * (0.4f + 0.6f * c.energy);
    }

    for (int m = 0; m < 2; m++) {
        float fm = float(m);
        float mAng = -0.55f + sin(c.seedA.x + fm * 1.4f) * 0.35f;
        float2 mDir = float2(cos(mAng), sin(mAng));
        float2 mNorm = float2(-mDir.y, mDir.x);
        float cycle = fract(c.t * (0.62f + fm * 0.25f) + fm * 0.52f + c.seedA.z * 0.1f);
        float2 origin = float2(-c.aspect * 0.45f + fm * 0.4f, 0.35f - fm * 0.25f);
        float2 head = origin + mDir * (cycle * 2.6f - 0.4f);
        float2 rel = c.p - head;
        float along = dot(rel, mDir);
        float perp = abs(dot(rel, mNorm));
        float tail = sstep(-0.42f, 0.0f, along) * sstep(0.025f, 0.0f, along) * exp(-perp * 85.0f);
        float headGlow = exp(-length(rel) * 32.0f);
        float vis = sin(cycle * 3.14159f) * c.energy;
        col += mix(c.cMetal, float3(1.0f, 0.97f, 0.88f), 0.6f) * (tail * 0.95f + headGlow * 1.1f) * vis;
    }
    return finishCard(col, c, u);
}

// 12. SUNSET CORAL: Sunset Sky + Perspective Ocean Swells + Golden Glitter
fragment float4 motif_ocean(VertexOut in [[stage_in]], constant MotifUniforms& u [[buffer(0)]]) {
    PaletteContext c = makeContext(in.uv, u);
    float tide = (c.seedA.y >= 0.0f) ? 1.0f : -1.0f;
    float horizon = -0.06f;
    float sunX = sin(c.seedA.x) * 0.35f;

    float3 col;
    if (c.p.y < horizon) {
        float skyH = clamp((horizon - c.p.y) / 0.55f, 0.0f, 1.0f);
        float cloud = fbm(float2(c.p.x * 2.2f - c.t * 0.22f * tide - c.drift.x * 0.4f, c.p.y * 4.5f + c.seedA.z));
        float sunDist = length(float2((c.p.x - sunX) * 0.85f, (c.p.y - horizon) * 1.6f));
        float sunGlow = exp(-sunDist * 3.2f);

        if (!c.isDark) {
            col = mix(mix(c.cMetal, c.cPrimL, 0.55f), mix(c.cSec, float3(0.92f, 0.95f, 0.98f), 0.55f), pow(max(0.0001f, skyH), 0.75f));
            col = mix(col, c.cPrim, sstep(0.35f, 0.82f, cloud) * (1.0f - skyH * 0.45f) * 0.62f);
            col += float3(1.0f, 0.92f, 0.78f) * sunGlow * (0.45f + 0.30f * c.energy);
        } else {
            col = mix(c.cPrimS * 0.95f, mix(float3(0.03f, 0.05f, 0.11f), c.cSecS * 0.55f, 0.6f), pow(max(0.0001f, skyH), 0.72f));
            col = mix(col, c.cPrim * 0.78f, sstep(0.38f, 0.85f, cloud) * (1.0f - skyH * 0.4f) * 0.65f);
            col += mix(c.cHigh, float3(1.0f, 0.90f, 0.72f), 0.5f) * sunGlow * (0.55f + 0.38f * c.energy);
        }
    } else {
        float depth = max(0.015f, c.p.y - horizon);
        float perspZ = 0.22f / depth;
        float2 waterUv = float2(c.p.x * (1.4f + perspZ * 0.55f) - c.drift.x * 0.35f, perspZ * 1.15f - c.t * (0.95f + 0.45f * c.energy));
        float w1 = sin(waterUv.y * 3.8f + sin(waterUv.x * 2.2f + c.t * 0.8f * tide) * 1.2f);
        float w2 = cos(waterUv.y * 7.2f - waterUv.x * 3.1f + c.t * 1.4f * tide + c.seedA.z);
        float ripple = fbm(waterUv * float2(1.8f, 2.4f) + float2(c.t * 0.35f * tide, 0.0f));
        float waveHeight = 0.5f + 0.28f * w1 + 0.14f * w2 + 0.22f * (ripple - 0.5f);

        float horizonMix = exp(-depth * 4.5f);
        if (!c.isDark) {
            float3 sea = mix(c.cSec, c.cSecS, clamp(depth * 1.6f, 0.0f, 1.0f));
            col = mix(sea, mix(c.cPrimL, c.cMetal, 0.5f), horizonMix * 0.72f);
            col = mix(col, c.cPrimL, sstep(0.58f, 0.92f, waveHeight) * 0.35f);
        } else {
            float3 sea = mix(c.cSecS * 0.82f, float3(0.02f, 0.05f, 0.095f), clamp(depth * 1.4f, 0.0f, 1.0f));
            col = mix(sea, c.cPrim * 0.75f, horizonMix * 0.68f);
            col = mix(col, c.cSec * 0.82f, sstep(0.55f, 0.92f, waveHeight) * 0.42f);
        }

        float sunPath = exp(-sq((c.p.x - sunX) / (0.28f + depth * 0.65f)));
        float glintField = noise2(waterUv * float2(8.5f, 4.5f) + float2(c.t * 1.8f * tide, -c.t * 1.4f));
        float sparkle = pow(max(0.0001f, glintField * (0.55f + 0.45f * w2)), 6.0f) * sunPath * (0.55f + 1.25f * c.energy);
        float crestGlint = sstep(0.76f, 0.95f, waveHeight) * sunPath * (0.35f + 0.55f * c.energy);
        float3 glitterCol = mix(c.cMetal, float3(1.0f, 0.94f, 0.82f), 0.52f);
        col += glitterCol * (sparkle * 1.85f + crestGlint * 0.65f);
    }

    float hLine = exp(-abs(c.p.y - horizon) * 34.0f);
    col += mix(c.cHigh, float3(1.0f, 0.93f, 0.82f), 0.5f) * hLine * (c.isDark ? 0.32f : 0.28f);
    return finishCard(col, c, u);
}
"""#
}

/// Observes key-window focus, visibility, occlusion, app activation, thermal state, and low-power mode
/// so the Palette Library guarantees zero animation work when unfocused or backgrounded.
final class PaletteLibraryActivityObserver: ObservableObject {
    @Published private(set) var canAnimate = false

    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var reduceMotion = false

    deinit {
        detach()
    }

    func update(window: NSWindow?, reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        if self.window !== window {
            detach()
            self.window = window
            if let window {
                attach(to: window)
            }
        }
        refresh()
    }

    func detach() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        window = nil
        if canAnimate {
            canAnimate = false
        }
    }

    private func attach(to window: NSWindow) {
        let center = NotificationCenter.default
        let windowNames: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willCloseNotification
        ]
        for name in windowNames {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                guard let self else { return }
                if note.name == NSWindow.willCloseNotification {
                    self.canAnimate = false
                    PaletteMotifMetalEngine.shared.releaseTransientCache()
                } else {
                    self.refresh()
                }
            })
        }

        let appNames: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
            ProcessInfo.thermalStateDidChangeNotification,
            Notification.Name.NSProcessInfoPowerStateDidChange
        ]
        for name in appNames {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    private func refresh() {
        let allowed = PaletteArtworkAnimationPolicy.canWindowAnimate(window: window, reduceMotion: reduceMotion)
        if canAnimate != allowed {
            canAnimate = allowed
        }
    }
}

struct PaletteLibraryWindowBridge: NSViewRepresentable {
    let observer: PaletteLibraryActivityObserver
    let reduceMotion: Bool

    func makeNSView(context: Context) -> BridgeView {
        let view = BridgeView(frame: .zero)
        view.onWindowChange = { [weak observer] window in
            observer?.update(window: window, reduceMotion: reduceMotion)
        }
        return view
    }

    func updateNSView(_ nsView: BridgeView, context: Context) {
        nsView.onWindowChange = { [weak observer] window in
            observer?.update(window: window, reduceMotion: reduceMotion)
        }
        observer.update(window: nsView.window, reduceMotion: reduceMotion)
    }

    static func dismantleNSView(_ nsView: BridgeView, coordinator: ()) {
        nsView.onWindowChange = nil
    }

    final class BridgeView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }
}

/// Mounted ONLY for the single hovered card while the Palette Library window is key, active, and visible.
/// Immediately tears down its Timer and CAMetalLayer on hover exit or window focus loss.
struct PaletteMotifLiveMetalView: NSViewRepresentable {
    let paletteID: String
    let motif: PaletteArtworkMotif
    let lightTokens: ResolvedVisualTokens
    let darkTokens: ResolvedVisualTokens
    let reduceMotion: Bool

    func makeNSView(context: Context) -> LiveMetalArtworkNSView {
        let view = LiveMetalArtworkNSView(
            paletteID: paletteID,
            motif: motif,
            lightTokens: lightTokens,
            darkTokens: darkTokens,
            reduceMotion: reduceMotion
        )
        return view
    }

    func updateNSView(_ nsView: LiveMetalArtworkNSView, context: Context) {
        nsView.configure(
            paletteID: paletteID,
            motif: motif,
            lightTokens: lightTokens,
            darkTokens: darkTokens,
            reduceMotion: reduceMotion
        )
    }

    static func dismantleNSView(_ nsView: LiveMetalArtworkNSView, coordinator: ()) {
        nsView.stopAndRelease()
    }
}

final class LiveMetalArtworkNSView: NSView {
    private var paletteID: String
    private var motif: PaletteArtworkMotif
    private var lightTokens: ResolvedVisualTokens
    private var darkTokens: ResolvedVisualTokens
    private var reduceMotion: Bool

    private var metalLayer: CAMetalLayer?
    private var frameTimer: Timer?
    private var lastTickTimestamp: CFTimeInterval = 0

    private var flowTime: Float = 0
    private var energy: Float = 0
    private var pulse: Float = 0
    private var entryUV = SIMD2<Float>(0.5, 0.5)
    private var mouseUV = SIMD2<Float>(0.5, 0.5)
    private var targetMouseUV = SIMD2<Float>(0.5, 0.5)
    private var drift = SIMD2<Float>(0, 0)
    private var seed: PaletteMotifSeed
    private var targetSeed: PaletteMotifSeed

    init(
        paletteID: String,
        motif: PaletteArtworkMotif,
        lightTokens: ResolvedVisualTokens,
        darkTokens: ResolvedVisualTokens,
        reduceMotion: Bool
    ) {
        self.paletteID = paletteID
        self.motif = motif
        self.lightTokens = lightTokens
        self.darkTokens = darkTokens
        self.reduceMotion = reduceMotion
        let resting = PaletteMotifSeed.resting(for: paletteID)
        self.seed = resting
        self.targetSeed = PaletteMotifSeed.random(preservingPhasesFrom: resting)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopAndRelease()
    }

    override var isOpaque: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func configure(
        paletteID: String,
        motif: PaletteArtworkMotif,
        lightTokens: ResolvedVisualTokens,
        darkTokens: ResolvedVisualTokens,
        reduceMotion: Bool
    ) {
        let changedPalette = self.paletteID != paletteID || self.motif != motif
        self.paletteID = paletteID
        self.motif = motif
        self.lightTokens = lightTokens
        self.darkTokens = darkTokens
        self.reduceMotion = reduceMotion

        if changedPalette {
            let resting = PaletteMotifSeed.resting(for: paletteID)
            seed = resting
            targetSeed = PaletteMotifSeed.random(preservingPhasesFrom: resting)
            flowTime = 0
            energy = 0
            pulse = 0
            drift = SIMD2<Float>(0, 0)
        }

        if window != nil {
            startIfEligible()
        }
    }

    private var hasSeededPointer = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            if bounds.width > 0, bounds.height > 0 {
                seedInitialPointer(in: window)
            }
            startIfEligible()
        } else {
            stopAndRelease()
        }
    }

    override func layout() {
        super.layout()
        updateMetalLayerGeometry()
        if let window, !hasSeededPointer, bounds.width > 0, bounds.height > 0 {
            seedInitialPointer(in: window)
            if frameTimer != nil {
                renderFrame()
            }
        }
    }

    func stopAndRelease() {
        frameTimer?.invalidate()
        frameTimer = nil
        hasSeededPointer = false
        if let metalLayer {
            metalLayer.contents = nil
            metalLayer.removeFromSuperlayer()
            self.metalLayer = nil
        }
    }

    private func seedInitialPointer(in window: NSWindow) {
        let uv = currentPointerUV(in: window)
        entryUV = uv
        mouseUV = uv
        targetMouseUV = uv
        hasSeededPointer = true
    }

    private func currentPointerUV(in window: NSWindow) -> SIMD2<Float> {
        guard bounds.width > 0, bounds.height > 0 else { return SIMD2<Float>(0.5, 0.5) }
        let local = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let nx = Float(max(0, min(1, local.x / bounds.width)))
        // NSView origin is bottom-left; shader UV origin is top-left.
        let ny = Float(max(0, min(1, 1.0 - local.y / bounds.height)))
        return SIMD2<Float>(nx, ny)
    }

    private func ensureMetalLayer() -> CAMetalLayer? {
        if let metalLayer {
            updateMetalLayerGeometry()
            return metalLayer
        }
        guard let device = PaletteMotifMetalEngine.shared.device, let hostLayer = layer else {
            return nil
        }
        let ml = CAMetalLayer()
        ml.device = device
        ml.pixelFormat = .bgra8Unorm
        ml.framebufferOnly = true
        ml.maximumDrawableCount = 2
        ml.presentsWithTransaction = false
        ml.isOpaque = true
        hostLayer.addSublayer(ml)
        self.metalLayer = ml
        updateMetalLayerGeometry()
        return ml
    }

    private func updateMetalLayerGeometry() {
        guard let metalLayer else { return }
        let scale = min(window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0, 2.0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        metalLayer.contentsScale = scale
        let pixelW = max(2, Int((bounds.width * scale).rounded()))
        let pixelH = max(2, Int((bounds.height * scale).rounded()))
        let targetSize = CGSize(width: pixelW, height: pixelH)
        if metalLayer.drawableSize != targetSize {
            metalLayer.drawableSize = targetSize
        }
        CATransaction.commit()
    }

    private func startIfEligible() {
        guard PaletteMotifMetalEngine.shared.isAvailable,
              PaletteArtworkAnimationPolicy.canWindowAnimate(window: window, reduceMotion: reduceMotion) else {
            stopAndRelease()
            return
        }
        guard ensureMetalLayer() != nil else { return }
        if frameTimer == nil {
            lastTickTimestamp = CACurrentMediaTime()
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 45.0, repeats: true) { [weak self] _ in
                self?.tick()
            }
            timer.tolerance = 0.004
            RunLoop.main.add(timer, forMode: .common)
            frameTimer = timer
            renderFrame()
        }
    }

    private func tick() {
        guard let window,
              PaletteArtworkAnimationPolicy.canWindowAnimate(window: window, reduceMotion: reduceMotion) else {
            stopAndRelease()
            return
        }
        let now = CACurrentMediaTime()
        let dt = Float(min(max(now - lastTickTimestamp, 0.001), 0.05))
        lastTickTimestamp = now

        targetMouseUV = currentPointerUV(in: window)
        let mouseBlend = min(Float(1.0), dt * 10.0)
        mouseUV += (targetMouseUV - mouseUV) * mouseBlend

        let seedBlend = min(Float(1.0), dt * 2.6)
        seed.flowAngle += (targetSeed.flowAngle - seed.flowAngle) * seedBlend
        seed.spinDir += (targetSeed.spinDir - seed.spinDir) * seedBlend
        seed.focusX += (targetSeed.focusX - seed.focusX) * seedBlend
        seed.focusY += (targetSeed.focusY - seed.focusY) * seedBlend
        seed.scaleMod += (targetSeed.scaleMod - seed.scaleMod) * seedBlend
        seed.speedMod += (targetSeed.speedMod - seed.speedMod) * seedBlend

        energy = min(1.0, energy + dt * 3.6)
        pulse = min(1.0, pulse + dt * 1.1)

        let vel = (0.14 + 1.02 * energy) * seed.speedMod
        flowTime += dt * vel
        drift.x += cos(seed.flowAngle) * dt * 0.48 * energy * seed.speedMod
        drift.y += sin(seed.flowAngle) * dt * 0.48 * energy * seed.speedMod

        renderFrame()
    }

    private func renderFrame() {
        autoreleasepool {
            guard let metalLayer,
                  metalLayer.drawableSize.width >= 2,
                  metalLayer.drawableSize.height >= 2,
                  let commandQueue = PaletteMotifMetalEngine.shared.commandQueue,
                  let pipeline = PaletteMotifMetalEngine.shared.pipeline(for: motif),
                  let drawable = metalLayer.nextDrawable(),
                  let commandBuffer = commandQueue.makeCommandBuffer() else {
                return
            }

            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store

            var uniforms = PaletteMotifMetalEngine.makeUniforms(
                width: Float(metalLayer.drawableSize.width),
                height: Float(metalLayer.drawableSize.height),
                time: flowTime,
                energy: energy,
                pulse: pulse,
                entry: entryUV,
                mouse: mouseUV,
                drift: drift,
                seed: seed,
                light: lightTokens,
                dark: darkTokens
            )

            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<PaletteMotifUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}
