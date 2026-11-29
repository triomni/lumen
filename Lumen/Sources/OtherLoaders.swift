import Foundation
import SceneKit
import AppKit
import simd

// MARK: - ZIP (for 3MF)

struct ZipArchive {
    struct Entry { let name: String; let method: UInt16; let compressedSize: Int; let size: Int; let offset: Int }
    let bytes: [UInt8]
    private(set) var entries: [String: Entry] = [:]

    init(url: URL) throws {
        bytes = [UInt8](try Data(contentsOf: url, options: .mappedIfSafe))
        let b = bytes
        guard b.count >= 22 else { throw LoadError.invalidFile("Kein gültiges ZIP-Archiv") }
        var eocd = -1
        var i = b.count - 22
        let lowest = max(0, b.count - 65_557)
        while i >= lowest {
            if b.u32(i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw LoadError.invalidFile("ZIP-Verzeichnis nicht gefunden") }
        let count = Int(b.u16(eocd + 10))
        var p = Int(b.u32(eocd + 16))
        for _ in 0..<count {
            guard p + 46 <= b.count, b.u32(p) == 0x0201_4B50 else { break }
            let method = b.u16(p + 10)
            let comp = Int(b.u32(p + 20)), size = Int(b.u32(p + 24))
            let n = Int(b.u16(p + 28)), e = Int(b.u16(p + 30)), c = Int(b.u16(p + 32))
            let off = Int(b.u32(p + 42))
            guard p + 46 + n <= b.count else { break }
            let name = String(decoding: b[(p + 46)..<(p + 46 + n)], as: UTF8.self)
            entries[name.lowercased()] = Entry(name: name, method: method, compressedSize: comp, size: size, offset: off)
            p += 46 + n + e + c
        }
    }

    func data(_ name: String) -> Data? {
        var key = name.lowercased()
        if key.hasPrefix("/") { key.removeFirst() }
        guard let e = entries[key] else { return nil }
        let b = bytes
        guard e.offset + 30 <= b.count, b.u32(e.offset) == 0x0403_4B50 else { return nil }
        let start = e.offset + 30 + Int(b.u16(e.offset + 26)) + Int(b.u16(e.offset + 28))
        guard start + e.compressedSize <= b.count else { return nil }
        let slice = b[start..<(start + e.compressedSize)]
        switch e.method {
        case 0: return Data(slice)
        case 8:
            return slice.withUnsafeBytes { raw in Inflate.raw(raw, expectedSize: e.size).map { Data($0) } }
        default: return nil
        }
    }
}

// MARK: - 3MF

enum ThreeMFLoader {
    static func load(url: URL) throws -> SCNNode {
        let zip = try ZipArchive(url: url)
        var modelPath = "3D/3dmodel.model"
        if let rels = zip.data("_rels/.rels"), let s = String(data: rels, encoding: .utf8),
           let r = s.range(of: #"Target="([^"]+\.model)""#, options: .regularExpression) {
            modelPath = String(s[r]).replacingOccurrences(of: "Target=", with: "").replacingOccurrences(of: "\"", with: "")
        }
        var xml = zip.data(modelPath)
        if xml == nil, let any = zip.entries.values.first(where: { $0.name.lowercased().hasSuffix(".model") }) {
            xml = zip.data(any.name)
        }
        guard let xml else { throw LoadError.invalidFile("Kein 3D-Modell im 3MF-Paket gefunden") }
        let parser = ThreeMFParser()
        let x = XMLParser(data: xml)
        x.delegate = parser
        guard x.parse() else { throw LoadError.invalidFile("3MF-XML ist fehlerhaft") }
        return parser.buildScene()
    }
}

private final class ThreeMFParser: NSObject, XMLParserDelegate {
    struct Triangle { var a: UInt32; var b: UInt32; var c: UInt32; var pid: String?; var p: Int? }
    struct Object {
        var id: String
        var pid: String?
        var pindex: Int?
        var vertices: [SIMD3<Float>] = []
        var triangles: [Triangle] = []
        var components: [(id: String, transform: SCNMatrix4)] = []
    }

    var colorGroups: [String: [NSColor]] = [:]
    var objects: [String: Object] = [:]
    var build: [(id: String, transform: SCNMatrix4)] = []
    private var current: Object?
    private var group: (id: String, colors: [NSColor])?
    private var geometryCache: [String: SCNGeometry] = [:]

    static func color(_ s: String?) -> NSColor {
        guard var hex = s?.trimmingCharacters(in: .whitespaces), hex.hasPrefix("#") else { return NSColor(white: 0.8, alpha: 1) }
        hex.removeFirst()
        guard let v = UInt64(hex, radix: 16) else { return NSColor(white: 0.8, alpha: 1) }
        let r, g, b, a: CGFloat
        if hex.count == 8 {
            r = CGFloat((v >> 24) & 0xFF) / 255; g = CGFloat((v >> 16) & 0xFF) / 255
            b = CGFloat((v >> 8) & 0xFF) / 255; a = CGFloat(v & 0xFF) / 255
        } else {
            r = CGFloat((v >> 16) & 0xFF) / 255; g = CGFloat((v >> 8) & 0xFF) / 255
            b = CGFloat(v & 0xFF) / 255; a = 1
        }
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    static func transform(_ s: String?) -> SCNMatrix4 {
        guard let s else { return SCNMatrix4Identity }
        let v = s.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).compactMap { Double($0) }
        guard v.count == 12 else { return SCNMatrix4Identity }
        var m = SCNMatrix4Identity
        m.m11 = CGFloat(v[0]); m.m12 = CGFloat(v[1]); m.m13 = CGFloat(v[2])
        m.m21 = CGFloat(v[3]); m.m22 = CGFloat(v[4]); m.m23 = CGFloat(v[5])
        m.m31 = CGFloat(v[6]); m.m32 = CGFloat(v[7]); m.m33 = CGFloat(v[8])
        m.m41 = CGFloat(v[9]); m.m42 = CGFloat(v[10]); m.m43 = CGFloat(v[11])
        return m
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes a: [String: String] = [:]) {
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch name {
        case "basematerials", "colorgroup":
            group = (a["id"] ?? "", [])
        case "base":
            group?.colors.append(Self.color(a["displaycolor"]))
        case "color":
            group?.colors.append(Self.color(a["color"]))
        case "object":
            current = Object(id: a["id"] ?? "", pid: a["pid"], pindex: a["pindex"].flatMap { Int($0) })
        case "vertex":
            current?.vertices.append(SIMD3(Float(a["x"] ?? "") ?? 0, Float(a["y"] ?? "") ?? 0, Float(a["z"] ?? "") ?? 0))
        case "triangle":
            if let v1 = a["v1"].flatMap({ UInt32($0) }), let v2 = a["v2"].flatMap({ UInt32($0) }), let v3 = a["v3"].flatMap({ UInt32($0) }) {
                current?.triangles.append(Triangle(a: v1, b: v2, c: v3, pid: a["pid"], p: a["p1"].flatMap { Int($0) }))
            }
        case "component":
            if let id = a["objectid"] { current?.components.append((id, Self.transform(a["transform"]))) }
        case "item":
            if let id = a["objectid"] { build.append((id, Self.transform(a["transform"]))) }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch name {
        case "basematerials", "colorgroup":
            if let g = group { colorGroups[g.id] = g.colors }
            group = nil
        case "object":
            if let o = current { objects[o.id] = o }
            current = nil
        default:
            break
        }
    }

    func geometry(for o: Object) -> SCNGeometry? {
        if let g = geometryCache[o.id] { return g }
        guard !o.vertices.isEmpty, !o.triangles.isEmpty else { return nil }
        var keys: [String] = []
        var groups: [String: [UInt32]] = [:]
        var materials: [String: SCNMaterial] = [:]
        let defaultMat = MeshBuilder.material(color: NSColor(white: 0.82, alpha: 1), roughness: 0.45)
        for t in o.triangles {
            let pid = t.pid ?? o.pid
            let idx = t.p ?? o.pindex ?? 0
            let key = pid.map { "\($0)#\(idx)" } ?? ""
            if groups[key] == nil {
                keys.append(key)
                if let pid, let color = colorGroups[pid]?[safe: idx] {
                    let m = MeshBuilder.material(color: color, roughness: 0.45)
                    if color.alphaComponent < 0.999 {
                        m.transparency = color.alphaComponent
                        m.blendMode = .alpha
                    }
                    materials[key] = m
                } else {
                    materials[key] = defaultMat
                }
            }
            groups[key, default: []].append(contentsOf: [t.a, t.b, t.c])
        }
        let g = MeshBuilder.flatShaded(positions: o.vertices, groups: keys.map { (groups[$0]!, materials[$0]!) })
        geometryCache[o.id] = g
        return g
    }

    func node(for id: String, depth: Int) -> SCNNode {
        let n = SCNNode()
        guard depth < 32, let o = objects[id] else { return n }
        n.geometry = geometry(for: o)
        for c in o.components {
            let child = node(for: c.id, depth: depth + 1)
            child.transform = c.transform
            n.addChildNode(child)
        }
        return n
    }

    func buildScene() -> SCNNode {
        let root = SCNNode()
        root.name = "3MF"
        let items = build.isEmpty ? objects.keys.sorted().map { ($0, SCNMatrix4Identity) } : build
        for item in items {
            let n = node(for: item.0, depth: 0)
            n.transform = item.1
            root.addChildNode(n)
        }
        return root
    }
}

// MARK: - OFF

enum OFFLoader {
    static func load(url: URL) throws -> SCNNode {
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        var lines: [[Substring]] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
            if !tokens.isEmpty { lines.append(tokens) }
        }
        guard !lines.isEmpty, lines[0][0].uppercased().hasSuffix("OFF") else {
            throw LoadError.invalidFile("Kein OFF-Header gefunden")
        }
        let hasColor = lines[0][0].uppercased().contains("C")
        var li = 0
        var header = Array(lines[0].dropFirst())
        if header.count < 2 { li = 1; header = lines[safe: 1].map(Array.init) ?? [] }
        guard header.count >= 2, let nv = Int(header[0]), let nf = Int(header[1]) else {
            throw LoadError.invalidFile("OFF-Kopfzeile ist unvollständig")
        }
        li += 1
        var positions: [SIMD3<Float>] = []
        var colors: [SIMD4<Float>] = []
        positions.reserveCapacity(nv)
        for k in 0..<nv {
            guard let t = lines[safe: li + k], t.count >= 3 else { throw LoadError.invalidFile("Zu wenige Vertices") }
            positions.append(SIMD3(Float(t[0]) ?? 0, Float(t[1]) ?? 0, Float(t[2]) ?? 0))
            if hasColor, t.count >= 6 {
                var c = SIMD4<Float>(Float(t[3]) ?? 1, Float(t[4]) ?? 1, Float(t[5]) ?? 1, t.count >= 7 ? Float(t[6]) ?? 1 : 1)
                if c.max() > 1 { c /= 255 }
                colors.append(c)
            }
        }
        li += nv
        var indices: [UInt32] = []
        for k in 0..<nf {
            guard let t = lines[safe: li + k], let n = Int(t[0]), t.count >= n + 1, n >= 3 else { continue }
            let f = (1...n).compactMap { UInt32(t[$0]) }.filter { Int($0) < nv }
            guard f.count == n else { continue }
            for j in 1..<(n - 1) { indices += [f[0], f[j], f[j + 1]] }
        }
        guard !indices.isEmpty else { throw LoadError.empty }
        let g = MeshBuilder.geometry(.init(positions: positions,
                                           colors: colors.count == nv ? colors : nil,
                                           groups: [(indices, MeshBuilder.material(roughness: 0.5))]))
        return SCNNode(geometry: g)
    }
}

// MARK: - 3DS

enum ThreeDSLoader {
    private final class Object {
        var name = ""
        var vertices: [SIMD3<Float>] = []
        var faces: [UInt32] = []
        var uvs: [SIMD2<Float>] = []
        var faceMaterials: [(name: String, faces: [Int])] = []
    }

    private final class Context {
        let b: [UInt8]
        var objects: [Object] = []
        var materials: [String: SCNMaterial] = [:]
        var currentObject: Object?
        var currentMaterial: SCNMaterial?
        var currentMaterialName = ""
        let baseURL: URL
        let modelName: String
        init(_ b: [UInt8], baseURL: URL, modelName: String) {
            self.b = b; self.baseURL = baseURL; self.modelName = modelName
        }
    }

    static func load(url: URL) throws -> SCNNode {
        let b = [UInt8](try Data(contentsOf: url))
        guard b.count > 6, b.u16(0) == 0x4D4D else { throw LoadError.invalidFile("Keine 3DS-Datei") }
        let ctx = Context(b, baseURL: url.deletingLastPathComponent(), modelName: url.deletingPathExtension().lastPathComponent)
        walk(ctx, from: 0, to: min(b.count, Int(b.u32(2))))
        let root = SCNNode()
        root.name = "3DS"
        let fallback = MeshBuilder.material()
        for o in ctx.objects where !o.vertices.isEmpty && !o.faces.isEmpty {
            var groups: [MeshBuilder.Group] = []
            var used = [Bool](repeating: false, count: o.faces.count / 3)
            for fm in o.faceMaterials {
                var idx: [UInt32] = []
                for f in fm.faces where f < used.count {
                    used[f] = true
                    idx += [o.faces[f * 3], o.faces[f * 3 + 1], o.faces[f * 3 + 2]]
                }
                groups.append((idx, ctx.materials[fm.name] ?? fallback))
            }
            var rest: [UInt32] = []
            for f in 0..<used.count where !used[f] { rest += [o.faces[f * 3], o.faces[f * 3 + 1], o.faces[f * 3 + 2]] }
            if !rest.isEmpty { groups.append((rest, fallback)) }
            let g = MeshBuilder.geometry(.init(positions: o.vertices,
                                               uvs: o.uvs.count == o.vertices.count ? o.uvs : nil,
                                               groups: groups))
            let n = SCNNode(geometry: g)
            n.name = o.name
            root.addChildNode(n)
        }
        return root
    }

    private static func readColor(_ ctx: Context, from: Int, to: Int) -> NSColor? {
        let b = ctx.b
        var p = from
        while p + 6 <= to {
            let id = b.u16(p), len = Int(b.u32(p + 2))
            guard len >= 6, p + len <= to else { break }
            switch id {
            case 0x0011, 0x0012:
                if len >= 9 { return NSColor(srgbRed: CGFloat(b[p + 6]) / 255, green: CGFloat(b[p + 7]) / 255, blue: CGFloat(b[p + 8]) / 255, alpha: 1) }
            case 0x0010, 0x0013:
                if len >= 18 { return NSColor(srgbRed: CGFloat(b.f32(p + 6)), green: CGFloat(b.f32(p + 10)), blue: CGFloat(b.f32(p + 14)), alpha: 1) }
            default: break
            }
            p += len
        }
        return nil
    }

    private static func readPercent(_ ctx: Context, from: Int, to: Int) -> Double? {
        let b = ctx.b
        var p = from
        while p + 6 <= to {
            let id = b.u16(p), len = Int(b.u32(p + 2))
            guard len >= 6, p + len <= to else { break }
            if id == 0x0030, len >= 8 { return Double(b.u16(p + 6)) / 100 }
            if id == 0x0031, len >= 10 { return Double(b.f32(p + 6)) / 100 }
            p += len
        }
        return nil
    }

    private static func walk(_ ctx: Context, from: Int, to: Int) {
        let b = ctx.b
        var p = from
        while p + 6 <= to {
            let id = b.u16(p)
            let len = Int(b.u32(p + 2))
            guard len >= 6, p + len <= to else { break }
            let body = p + 6, next = p + len
            switch id {
            case 0x4D4D, 0x3D3D, 0x4100:
                walk(ctx, from: body, to: next)
            case 0x4000:
                let (name, after) = b.cString(at: body, limit: next)
                let o = Object(); o.name = name
                ctx.objects.append(o)
                ctx.currentObject = o
                walk(ctx, from: after, to: next)
            case 0x4110:
                guard let o = ctx.currentObject, body + 2 <= next else { break }
                let n = Int(b.u16(body))
                guard body + 2 + n * 12 <= next else { break }
                o.vertices.reserveCapacity(n)
                for k in 0..<n {
                    let q = body + 2 + k * 12
                    o.vertices.append(SIMD3(b.f32(q), b.f32(q + 4), b.f32(q + 8)))
                }
            case 0x4120:
                guard let o = ctx.currentObject, body + 2 <= next else { break }
                let n = Int(b.u16(body))
                guard body + 2 + n * 8 <= next else { break }
                o.faces.reserveCapacity(n * 3)
                for k in 0..<n {
                    let q = body + 2 + k * 8
                    o.faces += [UInt32(b.u16(q)), UInt32(b.u16(q + 2)), UInt32(b.u16(q + 4))]
                }
                walk(ctx, from: body + 2 + n * 8, to: next)
            case 0x4130:
                guard let o = ctx.currentObject else { break }
                let (name, after) = b.cString(at: body, limit: next)
                guard after + 2 <= next else { break }
                let n = Int(b.u16(after))
                guard after + 2 + n * 2 <= next else { break }
                o.faceMaterials.append((name, (0..<n).map { Int(b.u16(after + 2 + $0 * 2)) }))
            case 0x4140:
                guard let o = ctx.currentObject, body + 2 <= next else { break }
                let n = Int(b.u16(body))
                guard body + 2 + n * 8 <= next else { break }
                for k in 0..<n {
                    let q = body + 2 + k * 8
                    o.uvs.append(SIMD2(b.f32(q), 1 - b.f32(q + 4)))
                }
            case 0xAFFF:
                let m = MeshBuilder.material(roughness: 0.5)
                ctx.currentMaterial = m
                ctx.currentMaterialName = ""
                walk(ctx, from: body, to: next)
                ctx.materials[ctx.currentMaterialName] = m
                m.name = ctx.currentMaterialName
            case 0xA000:
                ctx.currentMaterialName = b.cString(at: body, limit: next).0
            case 0xA020:
                if let c = readColor(ctx, from: body, to: next), let m = ctx.currentMaterial, !isImageContents(m.diffuse.contents) {
                    m.diffuse.contents = c
                }
            case 0xA040:
                if let s = readPercent(ctx, from: body, to: next), let m = ctx.currentMaterial {
                    m.roughness.contents = NSNumber(value: max(0.15, 0.9 - s * 0.75))
                }
            case 0xA050:
                if let t = readPercent(ctx, from: body, to: next), t > 0.001, let m = ctx.currentMaterial {
                    m.transparency = CGFloat(1 - t)
                    m.blendMode = .alpha
                }
            case 0xA200:
                walk(ctx, from: body, to: next)
            case 0xA300:
                let file = b.cString(at: body, limit: next).0
                if let m = ctx.currentMaterial,
                   let url = ImageLoader.resolveTexture(file, relativeTo: ctx.baseURL, modelName: ctx.modelName),
                   let img = ImageLoader.cgImage(url: url) {
                    m.diffuse.contents = img
                    MeshBuilder.configureTexture(m.diffuse)
                }
            default:
                break
            }
            p = next
        }
    }
}
