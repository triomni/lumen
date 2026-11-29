import Foundation
import AppKit
import simd

enum EnvironmentPreset: String, CaseIterable, Identifiable {
    case studio, softbox, daylight, sunset, neon, overcast

    var id: String { rawValue }

    var title: String {
        switch self {
        case .studio: return "Studio"
        case .softbox: return "Lichtbox"
        case .daylight: return "Tageslicht"
        case .sunset: return "Abendrot"
        case .neon: return "Neon"
        case .overcast: return "Bewölkt"
        }
    }
}

/// Procedurally generated HDR lighting environments (equirectangular, Radiance .hdr).
enum EnvironmentLibrary {
    private static var urlCache: [String: URL] = [:]
    private static var thumbCache: [EnvironmentPreset: NSImage] = [:]
    private static let version = "v4"

    // MARK: Public

    /// Lighting environment (with all light sources).
    static func url(for preset: EnvironmentPreset) -> URL { hdrURL(preset, lights: true) }

    /// Visible backdrop: studio-style presets hide their softboxes so they don't glare behind the model.
    static func backgroundURL(for preset: EnvironmentPreset) -> URL {
        switch preset {
        case .studio, .softbox, .neon: return hdrURL(preset, lights: false)
        default: return hdrURL(preset, lights: true)
        }
    }

    private static func hdrURL(_ preset: EnvironmentPreset, lights: Bool) -> URL {
        let key = preset.rawValue + (lights ? "" : "-backdrop")
        if let u = urlCache[key] { return u }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lumen/Environments-\(version)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(key).hdr")
        if !FileManager.default.fileExists(atPath: url.path) {
            let w = 1024, h = 512
            let px = render(preset, width: w, height: h, lights: lights)
            try? writeHDR(px, width: w, height: h, to: url)
        }
        urlCache[key] = url
        return url
    }

    /// Chrome-ball preview of an environment.
    static func thumbnail(for preset: EnvironmentPreset) -> NSImage {
        if let t = thumbCache[preset] { return t }
        let img = chromeBall(size: 120) { radiance(preset, $0) }
        thumbCache[preset] = img
        return img
    }

    static func thumbnail(forImageAt url: URL) -> NSImage? {
        guard let cg = ImageLoader.cgImage(url: url) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 60, height: 30))
    }

    /// A soft vertical gradient sphere used as background.
    static func gradientBackground(_ color: NSColor) -> CGImage? {
        let c = color.usingColorSpace(.sRGB) ?? color
        let base = SIMD3<Float>(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent))
        let top = simd_mix(base * 1.35, SIMD3(repeating: 1), SIMD3(repeating: 0.08))
        let bottom = base * 0.28
        let w = 64, h = 256
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            let v = Float(y) / Float(h - 1)
            let t = smoothstep(0.2, 0.85, v)
            let col = simd_clamp(simd_mix(top, bottom, SIMD3(repeating: t)), SIMD3(repeating: 0), SIMD3(repeating: 1))
            for x in 0..<w {
                let i = (y * w + x) * 4
                bytes[i] = UInt8(col.x * 255); bytes[i + 1] = UInt8(col.y * 255); bytes[i + 2] = UInt8(col.z * 255)
            }
        }
        return makeImage(bytes, w, h)
    }

    // MARK: Radiance model

    private struct Box {
        let dir: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>
        let hw: Float, hh: Float
        let color: SIMD3<Float>

        init(az: Float, el: Float, w: Float, h: Float, color: SIMD3<Float>) {
            dir = EnvironmentLibrary.direction(az: az, el: el)
            var r = simd_cross(SIMD3<Float>(0, 1, 0), dir)
            if simd_length(r) < 1e-3 { r = SIMD3(1, 0, 0) }
            right = simd_normalize(r)
            up = simd_cross(dir, right)
            hw = w; hh = h
            self.color = color
        }

        func eval(_ d: SIMD3<Float>) -> SIMD3<Float> {
            let c = simd_dot(d, dir)
            guard c > 0.05 else { return .zero }
            let x = abs(simd_dot(d, right) / c), y = abs(simd_dot(d, up) / c)
            let fx = 1 - smoothstep(hw * 0.75, hw, x)
            let fy = 1 - smoothstep(hh * 0.75, hh, y)
            return color * fx * fy
        }
    }

    static func direction(az: Float, el: Float) -> SIMD3<Float> {
        let a = az * .pi / 180, e = el * .pi / 180
        return SIMD3(sin(a) * cos(e), sin(e), cos(a) * cos(e))
    }

    private static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - e0) / (e1 - e0)))
        return t * t * (3 - 2 * t)
    }

    private static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        a + (b - a) * t
    }

    private static func sun(_ d: SIMD3<Float>, dir: SIMD3<Float>, radiusDeg: Float, color: SIMD3<Float>,
                            disk: Float, glow: Float, glowFalloff: Float) -> SIMD3<Float> {
        let angle = acos(max(-1, min(1, simd_dot(d, dir))))
        let r = radiusDeg * .pi / 180
        let core = 1 - smoothstep(r * 0.8, r, angle)
        return color * (disk * core + glow * exp(-angle * glowFalloff))
    }

    private static let studioBoxes: [Box] = [
        Box(az: -50, el: 32, w: 0.55, h: 0.7, color: SIMD3(1.0, 0.97, 0.93) * 7.0),
        Box(az: 58, el: 14, w: 0.4, h: 0.6, color: SIMD3(0.95, 0.97, 1.0) * 2.0),
        Box(az: 0, el: 82, w: 0.75, h: 0.3, color: SIMD3(repeating: 3.5)),
        Box(az: 160, el: 22, w: 0.12, h: 0.8, color: SIMD3(repeating: 5.0)),
        Box(az: -150, el: 22, w: 0.12, h: 0.8, color: SIMD3(repeating: 3.0))
    ]
    private static let softBoxes: [Box] = [
        Box(az: 0, el: 80, w: 0.9, h: 0.9, color: SIMD3(repeating: 3.2)),
        Box(az: -70, el: 20, w: 0.6, h: 0.8, color: SIMD3(repeating: 1.8)),
        Box(az: 70, el: 20, w: 0.6, h: 0.8, color: SIMD3(repeating: 1.6))
    ]
    private static let neonBoxes: [Box] = [
        Box(az: -65, el: 15, w: 0.07, h: 1.3, color: SIMD3(0.1, 0.75, 1.0) * 9),
        Box(az: 65, el: 15, w: 0.07, h: 1.3, color: SIMD3(1.0, 0.12, 0.6) * 9),
        Box(az: 0, el: 80, w: 0.5, h: 0.12, color: SIMD3(0.45, 0.3, 1.0) * 2.5),
        Box(az: 180, el: 8, w: 0.6, h: 0.05, color: SIMD3(1.0, 0.5, 0.1) * 5)
    ]
    private static let daySun = direction(az: -50, el: 42)
    private static let sunsetSun = direction(az: -60, el: 4)

    static func radiance(_ p: EnvironmentPreset, _ d: SIMD3<Float>, lights: Bool = true) -> SIMD3<Float> {
        let y = d.y
        let horizon = smoothstep(-0.04, 0.02, y)
        switch p {
        case .studio:
            let wall = mix(SIMD3(0.04, 0.042, 0.048), SIMD3(0.17, 0.175, 0.19), smoothstep(-0.05, 0.9, y))
            let floor = SIMD3<Float>(repeating: 0.03)
            var c = mix(floor, wall, horizon)
            if lights { for b in studioBoxes { c += b.eval(d) } }
            return c
        case .softbox:
            let wall = mix(SIMD3(0.55, 0.55, 0.57), SIMD3(1.0, 1.0, 1.02), smoothstep(-0.2, 0.8, y))
            var c = mix(SIMD3(repeating: 0.5), wall, horizon)
            if lights { for b in softBoxes { c += b.eval(d) } }
            return c
        case .daylight:
            let t = max(y, 0)
            let sky = mix(SIMD3(0.75, 0.85, 1.0) * 1.6, SIMD3(0.18, 0.38, 0.85) * 1.1, pow(t, 0.5))
            let ground = SIMD3<Float>(0.24, 0.21, 0.17) * 0.55
            var c = mix(ground, sky, horizon)
            c += sun(d, dir: daySun, radiusDeg: 1.2, color: SIMD3(1.0, 0.95, 0.86), disk: 1500, glow: 1.4, glowFalloff: 9)
            return c
        case .sunset:
            let t = max(y, 0)
            let sky = mix(SIMD3(1.0, 0.42, 0.16) * 2.2, SIMD3(0.1, 0.13, 0.32) * 0.8, pow(t, 0.35))
            let ground = SIMD3<Float>(0.06, 0.045, 0.04)
            var c = mix(ground, sky, horizon)
            c += sun(d, dir: sunsetSun, radiusDeg: 1.5, color: SIMD3(1.0, 0.55, 0.25), disk: 700, glow: 3.0, glowFalloff: 4)
            return c
        case .neon:
            var c = mix(SIMD3(repeating: 0.004), SIMD3(0.008, 0.008, 0.016), horizon)
            if lights { for b in neonBoxes { c += b.eval(d) } }
            return c
        case .overcast:
            let t = max(y, 0)
            let sky = mix(SIMD3(0.78, 0.8, 0.84) * 1.1, SIMD3(0.92, 0.94, 0.97) * 1.6, t)
            return mix(SIMD3(0.24, 0.24, 0.23), sky, horizon)
        }
    }

    // MARK: Rendering

    private static func render(_ p: EnvironmentPreset, width w: Int, height h: Int, lights: Bool) -> [SIMD3<Float>] {
        var px = [SIMD3<Float>](repeating: .zero, count: w * h)
        px.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: h) { y in
                let v = (Float(y) + 0.5) / Float(h)
                let theta = (0.5 - v) * .pi
                for x in 0..<w {
                    let u = (Float(x) + 0.5) / Float(w)
                    let phi = (u - 0.5) * 2 * .pi
                    let d = SIMD3<Float>(cos(theta) * sin(phi), sin(theta), -cos(theta) * cos(phi))
                    base[y * w + x] = radiance(p, d, lights: lights)
                }
            }
        }
        return px
    }

    private static func writeHDR(_ px: [SIMD3<Float>], width: Int, height: Int, to url: URL) throws {
        var out = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(height) +X \(width)\n".utf8)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<px.count {
            let c = simd_max(px[i], SIMD3(repeating: 0))
            let v = max(c.x, max(c.y, c.z))
            guard v > 1e-32 else { continue }
            let (m, e) = frexp(v)
            let s = m * 256 / v
            bytes[i * 4] = UInt8(min(255, c.x * s))
            bytes[i * 4 + 1] = UInt8(min(255, c.y * s))
            bytes[i * 4 + 2] = UInt8(min(255, c.z * s))
            bytes[i * 4 + 3] = UInt8(clamping: e + 128)
        }
        out.append(contentsOf: bytes)
        try out.write(to: url, options: .atomic)
    }

    private static func chromeBall(size: Int, _ env: (SIMD3<Float>) -> SIMD3<Float>) -> NSImage {
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        for j in 0..<size {
            for i in 0..<size {
                let x = (Float(i) + 0.5) / Float(size) * 2 - 1
                let y = 1 - (Float(j) + 0.5) / Float(size) * 2
                let r2 = x * x + y * y
                guard r2 < 1 else { continue }
                let n = SIMD3<Float>(x, y, sqrt(1 - r2))
                let v = SIMD3<Float>(0, 0, -1)
                let refl = v - 2 * simd_dot(v, n) * n
                var c = env(simd_normalize(refl)) * 0.9 + env(n) * 0.1
                // ACES-like tone mapping + gamma
                c = (c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14)
                c = simd_clamp(c, SIMD3(repeating: 0), SIMD3(repeating: 1))
                let g = SIMD3<Float>(pow(c.x, 1 / 2.2), pow(c.y, 1 / 2.2), pow(c.z, 1 / 2.2))
                let alpha = max(0, min(1, (1 - sqrt(r2)) * Float(size) / 2))
                let k = (j * size + i) * 4
                bytes[k] = UInt8(g.x * 255 * alpha)
                bytes[k + 1] = UInt8(g.y * 255 * alpha)
                bytes[k + 2] = UInt8(g.z * 255 * alpha)
                bytes[k + 3] = UInt8(alpha * 255)
            }
        }
        guard let cg = makeImage(bytes, size, size) else { return NSImage() }
        return NSImage(cgImage: cg, size: NSSize(width: size / 2, height: size / 2))
    }

    private static func makeImage(_ bytes: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        let data = Data(bytes) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Approximate RGB of a black body (for the UI swatch).
func kelvinColor(_ kelvin: Double) -> NSColor {
    let t = kelvin / 100
    var r: Double, g: Double, b: Double
    if t <= 66 {
        r = 255
        g = 99.4708025861 * log(t) - 161.1195681661
        b = t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
    } else {
        r = 329.698727446 * pow(t - 60, -0.1332047592)
        g = 288.1221695283 * pow(t - 60, -0.0755148492)
        b = 255
    }
    func c(_ v: Double) -> CGFloat { CGFloat(max(0, min(255, v)) / 255) }
    return NSColor(srgbRed: c(r), green: c(g), blue: c(b), alpha: 1)
}
