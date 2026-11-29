import Foundation
import SceneKit
import AppKit
import simd

// MARK: - FBX document tree

final class FBXNode {
    let name: String
    var props: [FBXProp]
    var children: [FBXNode] = []

    init(name: String, props: [FBXProp] = []) {
        self.name = name
        self.props = props
    }

    func first(_ n: String) -> FBXNode? { children.first { $0.name == n } }
    func all(_ n: String) -> [FBXNode] { children.filter { $0.name == n } }

    /// All numeric values of this node, whether stored as one array property or as many scalars (ASCII v6).
    var doubles: [Double] {
        if props.count == 1 { return props[0].doubleArray }
        return props.compactMap(\.number)
    }
    var ints: [Int] {
        if props.count == 1 { return props[0].intArray }
        return props.compactMap { $0.number.map { Int($0) } }
    }
}

enum FBXProp {
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case string(String)
    case raw(Data)
    case doubles([Double])
    case ints32([Int32])
    case ints64([Int64])

    var number: Double? {
        switch self {
        case .int(let v): return Double(v)
        case .double(let v): return v
        case .bool(let v): return v ? 1 : 0
        default: return nil
        }
    }

    var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    /// Object identifier: 64-bit ids in FBX 7, names in FBX 6.
    var key: String {
        switch self {
        case .int(let v): return String(v)
        case .string(let s): return s
        case .double(let d): return String(Int64(d))
        default: return ""
        }
    }

    var doubleArray: [Double] {
        switch self {
        case .doubles(let a): return a
        case .ints32(let a): return a.map(Double.init)
        case .ints64(let a): return a.map(Double.init)
        default: return number.map { [$0] } ?? []
        }
    }

    var intArray: [Int] {
        switch self {
        case .ints32(let a): return a.map { Int($0) }
        case .ints64(let a): return a.map { Int($0) }
        case .doubles(let a): return a.map { Int($0) }
        default: return number.map { [Int($0)] } ?? []
        }
    }
}

// MARK: - Binary parser

private struct FBXBinaryParser {
    let b: [UInt8]
    var pos = 27
    let is64: Bool

    init(data: Data) {
        b = [UInt8](data)
        let version = b.count >= 27 ? b.u32(23) : 7400
        is64 = version >= 7500
    }

    func need(_ n: Int) throws {
        if n < 0 || pos + n > b.count { throw LoadError.invalidFile("FBX-Datei ist abgeschnitten oder beschädigt") }
    }

    mutating func parse() throws -> FBXNode {
        let root = FBXNode(name: "")
        while pos < b.count - 13 {
            guard let n = try readNode() else { break }
            root.children.append(n)
        }
        return root
    }

    mutating func readNode() throws -> FBXNode? {
        let header = is64 ? 25 : 13
        try need(header)
        let end: Int, numProps: Int
        if is64 {
            end = Int(clamping: b.u64(pos)); numProps = Int(clamping: b.u64(pos + 8))
            pos += 24
        } else {
            end = Int(b.u32(pos)); numProps = Int(b.u32(pos + 4))
            pos += 12
        }
        let nameLen = Int(b[pos]); pos += 1
        if end == 0 { return nil }
        guard end <= b.count, end > pos else { throw LoadError.invalidFile("FBX-Knoten ist beschädigt") }
        try need(nameLen)
        let name = String(decoding: b[pos..<pos + nameLen], as: UTF8.self)
        pos += nameLen
        var props: [FBXProp] = []
        props.reserveCapacity(numProps)
        for _ in 0..<numProps { props.append(try readProp()) }
        let node = FBXNode(name: name, props: props)
        while pos < end {
            guard let c = try readNode() else { break }
            node.children.append(c)
        }
        pos = end
        return node
    }

    mutating func readProp() throws -> FBXProp {
        try need(1)
        let t = b[pos]; pos += 1
        switch t {
        case UInt8(ascii: "Y"):
            try need(2); defer { pos += 2 }
            return .int(Int64(Int16(bitPattern: b.u16(pos))))
        case UInt8(ascii: "C"):
            try need(1); defer { pos += 1 }
            return .bool(b[pos] != 0)
        case UInt8(ascii: "I"):
            try need(4); defer { pos += 4 }
            return .int(Int64(Int32(bitPattern: b.u32(pos))))
        case UInt8(ascii: "F"):
            try need(4); defer { pos += 4 }
            return .double(Double(b.f32(pos)))
        case UInt8(ascii: "D"):
            try need(8); defer { pos += 8 }
            return .double(b.f64(pos))
        case UInt8(ascii: "L"):
            try need(8); defer { pos += 8 }
            return .int(Int64(bitPattern: b.u64(pos)))
        case UInt8(ascii: "S"), UInt8(ascii: "R"):
            try need(4)
            let len = Int(b.u32(pos)); pos += 4
            try need(len)
            defer { pos += len }
            if t == UInt8(ascii: "S") {
                return .string(String(decoding: b[pos..<pos + len], as: UTF8.self))
            }
            return .raw(Data(b[pos..<pos + len]))
        case UInt8(ascii: "f"), UInt8(ascii: "d"), UInt8(ascii: "l"), UInt8(ascii: "i"), UInt8(ascii: "b"):
            try need(12)
            let count = Int(b.u32(pos)), encoding = b.u32(pos + 4), compLen = Int(b.u32(pos + 8))
            pos += 12
            try need(compLen)
            let elem: Int
            switch t {
            case UInt8(ascii: "d"), UInt8(ascii: "l"): elem = 8
            case UInt8(ascii: "b"): elem = 1
            default: elem = 4
            }
            let raw: [UInt8]
            if encoding == 1 {
                guard let d = Inflate.zlib(b[pos..<pos + compLen], expectedSize: count * elem) else {
                    throw LoadError.invalidFile("Komprimiertes FBX-Array konnte nicht entpackt werden")
                }
                raw = d
            } else {
                guard compLen >= count * elem else { throw LoadError.invalidFile("FBX-Array ist beschädigt") }
                raw = Array(b[pos..<pos + count * elem])
            }
            pos += compLen
            return Self.convert(raw, type: t, count: count)
        default:
            throw LoadError.invalidFile("Unbekannter FBX-Eigenschaftstyp")
        }
    }

    static func convert(_ raw: [UInt8], type: UInt8, count: Int) -> FBXProp {
        switch type {
        case UInt8(ascii: "d"):
            var out = [Double](repeating: 0, count: count)
            out.withUnsafeMutableBytes { dst in raw.withUnsafeBytes { dst.copyMemory(from: $0) } }
            return .doubles(out)
        case UInt8(ascii: "f"):
            var f = [Float](repeating: 0, count: count)
            f.withUnsafeMutableBytes { dst in raw.withUnsafeBytes { dst.copyMemory(from: $0) } }
            return .doubles(f.map(Double.init))
        case UInt8(ascii: "l"):
            var out = [Int64](repeating: 0, count: count)
            out.withUnsafeMutableBytes { dst in raw.withUnsafeBytes { dst.copyMemory(from: $0) } }
            return .ints64(out)
        case UInt8(ascii: "i"):
            var out = [Int32](repeating: 0, count: count)
            out.withUnsafeMutableBytes { dst in raw.withUnsafeBytes { dst.copyMemory(from: $0) } }
            return .ints32(out)
        default:
            return .ints32(raw.map { Int32($0) })
        }
    }
}

// MARK: - ASCII parser

private struct FBXASCIIParser {
    let s: [UInt8]
    var i = 0

    init(data: Data) { s = [UInt8](data) }

    private func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 13 }

    mutating func skipSpaces() {
        while i < s.count && isSpace(s[i]) { i += 1 }
    }

    mutating func skipWhitespaceAndComments() {
        while i < s.count {
            let c = s[i]
            if isSpace(c) || c == 10 { i += 1 }
            else if c == UInt8(ascii: ";") { while i < s.count && s[i] != 10 { i += 1 } }
            else { break }
        }
    }

    mutating func parse() throws -> FBXNode {
        let root = FBXNode(name: "")
        while true {
            skipWhitespaceAndComments()
            guard i < s.count else { break }
            if s[i] == UInt8(ascii: "}") { i += 1; continue }
            if let n = try parseNode() { root.children.append(n) } else { break }
        }
        return root
    }

    mutating func readWord() -> String {
        let start = i
        while i < s.count {
            let c = s[i]
            if c == UInt8(ascii: ":") || c == UInt8(ascii: ",") || c == UInt8(ascii: "{") || c == UInt8(ascii: "}") || isSpace(c) || c == 10 { break }
            i += 1
        }
        return String(decoding: s[start..<i], as: UTF8.self)
    }

    mutating func parseNode() throws -> FBXNode? {
        let name = readWord()
        guard !name.isEmpty else { i += 1; return nil }
        skipSpaces()
        guard i < s.count, s[i] == UInt8(ascii: ":") else {
            // Not a node; skip the rest of the line.
            while i < s.count && s[i] != 10 { i += 1 }
            return FBXNode(name: "_")
        }
        i += 1
        var props: [FBXProp] = []
        while i < s.count {
            skipSpaces()
            guard i < s.count else { break }
            let c = s[i]
            if c == 10 || c == UInt8(ascii: "{") || c == UInt8(ascii: "}") || c == UInt8(ascii: ";") { break }
            guard let p = readValue() else { break }
            props.append(p)
            skipSpaces()
            if i < s.count && s[i] == UInt8(ascii: ",") {
                i += 1
                skipWhitespaceAndComments()
                continue
            }
            break
        }
        skipSpaces()
        let node = FBXNode(name: name, props: props)
        if i < s.count && s[i] == UInt8(ascii: "{") {
            i += 1
            while true {
                skipWhitespaceAndComments()
                guard i < s.count else { break }
                if s[i] == UInt8(ascii: "}") { i += 1; break }
                if let c = try parseNode() { node.children.append(c) }
            }
        }
        // FBX 7 ASCII arrays: "Vertices: *24 { a: 1,2,3 }"
        if let first = node.props.first?.string, first.hasPrefix("*"), let a = node.first("a") {
            node.props = [.doubles(a.props.compactMap(\.number))]
            node.children.removeAll { $0.name == "a" }
        }
        return node
    }

    mutating func readValue() -> FBXProp? {
        guard i < s.count else { return nil }
        let c = s[i]
        if c == UInt8(ascii: "\"") {
            i += 1
            let start = i
            while i < s.count && s[i] != UInt8(ascii: "\"") { i += 1 }
            let str = String(decoding: s[start..<min(i, s.count)], as: UTF8.self)
            if i < s.count { i += 1 }
            return .string(str)
        }
        if c == UInt8(ascii: "*") {
            i += 1
            let w = readWord()
            return .string("*" + w)
        }
        let w = readWord()
        if w.isEmpty { return nil }
        if let f = w.first, f.isNumber || f == "-" || f == "+" || f == "." {
            if w.contains(where: { $0 == "." || $0 == "e" || $0 == "E" }) {
                return Double(w).map { .double($0) } ?? .string(w)
            }
            return Int64(w).map { .int($0) } ?? (Double(w).map { .double($0) } ?? .string(w))
        }
        return .string(w)
    }
}

// MARK: - Scene builder

enum FBXLoader {
    static func load(url: URL) throws -> (node: SCNNode, zUp: Bool) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let root: FBXNode
        if data.starts(with: Array("Kaydara FBX Binary".utf8)) {
            var p = FBXBinaryParser(data: data)
            root = try p.parse()
        } else {
            var p = FBXASCIIParser(data: data)
            root = try p.parse()
        }
        let builder = FBXSceneBuilder(root: root, baseURL: url.deletingLastPathComponent(),
                                      modelName: url.deletingPathExtension().lastPathComponent)
        return try builder.build()
    }
}

private final class FBXSceneBuilder {
    let root: FBXNode
    let baseURL: URL
    let modelName: String
    var objects: [String: FBXNode] = [:]
    var childrenOf: [String: [(key: String, prop: String?)]] = [:]
    var hasParent = Set<String>()
    var materialCache: [String: SCNMaterial] = [:]
    var visited = Set<String>()
    var geometryCount = 0

    init(root: FBXNode, baseURL: URL, modelName: String) {
        self.root = root
        self.baseURL = baseURL
        self.modelName = modelName
    }

    static func cleanName(_ s: String?) -> String? {
        guard var s else { return nil }
        if let r = s.range(of: "\u{0}\u{1}") { s = String(s[..<r.lowerBound]) }
        if let r = s.range(of: "::") { s = String(s[r.upperBound...]) }
        return s
    }

    func properties(_ n: FBXNode) -> [String: [FBXProp]] {
        var out: [String: [FBXProp]] = [:]
        if let p70 = n.first("Properties70") {
            for p in p70.all("P") where p.props.count >= 4 {
                if let name = p.props[0].string { out[name] = Array(p.props.dropFirst(4)) }
            }
        }
        if let p60 = n.first("Properties60") {
            for p in p60.all("Property") where p.props.count >= 3 {
                if let name = p.props[0].string { out[name] = Array(p.props.dropFirst(3)) }
            }
        }
        return out
    }

    func vec3(_ p: [String: [FBXProp]], _ names: [String]) -> SIMD3<Double>? {
        for n in names {
            if let v = p[n], v.count >= 3, let x = v[0].number, let y = v[1].number, let z = v[2].number {
                return SIMD3(x, y, z)
            }
        }
        return nil
    }

    func scalar(_ p: [String: [FBXProp]], _ name: String) -> Double? { p[name]?.first?.number }

    func build() throws -> (node: SCNNode, zUp: Bool) {
        guard let objs = root.first("Objects") else { throw LoadError.invalidFile("FBX enthält keine Objekte") }
        for o in objs.children {
            if let k = o.props.first?.key, !k.isEmpty { objects[k] = o }
        }
        if let conns = root.first("Connections") {
            for c in conns.children where c.name == "C" || c.name == "Connect" {
                guard c.props.count >= 3 else { continue }
                let child = c.props[1].key, parent = c.props[2].key
                let prop = c.props.count > 3 ? c.props[3].string : nil
                childrenOf[parent, default: []].append((child, prop))
                hasParent.insert(child)
            }
        }

        let sceneRoot = SCNNode()
        sceneRoot.name = "FBX"
        for rk in ["0", "Model::Scene", "Scene"] {
            for c in childrenOf[rk] ?? [] where objects[c.key]?.name == "Model" {
                sceneRoot.addChildNode(buildModel(c.key))
            }
        }
        // Models without a parent connection.
        for (k, o) in objects where o.name == "Model" && !visited.contains(k) && !hasParent.contains(k) {
            sceneRoot.addChildNode(buildModel(k))
        }
        // Geometry not attached to any model.
        if geometryCount == 0 {
            for (_, o) in objects where o.name == "Geometry" {
                if let g = buildGeometry(o, materials: []) { sceneRoot.addChildNode(SCNNode(geometry: g)) }
            }
        }

        var zUp = false
        if let gs = root.first("GlobalSettings") {
            let p = properties(gs)
            if let up = scalar(p, "UpAxis"), Int(up) == 2 { zUp = true }
        }
        return (sceneRoot, zUp)
    }

    static func euler(_ r: SIMD3<Double>, order: Int) -> simd_quatf {
        let k = Double.pi / 180
        let qx = simd_quatf(angle: Float(r.x * k), axis: SIMD3(1, 0, 0))
        let qy = simd_quatf(angle: Float(r.y * k), axis: SIMD3(0, 1, 0))
        let qz = simd_quatf(angle: Float(r.z * k), axis: SIMD3(0, 0, 1))
        switch order {
        case 1: return qy * qz * qx   // XZY
        case 2: return qx * qz * qy   // YZX
        case 3: return qz * qx * qy   // YXZ
        case 4: return qy * qx * qz   // ZXY
        case 5: return qx * qy * qz   // ZYX
        default: return qz * qy * qx  // XYZ
        }
    }

    func buildModel(_ key: String) -> SCNNode {
        let node = SCNNode()
        guard !visited.contains(key), let o = objects[key] else { return node }
        visited.insert(key)
        node.name = Self.cleanName(o.props[safe: 1]?.string ?? o.props.first?.string)
        let p = properties(o)
        let t = vec3(p, ["Lcl Translation"]) ?? .zero
        let r = vec3(p, ["Lcl Rotation"]) ?? .zero
        let s = vec3(p, ["Lcl Scaling"]) ?? SIMD3(1, 1, 1)
        let pre = vec3(p, ["PreRotation"]) ?? .zero
        let post = vec3(p, ["PostRotation"]) ?? .zero
        let order = Int(scalar(p, "RotationOrder") ?? 0)
        node.simdPosition = SIMD3<Float>(Float(t.x), Float(t.y), Float(t.z))
        node.simdOrientation = Self.euler(pre, order: 0) * Self.euler(r, order: order) * Self.euler(post, order: 0).inverse
        node.simdScale = SIMD3<Float>(Float(s.x), Float(s.y), Float(s.z))
        if let vis = scalar(p, "Visibility"), vis == 0 { node.isHidden = true }

        let kids = childrenOf[key] ?? []
        let materials = kids.compactMap { objects[$0.key]?.name == "Material" ? material($0.key) : nil }

        var geometries: [SCNGeometry] = []
        for k in kids where objects[k.key]?.name == "Geometry" {
            if let g = buildGeometry(objects[k.key]!, materials: materials) { geometries.append(g) }
        }
        if o.first("Vertices") != nil, let g = buildGeometry(o, materials: materials) {
            geometries.append(g)  // FBX 6: geometry lives inside the model
        }
        if !geometries.isEmpty {
            let gt = vec3(p, ["GeometricTranslation"]) ?? .zero
            let gr = vec3(p, ["GeometricRotation"]) ?? .zero
            let gsc = vec3(p, ["GeometricScaling"]) ?? SIMD3(1, 1, 1)
            let identity = gt == .zero && gr == .zero && gsc == SIMD3(1, 1, 1)
            for g in geometries {
                geometryCount += 1
                if identity && geometries.count == 1 {
                    node.geometry = g
                } else {
                    let gn = SCNNode(geometry: g)
                    gn.simdPosition = SIMD3<Float>(Float(gt.x), Float(gt.y), Float(gt.z))
                    gn.simdOrientation = Self.euler(gr, order: 0)
                    gn.simdScale = SIMD3<Float>(Float(gsc.x), Float(gsc.y), Float(gsc.z))
                    node.addChildNode(gn)
                }
            }
        }
        for k in kids where objects[k.key]?.name == "Model" {
            node.addChildNode(buildModel(k.key))
        }
        return node
    }

    struct Layer {
        var mapping: String
        var reference: String
        var values: [Double]
        var index: [Int]
        var comps: Int

        func value(polyVertex k: Int, controlPoint cp: Int, polygon: Int) -> ArraySlice<Double>? {
            var i: Int
            switch mapping {
            case "ByVertice", "ByVertex", "ByControlPoint": i = cp
            case "ByPolygon": i = polygon
            case "AllSame": i = 0
            default: i = k
            }
            if reference == "IndexToDirect" || reference == "Index" {
                guard i >= 0, i < index.count else { return nil }
                i = index[i]
            }
            guard i >= 0, (i + 1) * comps <= values.count else { return nil }
            return values[(i * comps)..<((i + 1) * comps)]
        }
    }

    func layer(_ g: FBXNode, _ name: String, values: String, index: [String], comps: Int) -> Layer? {
        guard let l = g.first(name), let v = l.first(values) else { return nil }
        let idx = index.lazy.compactMap { l.first($0) }.first?.ints ?? []
        return Layer(mapping: l.first("MappingInformationType")?.props.first?.string ?? "ByPolygonVertex",
                     reference: l.first("ReferenceInformationType")?.props.first?.string ?? "Direct",
                     values: v.doubles, index: idx, comps: comps)
    }

    func buildGeometry(_ g: FBXNode, materials: [SCNMaterial]) -> SCNGeometry? {
        guard let vNode = g.first("Vertices"), let iNode = g.first("PolygonVertexIndex") else { return nil }
        let v = vNode.doubles
        let idx = iNode.ints
        let cpCount = v.count / 3
        guard cpCount > 0, !idx.isEmpty else { return nil }

        let normals = layer(g, "LayerElementNormal", values: "Normals", index: ["NormalsIndex", "NormalIndex"], comps: 3)
        let uvs = layer(g, "LayerElementUV", values: "UV", index: ["UVIndex"], comps: 2)
        let colors = layer(g, "LayerElementColor", values: "Colors", index: ["ColorIndex"], comps: 4)
        let matLayer = g.first("LayerElementMaterial")
        let matIdx = matLayer?.first("Materials")?.ints ?? []
        let matAllSame = (matLayer?.first("MappingInformationType")?.props.first?.string ?? "AllSame") == "AllSame"

        var pos: [SIMD3<Float>] = []
        var nor: [SIMD3<Float>] = []
        var uv: [SIMD2<Float>] = []
        var col: [SIMD4<Float>] = []
        var cornerCP: [Int] = []
        var groups: [Int: [UInt32]] = [:]
        pos.reserveCapacity(idx.count)

        var poly: [(cp: Int, k: Int)] = []
        var polyIndex = 0
        for k in 0..<idx.count {
            var cp = idx[k]
            let end = cp < 0
            if end { cp = ~cp }
            poly.append((cp, k))
            guard end else { continue }
            defer { poly.removeAll(keepingCapacity: true); polyIndex += 1 }
            guard poly.count >= 3, poly.allSatisfy({ $0.cp < cpCount }) else { continue }
            let base = UInt32(pos.count)
            for c in poly {
                pos.append(SIMD3(Float(v[c.cp * 3]), Float(v[c.cp * 3 + 1]), Float(v[c.cp * 3 + 2])))
                cornerCP.append(c.cp)
                if let normals {
                    if let n = normals.value(polyVertex: c.k, controlPoint: c.cp, polygon: polyIndex) {
                        nor.append(SIMD3(Float(n[n.startIndex]), Float(n[n.startIndex + 1]), Float(n[n.startIndex + 2])))
                    } else { nor.append(SIMD3(0, 1, 0)) }
                }
                if let uvs {
                    if let t = uvs.value(polyVertex: c.k, controlPoint: c.cp, polygon: polyIndex) {
                        uv.append(SIMD2(Float(t[t.startIndex]), 1 - Float(t[t.startIndex + 1])))
                    } else { uv.append(.zero) }
                }
                if let colors {
                    if let t = colors.value(polyVertex: c.k, controlPoint: c.cp, polygon: polyIndex) {
                        let s = t.startIndex
                        col.append(SIMD4(Float(t[s]), Float(t[s + 1]), Float(t[s + 2]), Float(t[s + 3])))
                    } else { col.append(SIMD4(1, 1, 1, 1)) }
                }
            }
            let mat = matAllSame ? (matIdx.first ?? 0) : (matIdx[safe: polyIndex] ?? 0)
            for j in 1..<(poly.count - 1) {
                groups[mat, default: []].append(contentsOf: [base, base + UInt32(j), base + UInt32(j + 1)])
            }
        }
        guard !pos.isEmpty else { return nil }

        if normals == nil {
            // Smooth normals per control point.
            var acc = [SIMD3<Float>](repeating: .zero, count: cpCount)
            for (_, tris) in groups {
                var i = 0
                while i + 2 < tris.count {
                    let a = Int(tris[i]), b = Int(tris[i + 1]), c = Int(tris[i + 2])
                    let fn = simd_cross(pos[b] - pos[a], pos[c] - pos[a])
                    acc[cornerCP[a]] += fn; acc[cornerCP[b]] += fn; acc[cornerCP[c]] += fn
                    i += 3
                }
            }
            nor = cornerCP.map { cp in
                let l = simd_length(acc[cp])
                return l > 1e-20 ? acc[cp] / l : SIMD3(0, 1, 0)
            }
        }

        let fallback = MeshBuilder.material()
        let ordered = groups.keys.sorted().map { key -> MeshBuilder.Group in
            (groups[key]!, materials[safe: key] ?? materials.first ?? fallback)
        }
        let hasColors = colors != nil && !col.isEmpty
        return MeshBuilder.geometry(.init(positions: pos, normals: nor,
                                          uvs: uvs != nil ? uv : nil,
                                          colors: hasColors ? col : nil,
                                          groups: ordered))
    }

    func material(_ key: String) -> SCNMaterial {
        if let m = materialCache[key] { return m }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        guard let o = objects[key] else { return m }
        m.name = Self.cleanName(o.props[safe: 1]?.string)
        let p = properties(o)
        let diffuse = vec3(p, ["DiffuseColor", "Diffuse"]) ?? SIMD3(0.8, 0.8, 0.8)
        let factor = scalar(p, "DiffuseFactor") ?? 1
        let d = diffuse * (factor > 0 ? factor : 1)
        m.diffuse.contents = NSColor(srgbRed: CGFloat(d.x), green: CGFloat(d.y), blue: CGFloat(d.z), alpha: 1)
        if let e = vec3(p, ["EmissiveColor", "Emissive"]) {
            let ef = scalar(p, "EmissiveFactor") ?? 1
            let em = e * ef
            if em.max() > 0.01 {
                m.emission.contents = NSColor(srgbRed: CGFloat(em.x), green: CGFloat(em.y), blue: CGFloat(em.z), alpha: 1)
            }
        }
        let shininess = scalar(p, "ShininessExponent") ?? scalar(p, "Shininess") ?? 20
        m.roughness.contents = NSNumber(value: max(0.15, min(0.9, 1 - sqrt(max(shininess, 0)) / 12)))
        m.metalness.contents = NSNumber(value: 0)
        if let opacity = scalar(p, "Opacity"), opacity > 0, opacity < 0.999 {
            m.transparency = CGFloat(opacity)
            m.blendMode = .alpha
            m.transparencyMode = .dualLayer
        } else if scalar(p, "Opacity") == nil, let tf = scalar(p, "TransparencyFactor"), tf > 0.001, tf < 0.999 {
            m.transparency = CGFloat(1 - tf)
            m.blendMode = .alpha
            m.transparencyMode = .dualLayer
        }

        for c in childrenOf[key] ?? [] where objects[c.key]?.name == "Texture" {
            guard let img = textureImage(c.key) else { continue }
            let prop = c.prop ?? ""
            let target: SCNMaterialProperty?
            switch prop {
            case "DiffuseColor", "Diffuse", "Maya|baseColor", "base_color", "", "Maya|TEX_color_map":
                target = isImageContents(m.diffuse.contents) ? nil : m.diffuse
            case "NormalMap", "Bump", "Maya|normalCamera", "Maya|TEX_normal_map":
                target = m.normal
            case "EmissiveColor", "Emissive", "Maya|TEX_emissive_map":
                target = m.emission
            case "Maya|TEX_roughness_map":
                target = m.roughness
            case "Maya|TEX_metallic_map":
                target = m.metalness
            case "Maya|TEX_ao_map":
                target = m.ambientOcclusion
            default:
                target = nil
            }
            guard let target else { continue }
            target.contents = img
            MeshBuilder.configureTexture(target)
        }
        materialCache[key] = m
        return m
    }

    func textureImage(_ key: String) -> CGImage? {
        guard let t = objects[key] else { return nil }
        // Embedded media.
        for c in childrenOf[key] ?? [] {
            guard let video = objects[c.key], video.name == "Video" else { continue }
            if let content = video.first("Content")?.props.first {
                var data: Data?
                if case .raw(let d) = content, !d.isEmpty { data = d }
                if case .string(let s) = content, !s.isEmpty { data = Data(base64Encoded: s, options: .ignoreUnknownCharacters) }
                if let data, let img = ImageLoader.cgImage(data: data) { return img }
            }
            for field in ["RelativeFilename", "Filename", "FileName"] {
                if let name = video.first(field)?.props.first?.string,
                   let url = ImageLoader.resolveTexture(name, relativeTo: baseURL, modelName: modelName),
                   let img = ImageLoader.cgImage(url: url) { return img }
            }
        }
        for field in ["RelativeFilename", "FileName", "Filename"] {
            if let name = t.first(field)?.props.first?.string,
               let url = ImageLoader.resolveTexture(name, relativeTo: baseURL, modelName: modelName),
               let img = ImageLoader.cgImage(url: url) { return img }
        }
        return nil
    }
}
