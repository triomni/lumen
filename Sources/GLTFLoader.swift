import Foundation
import SceneKit
import AppKit
import simd

/// glTF 2.0 / GLB loader: meshes, PBR materials, textures, node hierarchy, skins and node animations.
final class GLTFLoader {

    // MARK: Schema (subset)

    struct Empty: Decodable {}

    struct Document: Decodable {
        var scene: Int?
        var scenes: [SceneDef]?
        var nodes: [Node]?
        var meshes: [Mesh]?
        var accessors: [Accessor]?
        var bufferViews: [BufferView]?
        var buffers: [Buffer]?
        var materials: [Material]?
        var textures: [Texture]?
        var images: [Image]?
        var samplers: [Sampler]?
        var animations: [Animation]?
        var skins: [Skin]?
        var extensionsRequired: [String]?
    }
    struct SceneDef: Decodable { var nodes: [Int]? }
    struct Node: Decodable {
        var name: String?
        var children: [Int]?
        var mesh: Int?
        var skin: Int?
        var matrix: [Float]?
        var translation: [Float]?
        var rotation: [Float]?
        var scale: [Float]?
    }
    struct Mesh: Decodable { var name: String?; var primitives: [Primitive] }
    struct PrimitiveExt: Decodable { var KHR_draco_mesh_compression: Empty? }
    struct Primitive: Decodable {
        var attributes: [String: Int]
        var indices: Int?
        var material: Int?
        var mode: Int?
        var extensions: PrimitiveExt?
    }
    struct SparseIndices: Decodable { var bufferView: Int; var byteOffset: Int?; var componentType: Int }
    struct SparseValues: Decodable { var bufferView: Int; var byteOffset: Int? }
    struct Sparse: Decodable { var count: Int; var indices: SparseIndices; var values: SparseValues }
    struct Accessor: Decodable {
        var bufferView: Int?
        var byteOffset: Int?
        var componentType: Int
        var normalized: Bool?
        var count: Int
        var type: String
        var sparse: Sparse?
    }
    struct BufferView: Decodable { var buffer: Int; var byteOffset: Int?; var byteLength: Int; var byteStride: Int? }
    struct Buffer: Decodable { var uri: String?; var byteLength: Int? }
    struct TextureTransform: Decodable { var offset: [Float]?; var scale: [Float]?; var texCoord: Int? }
    struct TextureInfoExt: Decodable { var KHR_texture_transform: TextureTransform? }
    struct TextureInfo: Decodable {
        var index: Int
        var texCoord: Int?
        var scale: Float?
        var strength: Float?
        var extensions: TextureInfoExt?
    }
    struct PBR: Decodable {
        var baseColorFactor: [Float]?
        var baseColorTexture: TextureInfo?
        var metallicFactor: Float?
        var roughnessFactor: Float?
        var metallicRoughnessTexture: TextureInfo?
    }
    struct EmissiveStrength: Decodable { var emissiveStrength: Float? }
    struct Transmission: Decodable { var transmissionFactor: Float? }
    struct SpecGloss: Decodable {
        var diffuseFactor: [Float]?
        var diffuseTexture: TextureInfo?
        var glossinessFactor: Float?
    }
    struct MaterialExt: Decodable {
        var KHR_materials_unlit: Empty?
        var KHR_materials_emissive_strength: EmissiveStrength?
        var KHR_materials_transmission: Transmission?
        var KHR_materials_pbrSpecularGlossiness: SpecGloss?
    }
    struct Material: Decodable {
        var name: String?
        var pbrMetallicRoughness: PBR?
        var normalTexture: TextureInfo?
        var occlusionTexture: TextureInfo?
        var emissiveTexture: TextureInfo?
        var emissiveFactor: [Float]?
        var alphaMode: String?
        var alphaCutoff: Float?
        var doubleSided: Bool?
        var extensions: MaterialExt?
    }
    struct SourceRef: Decodable { var source: Int? }
    struct TextureExt: Decodable { var EXT_texture_webp: SourceRef?; var MSFT_texture_dds: SourceRef? }
    struct Texture: Decodable { var sampler: Int?; var source: Int?; var extensions: TextureExt? }
    struct Image: Decodable { var uri: String?; var mimeType: String?; var bufferView: Int? }
    struct Sampler: Decodable { var wrapS: Int?; var wrapT: Int?; var magFilter: Int? }
    struct Channel: Decodable { var sampler: Int; var target: Target }
    struct Target: Decodable { var node: Int?; var path: String }
    struct AnimSampler: Decodable { var input: Int; var output: Int; var interpolation: String? }
    struct Animation: Decodable { var name: String?; var channels: [Channel]; var samplers: [AnimSampler] }
    struct Skin: Decodable { var inverseBindMatrices: Int?; var joints: [Int] }

    // MARK: State

    private let doc: Document
    private let baseURL: URL
    private var buffers: [Data] = []
    private var imageCache: [Int: CGImage] = [:]
    private var failedImages = Set<Int>()
    private var materialCache: [Int: SCNMaterial] = [:]
    private var nodeMap: [Int: SCNNode] = [:]
    private var skinJobs: [(node: SCNNode, geometry: SCNGeometry, primitive: Primitive, skin: Int)] = []
    private lazy var defaultMaterial: SCNMaterial = MeshBuilder.material(color: NSColor(white: 0.8, alpha: 1), roughness: 0.5)

    private init(doc: Document, baseURL: URL) {
        self.doc = doc
        self.baseURL = baseURL
    }

    // MARK: Entry

    static func load(url: URL) throws -> SCNNode {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var json = data
        var bin: Data?
        if data.count >= 12, data.prefix(4) == Data([0x67, 0x6C, 0x54, 0x46]) {
            func u32(_ o: Int) -> UInt32 { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self) } }
            var off = 12
            var jsonChunk: Data?
            while off + 8 <= data.count {
                let len = Int(u32(off)), type = u32(off + 4)
                let start = off + 8
                guard start + len <= data.count else { break }
                if type == 0x4E4F_534A { jsonChunk = data.subdata(in: start..<start + len) }
                else if type == 0x004E_4942 && bin == nil { bin = data.subdata(in: start..<start + len) }
                off = start + ((len + 3) & ~3)
            }
            guard let j = jsonChunk else { throw LoadError.invalidFile("GLB ohne JSON-Block") }
            json = j
        }
        let doc: Document
        do {
            doc = try JSONDecoder().decode(Document.self, from: json)
        } catch {
            throw LoadError.invalidFile("Ungültiges glTF-JSON")
        }
        let required = doc.extensionsRequired ?? []
        if required.contains("KHR_draco_mesh_compression") || required.contains("EXT_meshopt_compression") {
            throw LoadError.unsupportedFeature("Diese glTF-Datei nutzt Draco- oder Meshopt-Kompression. Exportiere sie bitte ohne Mesh-Kompression.")
        }
        let loader = GLTFLoader(doc: doc, baseURL: url.deletingLastPathComponent())
        try loader.loadBuffers(bin: bin)
        return try loader.buildScene()
    }

    // MARK: Buffers

    private func resolve(_ uri: String) -> URL {
        baseURL.appendingPathComponent(uri.removingPercentEncoding ?? uri)
    }

    private static func decodeDataURI(_ uri: String) -> Data? {
        guard uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        let header = uri[..<comma]
        let payload = String(uri[uri.index(after: comma)...])
        if header.contains(";base64") {
            return Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
        }
        return payload.removingPercentEncoding?.data(using: .utf8)
    }

    private func loadBuffers(bin: Data?) throws {
        for (i, b) in (doc.buffers ?? []).enumerated() {
            if let uri = b.uri {
                if uri.hasPrefix("data:") {
                    guard let d = Self.decodeDataURI(uri) else { throw LoadError.invalidFile("Eingebetteter Puffer \(i) ist beschädigt") }
                    buffers.append(d)
                } else {
                    let u = resolve(uri)
                    guard let d = try? Data(contentsOf: u, options: .mappedIfSafe) else {
                        throw LoadError.invalidFile("Die Puffer-Datei „\(uri)“ fehlt neben der glTF-Datei")
                    }
                    buffers.append(d)
                }
            } else if i == 0, let bin {
                buffers.append(bin)
            } else {
                buffers.append(Data())
            }
        }
    }

    // MARK: Accessors

    private static func componentCount(_ type: String) -> Int {
        switch type {
        case "SCALAR": return 1
        case "VEC2": return 2
        case "VEC3": return 3
        case "VEC4", "MAT2": return 4
        case "MAT3": return 9
        case "MAT4": return 16
        default: return 1
        }
    }

    private static func componentSize(_ t: Int) -> Int {
        switch t {
        case 5120, 5121: return 1
        case 5122, 5123: return 2
        default: return 4
        }
    }

    private static func decode(_ raw: UnsafeRawBufferPointer, start: Int, stride: Int, count: Int,
                               comps: Int, type: Int, normalized: Bool, into out: inout [Float]) {
        out.withUnsafeMutableBufferPointer { o in
            if type == 5126 && stride == comps * 4 {
                // Tightly packed floats – bulk copy.
                memcpy(o.baseAddress!, raw.baseAddress! + start, count * comps * 4)
                return
            }
            for i in 0..<count {
                let base = start + i * stride
                for c in 0..<comps {
                    let v: Float
                    switch type {
                    case 5126:
                        v = raw.loadUnaligned(fromByteOffset: base + c * 4, as: Float.self)
                    case 5121:
                        let x = raw.load(fromByteOffset: base + c, as: UInt8.self)
                        v = normalized ? Float(x) / 255 : Float(x)
                    case 5120:
                        let x = raw.load(fromByteOffset: base + c, as: Int8.self)
                        v = normalized ? max(Float(x) / 127, -1) : Float(x)
                    case 5123:
                        let x = raw.loadUnaligned(fromByteOffset: base + c * 2, as: UInt16.self)
                        v = normalized ? Float(x) / 65535 : Float(x)
                    case 5122:
                        let x = raw.loadUnaligned(fromByteOffset: base + c * 2, as: Int16.self)
                        v = normalized ? max(Float(x) / 32767, -1) : Float(x)
                    case 5125:
                        v = Float(raw.loadUnaligned(fromByteOffset: base + c * 4, as: UInt32.self))
                    default:
                        v = 0
                    }
                    o[i * comps + c] = v
                }
            }
        }
    }

    private func viewBytes(_ bvIndex: Int, extraOffset: Int, count: Int, elementSize: Int) throws -> (Data, Int, Int) {
        guard let bv = doc.bufferViews?[safe: bvIndex], let buf = buffers[safe: bv.buffer] else {
            throw LoadError.invalidFile("BufferView \(bvIndex) fehlt")
        }
        let stride = (bv.byteStride ?? 0) > 0 ? bv.byteStride! : elementSize
        let start = (bv.byteOffset ?? 0) + extraOffset
        if count > 0 {
            guard start >= 0, start + (count - 1) * stride + elementSize <= buf.count else {
                throw LoadError.invalidFile("Daten liegen außerhalb des Puffers")
            }
        }
        return (buf, start, stride)
    }

    private func readAccessor(_ index: Int) throws -> (values: [Float], components: Int) {
        guard let acc = doc.accessors?[safe: index] else { throw LoadError.invalidFile("Accessor \(index) fehlt") }
        let comps = Self.componentCount(acc.type)
        let csize = Self.componentSize(acc.componentType)
        let normalized = acc.normalized ?? false
        var out = [Float](repeating: 0, count: acc.count * comps)
        if let bvi = acc.bufferView {
            let (buf, start, stride) = try viewBytes(bvi, extraOffset: acc.byteOffset ?? 0, count: acc.count, elementSize: comps * csize)
            if acc.count > 0 {
                buf.withUnsafeBytes { raw in
                    Self.decode(raw, start: start, stride: stride, count: acc.count, comps: comps,
                                type: acc.componentType, normalized: normalized, into: &out)
                }
            }
        }
        if let sp = acc.sparse, sp.count > 0 {
            let idx = try readInts(bufferView: sp.indices.bufferView, offset: sp.indices.byteOffset ?? 0,
                                   count: sp.count, componentType: sp.indices.componentType)
            var vals = [Float](repeating: 0, count: sp.count * comps)
            let (buf, start, _) = try viewBytes(sp.values.bufferView, extraOffset: sp.values.byteOffset ?? 0,
                                                count: sp.count, elementSize: comps * csize)
            buf.withUnsafeBytes { raw in
                Self.decode(raw, start: start, stride: comps * csize, count: sp.count, comps: comps,
                            type: acc.componentType, normalized: normalized, into: &vals)
            }
            for (k, target) in idx.enumerated() where Int(target) < acc.count {
                for c in 0..<comps { out[Int(target) * comps + c] = vals[k * comps + c] }
            }
        }
        return (out, comps)
    }

    private func readInts(bufferView: Int, offset: Int, count: Int, componentType: Int) throws -> [UInt32] {
        let csize = Self.componentSize(componentType)
        let (buf, start, stride) = try viewBytes(bufferView, extraOffset: offset, count: count, elementSize: csize)
        var out = [UInt32](repeating: 0, count: count)
        buf.withUnsafeBytes { raw in
            for i in 0..<count {
                let o = start + i * stride
                switch componentType {
                case 5121: out[i] = UInt32(raw.load(fromByteOffset: o, as: UInt8.self))
                case 5123: out[i] = UInt32(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                default: out[i] = raw.loadUnaligned(fromByteOffset: o, as: UInt32.self)
                }
            }
        }
        return out
    }

    private func readIndices(_ index: Int) throws -> [UInt32] {
        guard let acc = doc.accessors?[safe: index] else { throw LoadError.invalidFile("Index-Accessor fehlt") }
        guard let bv = acc.bufferView else { return (0..<UInt32(acc.count)).map { $0 } }
        return try readInts(bufferView: bv, offset: acc.byteOffset ?? 0, count: acc.count, componentType: acc.componentType)
    }

    // MARK: Images & materials

    private func image(forTexture texIndex: Int) -> CGImage? {
        guard let tex = doc.textures?[safe: texIndex] else { return nil }
        guard let si = tex.source ?? tex.extensions?.EXT_texture_webp?.source ?? tex.extensions?.MSFT_texture_dds?.source else { return nil }
        if let c = imageCache[si] { return c }
        if failedImages.contains(si) { return nil }
        guard let img = doc.images?[safe: si] else { return nil }
        var data: Data?
        if let bvi = img.bufferView, let bv = doc.bufferViews?[safe: bvi], let buf = buffers[safe: bv.buffer] {
            let s = bv.byteOffset ?? 0
            if s + bv.byteLength <= buf.count { data = buf.subdata(in: s..<s + bv.byteLength) }
        } else if let uri = img.uri {
            data = uri.hasPrefix("data:") ? Self.decodeDataURI(uri) : (try? Data(contentsOf: resolve(uri)))
        }
        guard let d = data, let cg = ImageLoader.cgImage(data: d) else {
            failedImages.insert(si)
            return nil
        }
        imageCache[si] = cg
        return cg
    }

    @discardableResult
    private func apply(_ info: TextureInfo?, to prop: SCNMaterialProperty, texture texIndex: Int? = nil) -> Bool {
        guard let info, let img = image(forTexture: info.index) else { return false }
        prop.contents = img
        let transform = info.extensions?.KHR_texture_transform
        prop.mappingChannel = transform?.texCoord ?? info.texCoord ?? 0
        MeshBuilder.configureTexture(prop)
        if let sampler = doc.textures?[safe: info.index]?.sampler.flatMap({ doc.samplers?[safe: $0] }) {
            prop.wrapS = Self.wrap(sampler.wrapS)
            prop.wrapT = Self.wrap(sampler.wrapT)
            if sampler.magFilter == 9728 { prop.magnificationFilter = .nearest }
        }
        if let t = transform {
            let s = t.scale ?? [1, 1], o = t.offset ?? [0, 0]
            if s.count == 2, o.count == 2 {
                prop.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeScale(CGFloat(s[0]), CGFloat(s[1]), 1),
                                                        SCNMatrix4MakeTranslation(CGFloat(o[0]), CGFloat(o[1]), 0))
            }
        }
        return true
    }

    private static func wrap(_ v: Int?) -> SCNWrapMode {
        switch v {
        case 33071: return .clamp
        case 33648: return .mirror
        default: return .repeat
        }
    }

    private func material(_ index: Int?) -> SCNMaterial {
        guard let index, let mat = doc.materials?[safe: index] else { return defaultMaterial }
        if let c = materialCache[index] { return c }
        let m = SCNMaterial()
        m.name = mat.name
        m.lightingModel = .physicallyBased

        var baseFactor: [Float] = [1, 1, 1, 1]
        var hasBaseTexture = false
        if let pbr = mat.pbrMetallicRoughness {
            baseFactor = pbr.baseColorFactor ?? baseFactor
            hasBaseTexture = apply(pbr.baseColorTexture, to: m.diffuse)
            let mf = pbr.metallicFactor ?? 1, rf = pbr.roughnessFactor ?? 1
            if let t = pbr.metallicRoughnessTexture, image(forTexture: t.index) != nil {
                apply(t, to: m.metalness)
                m.metalness.textureComponents = .blue
                m.metalness.intensity = CGFloat(mf)
                apply(t, to: m.roughness)
                m.roughness.textureComponents = .green
                m.roughness.intensity = CGFloat(rf)
            } else {
                m.metalness.contents = NSNumber(value: mf)
                m.roughness.contents = NSNumber(value: rf)
            }
        } else if let sg = mat.extensions?.KHR_materials_pbrSpecularGlossiness {
            baseFactor = sg.diffuseFactor ?? baseFactor
            hasBaseTexture = apply(sg.diffuseTexture, to: m.diffuse)
            m.metalness.contents = NSNumber(value: 0)
            m.roughness.contents = NSNumber(value: 1 - (sg.glossinessFactor ?? 1))
        } else {
            m.metalness.contents = NSNumber(value: 0)
            m.roughness.contents = NSNumber(value: 0.5)
        }
        if baseFactor.count < 4 { baseFactor += Array(repeating: 1, count: 4 - baseFactor.count) }
        if hasBaseTexture {
            if baseFactor[0] < 0.999 || baseFactor[1] < 0.999 || baseFactor[2] < 0.999 {
                m.multiply.contents = linearColor(baseFactor[0], baseFactor[1], baseFactor[2])
            }
        } else {
            m.diffuse.contents = linearColor(baseFactor[0], baseFactor[1], baseFactor[2])
        }

        if let nt = mat.normalTexture, apply(nt, to: m.normal) {
            m.normal.intensity = CGFloat(nt.scale ?? 1)
        }
        if let ot = mat.occlusionTexture, apply(ot, to: m.ambientOcclusion) {
            m.ambientOcclusion.textureComponents = .red
            m.ambientOcclusion.intensity = CGFloat(ot.strength ?? 1)
        }
        let ef = mat.emissiveFactor ?? [0, 0, 0]
        let strength = mat.extensions?.KHR_materials_emissive_strength?.emissiveStrength ?? 1
        let efMax = ef.max() ?? 0
        if efMax > 0 {
            if apply(mat.emissiveTexture, to: m.emission) {
                m.emission.intensity = CGFloat(efMax * strength)
            } else if ef.count >= 3 {
                m.emission.contents = linearColor(ef[0] / efMax, ef[1] / efMax, ef[2] / efMax)
                m.emission.intensity = CGFloat(efMax * strength)
            }
        }

        let alpha = baseFactor[3]
        switch mat.alphaMode ?? "OPAQUE" {
        case "BLEND":
            m.blendMode = .alpha
            m.transparencyMode = .dualLayer
            m.transparency = CGFloat(alpha)
        case "MASK":
            let cutoff = mat.alphaCutoff ?? 0.5
            m.shaderModifiers = [
                .surface: "if (_surface.diffuse.a < \(cutoff)) { discard_fragment(); }\n_surface.diffuse.a = 1.0;",
                .fragment: "_output.color.a = 1.0;"
            ]
        default:
            if hasBaseTexture {
                m.shaderModifiers = [.fragment: "_output.color.a = 1.0;"]
            }
        }
        if let tr = mat.extensions?.KHR_materials_transmission?.transmissionFactor, tr > 0 {
            m.blendMode = .alpha
            m.transparencyMode = .dualLayer
            m.transparency = CGFloat(max(0.15, 1 - 0.8 * tr))
            m.shaderModifiers = nil
        }
        m.isDoubleSided = mat.doubleSided ?? false
        if mat.extensions?.KHR_materials_unlit != nil {
            m.lightingModel = .constant
        }
        materialCache[index] = m
        return m
    }

    // MARK: Geometry

    private func makeGeometry(_ p: Primitive) throws -> SCNGeometry? {
        if p.extensions?.KHR_draco_mesh_compression != nil {
            throw LoadError.unsupportedFeature("Diese glTF-Datei nutzt Draco-Kompression. Exportiere sie bitte ohne Mesh-Kompression.")
        }
        guard let posIndex = p.attributes["POSITION"] else { return nil }
        let posAcc = try readAccessor(posIndex)
        guard posAcc.components == 3 else { return nil }
        let pos = posAcc.values
        let vcount = pos.count / 3
        guard vcount > 0 else { return nil }

        var indices: [UInt32]
        if let ii = p.indices {
            indices = try readIndices(ii)
        } else {
            indices = (0..<UInt32(vcount)).map { $0 }
        }
        if indices.contains(where: { Int($0) >= vcount }) {
            throw LoadError.invalidFile("Ungültige Vertex-Indizes")
        }

        var primType: SCNGeometryPrimitiveType = .triangles
        let mode = p.mode ?? 4
        switch mode {
        case 0:
            primType = .point
        case 1:
            primType = .line
            if indices.count % 2 != 0 { indices.removeLast() }
        case 2, 3:
            var l: [UInt32] = []
            if indices.count >= 2 {
                for i in 0..<(indices.count - 1) { l.append(indices[i]); l.append(indices[i + 1]) }
                if mode == 2 { l.append(indices[indices.count - 1]); l.append(indices[0]) }
            }
            indices = l
            primType = .line
        case 5:
            var t: [UInt32] = []
            if indices.count >= 3 {
                for i in 0..<(indices.count - 2) {
                    if i % 2 == 0 { t += [indices[i], indices[i + 1], indices[i + 2]] }
                    else { t += [indices[i + 1], indices[i], indices[i + 2]] }
                }
            }
            indices = t
        case 6:
            var t: [UInt32] = []
            if indices.count >= 3 {
                for i in 1..<(indices.count - 1) { t += [indices[0], indices[i], indices[i + 1]] }
            }
            indices = t
        default:
            break
        }
        if primType == .triangles { indices.removeLast(indices.count % 3) }
        guard !indices.isEmpty else { return nil }

        var sources = [MeshBuilder.floatSource(pos, components: 3, semantic: .vertex)]
        if let ni = p.attributes["NORMAL"], let n = try? readAccessor(ni), n.components == 3, n.values.count == pos.count {
            sources.append(MeshBuilder.floatSource(n.values, components: 3, semantic: .normal))
        } else if primType == .triangles {
            var p3 = [SIMD3<Float>](repeating: .zero, count: vcount)
            for i in 0..<vcount { p3[i] = SIMD3(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]) }
            sources.append(MeshBuilder.vectorSource(MeshBuilder.smoothNormals(positions: p3, indices: indices), semantic: .normal))
        }
        for key in ["TEXCOORD_0", "TEXCOORD_1"] {
            guard let ti = p.attributes[key], let t = try? readAccessor(ti), t.components == 2, t.values.count / 2 == vcount else { break }
            sources.append(MeshBuilder.floatSource(t.values, components: 2, semantic: .texcoord))
        }
        if let ci = p.attributes["COLOR_0"], let c = try? readAccessor(ci),
           c.components == 3 || c.components == 4, c.values.count / c.components == vcount {
            sources.append(MeshBuilder.floatSource(c.values, components: c.components, semantic: .color))
        }
        let g = SCNGeometry(sources: sources, elements: [MeshBuilder.element(indices, primType)])
        g.materials = [material(p.material)]
        return g
    }

    // MARK: Nodes

    private func buildNode(_ index: Int, depth: Int) throws -> SCNNode {
        let node = SCNNode()
        guard depth < 512, nodeMap[index] == nil, let n = doc.nodes?[safe: index] else { return node }
        nodeMap[index] = node
        node.name = n.name
        if let m = n.matrix, m.count == 16 {
            node.simdTransform = simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]),
                                                         SIMD4(m[4], m[5], m[6], m[7]),
                                                         SIMD4(m[8], m[9], m[10], m[11]),
                                                         SIMD4(m[12], m[13], m[14], m[15])))
        } else {
            if let t = n.translation, t.count == 3 { node.simdPosition = SIMD3(t[0], t[1], t[2]) }
            if let r = n.rotation, r.count == 4 {
                let q = simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3])
                node.simdOrientation = simd_length(q.vector) > 0 ? simd_normalize(q) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            }
            if let s = n.scale, s.count == 3 { node.simdScale = SIMD3(s[0], s[1], s[2]) }
        }
        if let mi = n.mesh, let mesh = doc.meshes?[safe: mi] {
            for prim in mesh.primitives {
                guard let g = try makeGeometry(prim) else { continue }
                let pn = SCNNode(geometry: g)
                pn.name = mesh.name
                node.addChildNode(pn)
                if let skin = n.skin { skinJobs.append((pn, g, prim, skin)) }
            }
        }
        for c in n.children ?? [] {
            node.addChildNode(try buildNode(c, depth: depth + 1))
        }
        return node
    }

    private func buildSkins() {
        for job in skinJobs {
            guard let skin = doc.skins?[safe: job.skin] else { continue }
            let bones = skin.joints.compactMap { nodeMap[$0] }
            guard !bones.isEmpty, bones.count == skin.joints.count,
                  let ji = job.primitive.attributes["JOINTS_0"], let wi = job.primitive.attributes["WEIGHTS_0"],
                  let j = try? readAccessor(ji), let w = try? readAccessor(wi),
                  j.components == 4, w.components == 4, j.values.count == w.values.count else { continue }
            let vcount = j.values.count / 4
            guard vcount == job.geometry.sources(for: .vertex).first?.vectorCount else { continue }
            var ibms: [NSValue] = []
            if let ii = skin.inverseBindMatrices, let m = try? readAccessor(ii), m.components == 16, m.values.count >= bones.count * 16 {
                for k in 0..<bones.count {
                    let s = k * 16
                    let v = m.values
                    let mat = simd_float4x4(columns: (SIMD4(v[s], v[s + 1], v[s + 2], v[s + 3]),
                                                      SIMD4(v[s + 4], v[s + 5], v[s + 6], v[s + 7]),
                                                      SIMD4(v[s + 8], v[s + 9], v[s + 10], v[s + 11]),
                                                      SIMD4(v[s + 12], v[s + 13], v[s + 14], v[s + 15])))
                    ibms.append(NSValue(scnMatrix4: SCNMatrix4(mat)))
                }
            } else {
                ibms = Array(repeating: NSValue(scnMatrix4: SCNMatrix4Identity), count: bones.count)
            }
            let maxBone = Float(bones.count - 1)
            let jointData: [UInt16] = j.values.map { UInt16(max(0, min(maxBone, $0))) }
            let jSrc = SCNGeometrySource(data: jointData.withUnsafeBufferPointer { Data(buffer: $0) },
                                         semantic: .boneIndices, vectorCount: vcount,
                                         usesFloatComponents: false, componentsPerVector: 4,
                                         bytesPerComponent: 2, dataOffset: 0, dataStride: 8)
            let wSrc = MeshBuilder.floatSource(w.values, components: 4, semantic: .boneWeights)
            let skinner = SCNSkinner(baseGeometry: job.geometry, bones: bones,
                                     boneInverseBindTransforms: ibms, boneWeights: wSrc, boneIndices: jSrc)
            skinner.skeleton = job.node
            job.node.skinner = skinner
        }
    }

    private func buildAnimations() {
        guard let anim = doc.animations?.first else { return }
        var tracks: [(node: SCNNode, keyPath: String, times: [Float], values: [NSValue])] = []
        var maxTime: Float = 0
        for ch in anim.channels {
            guard let ni = ch.target.node, let node = nodeMap[ni], let s = anim.samplers[safe: ch.sampler],
                  let input = try? readAccessor(s.input), let output = try? readAccessor(s.output),
                  !input.values.isEmpty else { continue }
            let keyPath: String
            switch ch.target.path {
            case "translation": keyPath = "position"
            case "rotation": keyPath = "orientation"
            case "scale": keyPath = "scale"
            default: continue
            }
            let cubic = (s.interpolation ?? "LINEAR") == "CUBICSPLINE"
            let comps = output.components
            let v = output.values
            var values: [NSValue] = []
            for k in 0..<input.values.count {
                let base = (cubic ? k * 3 + 1 : k) * comps
                guard base + comps <= v.count else { break }
                if comps == 4 {
                    var q = SIMD4<Float>(v[base], v[base + 1], v[base + 2], v[base + 3])
                    let l = simd_length(q); if l > 0 { q /= l }
                    values.append(NSValue(scnVector4: SCNVector4(q.x, q.y, q.z, q.w)))
                } else if comps == 3 {
                    values.append(NSValue(scnVector3: SCNVector3(v[base], v[base + 1], v[base + 2])))
                }
            }
            guard values.count == input.values.count else { continue }
            maxTime = max(maxTime, input.values.last!)
            tracks.append((node, keyPath, input.values, values))
        }
        guard maxTime > 0 else { return }
        for t in tracks {
            let a = CAKeyframeAnimation(keyPath: t.keyPath)
            var keyTimes = t.times.map { NSNumber(value: Double(max(0, min(1, $0 / maxTime)))) }
            var values = t.values
            if t.times.first! > 0 { keyTimes.insert(0, at: 0); values.insert(values[0], at: 0) }
            if t.times.last! < maxTime { keyTimes.append(1); values.append(values[values.count - 1]) }
            a.keyTimes = keyTimes
            a.values = values
            a.duration = CFTimeInterval(maxTime)
            a.repeatCount = .infinity
            a.calculationMode = .linear
            a.isRemovedOnCompletion = false
            let scnAnim = SCNAnimation(caAnimation: a)
            t.node.addAnimation(scnAnim, forKey: "gltf.\(t.keyPath)")
        }
    }

    private func buildScene() throws -> SCNNode {
        let root = SCNNode()
        root.name = "glTF"
        var roots: [Int] = []
        if let scenes = doc.scenes, let s = scenes[safe: doc.scene ?? 0], let ns = s.nodes {
            roots = ns
        } else {
            let childSet = Set((doc.nodes ?? []).flatMap { $0.children ?? [] })
            roots = (0..<(doc.nodes?.count ?? 0)).filter { !childSet.contains($0) }
        }
        for r in roots { root.addChildNode(try buildNode(r, depth: 0)) }
        buildSkins()
        buildAnimations()
        return root
    }
}
