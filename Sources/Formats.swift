import Foundation
import SceneKit
import AppKit
import ImageIO
import Compression
import simd

// MARK: - Supported formats

enum ModelFormat {
    static let sceneKit = ["scn", "scnz", "dae"]
    static let modelIO = ["usdz", "usd", "usda", "usdc", "obj", "stl", "ply", "abc"]
    static let custom = ["gltf", "glb", "fbx", "3mf", "3ds", "off"]
    static var all: [String] { modelIO + custom + sceneKit }

    static let chips = ["USDZ", "USD", "glTF", "GLB", "FBX", "OBJ", "STL", "PLY",
                        "DAE", "3MF", "3DS", "OFF", "ABC", "SCN"]

    static func displayName(for ext: String) -> String {
        switch ext.lowercased() {
        case "gltf": return "glTF"
        case "glb": return "GLB"
        case "usdz": return "USDZ"
        case "usd", "usda", "usdc": return "USD"
        case "scn", "scnz": return "SceneKit"
        case "dae": return "COLLADA"
        case "abc": return "Alembic"
        default: return ext.uppercased()
        }
    }

    static func isSupported(_ url: URL) -> Bool {
        all.contains(url.pathExtension.lowercased())
    }
}

enum LoadError: LocalizedError {
    case unsupportedFormat(String)
    case invalidFile(String)
    case unsupportedFeature(String)
    case empty

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "Das Format „.\(ext)“ wird nicht unterstützt."
        case .invalidFile(let message):
            return "Die Datei konnte nicht gelesen werden: \(message)"
        case .unsupportedFeature(let message):
            return message
        case .empty:
            return "Die Datei enthält keine darstellbare Geometrie."
        }
    }
}

struct ModelStats: Equatable {
    var vertices = 0
    var polygons = 0
    var meshes = 0
    var materials = 0
    var textures = 0
    var animated = false
}

// MARK: - Helpers

extension Array {
    subscript(safe index: Int) -> Element? {
        index >= 0 && index < count ? self[index] : nil
    }
}

extension Array where Element == UInt8 {
    @inline(__always) func u16(_ i: Int) -> UInt16 {
        UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }
    @inline(__always) func u32(_ i: Int) -> UInt32 {
        UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
    @inline(__always) func u64(_ i: Int) -> UInt64 {
        UInt64(u32(i)) | UInt64(u32(i + 4)) << 32
    }
    @inline(__always) func f32(_ i: Int) -> Float { Float(bitPattern: u32(i)) }
    @inline(__always) func f64(_ i: Int) -> Double { Double(bitPattern: u64(i)) }

    /// Reads a zero-terminated string; returns the string and the index after the terminator.
    func cString(at start: Int, limit: Int) -> (String, Int) {
        var end = start
        let lim = Swift.min(limit, count)
        while end < lim && self[end] != 0 { end += 1 }
        let s = String(decoding: self[start..<end], as: UTF8.self)
        return (s, Swift.min(end + 1, lim))
    }
}

enum Inflate {
    /// Decompresses raw DEFLATE data (no zlib header).
    static func raw(_ src: UnsafeRawBufferPointer, expectedSize: Int) -> [UInt8]? {
        if expectedSize == 0 { return [] }
        guard let base = src.baseAddress, src.count > 0 else { return nil }
        var dst = [UInt8](repeating: 0, count: expectedSize)
        let written = dst.withUnsafeMutableBufferPointer { out -> Int in
            compression_decode_buffer(out.baseAddress!, expectedSize,
                                      base.assumingMemoryBound(to: UInt8.self), src.count,
                                      nil, COMPRESSION_ZLIB)
        }
        return written == expectedSize ? dst : nil
    }

    /// Decompresses zlib data (2-byte header + DEFLATE).
    static func zlib(_ bytes: ArraySlice<UInt8>, expectedSize: Int) -> [UInt8]? {
        guard bytes.count > 2 else { return expectedSize == 0 ? [] : nil }
        return bytes.withUnsafeBytes { raw in
            Inflate.raw(UnsafeRawBufferPointer(rebasing: raw[2...]), expectedSize: expectedSize)
        }
    }
}

enum ImageLoader {
    static func cgImage(data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: true] as CFDictionary)
    }

    static func cgImage(url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: true] as CFDictionary)
    }

    /// Finds a texture file next to a model, tolerating Windows paths, odd casing and common sub-folders.
    static func resolveTexture(_ rawName: String, relativeTo base: URL, modelName: String) -> URL? {
        let fm = FileManager.default
        let name = rawName.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let last = (name as NSString).lastPathComponent
        var candidates: [URL] = []
        if name.hasPrefix("/") { candidates.append(URL(fileURLWithPath: name)) }
        candidates.append(base.appendingPathComponent(name))
        let folders = ["", "textures", "Textures", "texture", "tex", "images", "maps", "\(modelName).fbm", "../textures", "../Textures"]
        for f in folders {
            candidates.append(base.appendingPathComponent(f).appendingPathComponent(last))
        }
        for c in candidates where fm.fileExists(atPath: c.path) { return c.standardizedFileURL }
        // Case-insensitive search in the model folder.
        if let items = try? fm.contentsOfDirectory(atPath: base.path) {
            let lower = last.lowercased()
            if let hit = items.first(where: { $0.lowercased() == lower }) {
                return base.appendingPathComponent(hit)
            }
        }
        return nil
    }
}

func linearColor(_ r: Float, _ g: Float, _ b: Float, _ a: Float = 1) -> NSColor {
    let space = CGColorSpace(name: CGColorSpace.linearSRGB)!
    let comps: [CGFloat] = [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)]
    if let cg = CGColor(colorSpace: space, components: comps), let c = NSColor(cgColor: cg) {
        return c
    }
    return NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
}

// MARK: - Mesh building

enum MeshBuilder {
    typealias Group = (indices: [UInt32], material: SCNMaterial)

    struct Mesh {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]? = nil
        var uvs: [SIMD2<Float>]? = nil
        var colors: [SIMD4<Float>]? = nil
        var groups: [Group]
    }

    static func vectorSource(_ v: [SIMD3<Float>], semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
        let data = v.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: semantic, vectorCount: v.count,
                                 usesFloatComponents: true, componentsPerVector: 3,
                                 bytesPerComponent: 4, dataOffset: 0,
                                 dataStride: MemoryLayout<SIMD3<Float>>.stride)
    }

    static func uvSource(_ v: [SIMD2<Float>]) -> SCNGeometrySource {
        let data = v.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: .texcoord, vectorCount: v.count,
                                 usesFloatComponents: true, componentsPerVector: 2,
                                 bytesPerComponent: 4, dataOffset: 0,
                                 dataStride: MemoryLayout<SIMD2<Float>>.stride)
    }

    static func colorSource(_ v: [SIMD4<Float>]) -> SCNGeometrySource {
        let data = v.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: .color, vectorCount: v.count,
                                 usesFloatComponents: true, componentsPerVector: 4,
                                 bytesPerComponent: 4, dataOffset: 0,
                                 dataStride: MemoryLayout<SIMD4<Float>>.stride)
    }

    static func floatSource(_ v: [Float], components: Int, semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
        let data = v.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: semantic, vectorCount: v.count / components,
                                 usesFloatComponents: true, componentsPerVector: components,
                                 bytesPerComponent: 4, dataOffset: 0, dataStride: components * 4)
    }

    static func element(_ indices: [UInt32], _ type: SCNGeometryPrimitiveType = .triangles) -> SCNGeometryElement {
        let data = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let count: Int
        switch type {
        case .triangles: count = indices.count / 3
        case .line: count = indices.count / 2
        default: count = indices.count
        }
        let e = SCNGeometryElement(data: data, primitiveType: type, primitiveCount: count, bytesPerIndex: 4)
        if type == .point {
            e.pointSize = 3
            e.minimumPointScreenSpaceRadius = 1
            e.maximumPointScreenSpaceRadius = 5
        }
        return e
    }

    static func smoothNormals(positions: [SIMD3<Float>], indices: [UInt32]) -> [SIMD3<Float>] {
        var n = [SIMD3<Float>](repeating: .zero, count: positions.count)
        let pc = positions.count
        var i = 0
        while i + 2 < indices.count {
            let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
            i += 3
            guard a < pc, b < pc, c < pc else { continue }
            let fn = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
            n[a] += fn; n[b] += fn; n[c] += fn
        }
        return n.map { v in
            let l = simd_length(v)
            return l > 1e-20 ? v / l : SIMD3<Float>(0, 1, 0)
        }
    }

    static func geometry(_ m: Mesh) -> SCNGeometry {
        // Drop triangles that reference missing vertices (damaged files must not reach the GPU).
        let limit = UInt32(m.positions.count)
        let groups: [Group] = m.groups.compactMap { g in
            var idx = g.indices
            if idx.contains(where: { $0 >= limit }) {
                idx = []
                var i = 0
                while i + 2 < g.indices.count {
                    let a = g.indices[i], b = g.indices[i + 1], c = g.indices[i + 2]
                    if a < limit && b < limit && c < limit { idx += [a, b, c] }
                    i += 3
                }
            }
            return idx.isEmpty ? nil : (idx, g.material)
        }
        var sources = [vectorSource(m.positions, semantic: .vertex)]
        let normals = m.normals ?? smoothNormals(positions: m.positions, indices: groups.flatMap(\.indices))
        sources.append(vectorSource(normals, semantic: .normal))
        if let uv = m.uvs, uv.count == m.positions.count { sources.append(uvSource(uv)) }
        if let c = m.colors, c.count == m.positions.count { sources.append(colorSource(c)) }
        let g = SCNGeometry(sources: sources, elements: groups.map { element($0.indices) })
        g.materials = groups.map(\.material)
        return g
    }

    /// Un-indexes triangles so each face gets its own facet normal (CAD / 3D-print look).
    static func flatShaded(positions: [SIMD3<Float>], groups: [Group]) -> SCNGeometry {
        var pos: [SIMD3<Float>] = []
        var nor: [SIMD3<Float>] = []
        let total = groups.reduce(0) { $0 + $1.indices.count }
        pos.reserveCapacity(total)
        nor.reserveCapacity(total)
        var out: [Group] = []
        let pc = positions.count
        for g in groups {
            var idx: [UInt32] = []
            idx.reserveCapacity(g.indices.count)
            var i = 0
            while i + 2 < g.indices.count {
                let a = Int(g.indices[i]), b = Int(g.indices[i + 1]), c = Int(g.indices[i + 2])
                i += 3
                guard a < pc, b < pc, c < pc else { continue }
                let p0 = positions[a], p1 = positions[b], p2 = positions[c]
                var n = simd_cross(p1 - p0, p2 - p0)
                let l = simd_length(n)
                n = l > 1e-20 ? n / l : SIMD3<Float>(0, 1, 0)
                let base = UInt32(pos.count)
                pos.append(p0); pos.append(p1); pos.append(p2)
                nor.append(n); nor.append(n); nor.append(n)
                idx.append(base); idx.append(base + 1); idx.append(base + 2)
            }
            out.append((idx, g.material))
        }
        return geometry(Mesh(positions: pos, normals: nor, groups: out))
    }

    static func material(color: NSColor = NSColor(white: 0.8, alpha: 1),
                         roughness: CGFloat = 0.5, metalness: CGFloat = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.roughness.contents = NSNumber(value: Double(roughness))
        m.metalness.contents = NSNumber(value: Double(metalness))
        return m
    }

    static func configureTexture(_ p: SCNMaterialProperty, repeatWrap: Bool = true) {
        p.wrapS = repeatWrap ? .repeat : .clamp
        p.wrapT = repeatWrap ? .repeat : .clamp
        p.minificationFilter = .linear
        p.magnificationFilter = .linear
        p.mipFilter = .linear
        p.maxAnisotropy = 8
    }
}

/// True when a material property's contents is a bitmap (CGImage / NSImage / URL).
func isImageContents(_ any: Any?) -> Bool {
    guard let a = any else { return false }
    if a is NSImage || a is URL || a is String { return true }
    return CFGetTypeID(a as CFTypeRef) == CGImage.typeID
}
