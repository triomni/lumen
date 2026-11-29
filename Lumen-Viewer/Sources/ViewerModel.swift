import SwiftUI
import SceneKit
import AppKit
import Metal
import UniformTypeIdentifiers

@MainActor
final class ViewerModel: ObservableObject {
    static let shared = ViewerModel()

    enum Phase: Equatable {
        case empty
        case loading(String)
        case loaded
        case failed(String)
    }

    enum DisplayMode: String, CaseIterable, Identifiable {
        case shaded, clay, overlay, wireframe, normals, uv
        var id: String { rawValue }
        var title: String {
            switch self {
            case .shaded: return "Schattiert"
            case .clay: return "Ton"
            case .overlay: return "Schattiert mit Gitter"
            case .wireframe: return "Drahtgitter"
            case .normals: return "Normalen"
            case .uv: return "UV-Prüfmuster"
            }
        }
        var icon: String {
            switch self {
            case .shaded: return "cube.fill"
            case .clay: return "circle.lefthalf.filled"
            case .overlay: return "square.grid.3x3.square"
            case .wireframe: return "cube.transparent"
            case .normals: return "rainbow"
            case .uv: return "checkerboard.rectangle"
            }
        }
    }

    enum BackgroundMode: String, CaseIterable, Identifiable {
        case environment, gradient, color
        var id: String { rawValue }
        var title: String {
            switch self {
            case .environment: return "Umgebung"
            case .gradient: return "Verlauf"
            case .color: return "Farbe"
            }
        }
    }

    // MARK: Published state

    @Published private(set) var phase: Phase = .empty
    @Published private(set) var fileURL: URL?
    @Published private(set) var formatName = ""
    @Published private(set) var stats = ModelStats()
    @Published private(set) var dimensions = SIMD3<Float>(repeating: 0)
    @Published private(set) var recentFiles: [URL] = []
    @Published var showInspector = true
    @Published var showInfo = true

    // MARK: Settings

    @Published var displayMode: DisplayMode = .shaded { didSet { applyDisplayMode() } }
    @Published var environment: EnvironmentPreset = .studio { didSet { customHDRI = nil } }
    @Published var customHDRI: URL? { didSet { applyEnvironment() } }
    @Published var environmentIntensity = 1.0 { didSet { applyEnvironmentIntensity() } }
    @Published var environmentRotation = 0.0 { didSet { applyEnvironmentRotation() } }
    @Published var backgroundMode: BackgroundMode = .environment { didSet { applyBackground() } }
    @Published var backgroundColor = Color(red: 0.17, green: 0.18, blue: 0.21) { didSet { applyBackground() } }

    @Published var keyLightEnabled = true { didSet { applyLights() } }
    @Published var keyIntensity = 1.0 { didSet { applyLights() } }
    @Published var keyAzimuth = -50.0 { didSet { applyLights() } }
    @Published var keyElevation = 40.0 { didSet { applyLights() } }
    @Published var keyTemperature = 5600.0 { didSet { applyLights() } }
    @Published var fillLightEnabled = true { didSet { applyLights() } }
    @Published var shadowsEnabled = true { didSet { applyLights() } }
    @Published var shadowSoftness = 0.4 { didSet { applyLights() } }

    @Published var exposure = 0.0 { didSet { applyCamera() } }
    @Published var bloom = 0.15 { didSet { applyCamera() } }
    @Published var ambientOcclusion = 0.5 { didSet { applyCamera() } }
    @Published var vignette = 0.25 { didSet { applyCamera() } }
    @Published var contrast = 0.0 { didSet { applyCamera() } }
    @Published var saturation = 1.0 { didSet { applyCamera() } }
    @Published var fieldOfView = 35.0 { didSet { applyCamera() } }

    @Published var showFloor = true { didSet { applySceneHelpers() } }
    @Published var showGrid = false { didSet { applySceneHelpers() } }
    @Published var turntable = false { didSet { applyTurntable() } }
    @Published var turntableSpeed = 1.0 { didSet { applyTurntable() } }
    @Published var zUp = false { didSet { if !suppressFit { fitModel(); frameCamera() } } }
    @Published var doubleSided = false { didSet { applyDoubleSided() } }
    @Published var animationsPlaying = true { didSet { applyAnimationPlayback() } }

    // MARK: Scene graph

    let scene = SCNScene()
    let cameraNode = SCNNode()
    private let stageNode = SCNNode()      // turntable rotation
    private let normalizeNode = SCNNode()  // scale + offset onto the floor
    private let axisNode = SCNNode()       // up-axis conversion
    private let keyLightNode = SCNNode()
    private let fillLightNode = SCNNode()
    private let floorNode = SCNNode()
    private let gridNode = SCNNode()
    private var modelNode: SCNNode?
    private weak var view: SCNView?

    private var originalMaterials: [(geometry: SCNGeometry, materials: [SCNMaterial])] = []
    private var originallyDoubleSided = Set<ObjectIdentifier>()
    private var target = SIMD3<Float>(0, 0.5, 0)
    private var radius: Float = 1.2
    private var suppressFit = false
    private var loadToken = UUID()
    private(set) var isDemo = true

    private lazy var clayMaterial: SCNMaterial = {
        let m = MeshBuilder.material(color: NSColor(white: 0.72, alpha: 1), roughness: 0.55)
        m.isDoubleSided = true
        return m
    }()

    private lazy var normalsMaterial: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.isDoubleSided = true
        m.shaderModifiers = [.surface: """
        float3 nWorld = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        _surface.diffuse = float4(nWorld * 0.5 + 0.5, 1.0);
        _surface.emission = float4(0.0);
        """]
        return m
    }()

    private lazy var uvMaterial: SCNMaterial = {
        let m = MeshBuilder.material(color: .white, roughness: 0.6)
        m.diffuse.contents = Self.checkerImage()
        MeshBuilder.configureTexture(m.diffuse)
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(4, 4, 1)
        m.isDoubleSided = true
        return m
    }()

    // MARK: Init

    private init() {
        buildRig()
        recentFiles = (UserDefaults.standard.stringArray(forKey: "recentFiles") ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        installDemo()
        applyAll()
    }

    private func buildRig() {
        let camera = SCNCamera()
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.zNear = 0.01
        camera.zFar = 200
        cameraNode.camera = camera
        cameraNode.name = "Lumen.Camera"
        scene.rootNode.addChildNode(cameraNode)

        scene.rootNode.addChildNode(stageNode)
        stageNode.addChildNode(normalizeNode)
        normalizeNode.addChildNode(axisNode)

        let key = SCNLight()
        key.type = .directional
        key.castsShadow = true
        key.shadowMode = .deferred
        key.shadowMapSize = CGSize(width: 4096, height: 4096)
        key.automaticallyAdjustsShadowProjection = false
        key.zNear = 0.5
        key.zFar = 20
        keyLightNode.light = key
        scene.rootNode.addChildNode(keyLightNode)

        let fill = SCNLight()
        fill.type = .directional
        fill.intensity = 280
        fill.temperature = 7500
        fill.castsShadow = false
        fillLightNode.light = fill
        scene.rootNode.addChildNode(fillLightNode)

        let floor = SCNFloor()
        floor.reflectivity = 0
        let fm = SCNMaterial()
        fm.lightingModel = .shadowOnly
        floor.firstMaterial = fm
        floorNode.geometry = floor
        floorNode.castsShadow = false
        scene.rootNode.addChildNode(floorNode)

        gridNode.geometry = Self.gridGeometry()
        gridNode.castsShadow = false
        gridNode.position = SCNVector3(0, 0.001, 0)
        scene.rootNode.addChildNode(gridNode)
    }

    func attach(_ v: SCNView) {
        view = v
        v.scene = scene
        v.pointOfView = cameraNode
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.inertiaEnabled = true
        v.defaultCameraController.maximumVerticalAngle = 89
        v.defaultCameraController.minimumVerticalAngle = -89
        v.defaultCameraController.target = SCNVector3(target)
        applyAll()
        frameCamera()
    }

    // MARK: Opening

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ModelFormat.all.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Wähle ein 3D-Modell zum Ansehen"
        panel.prompt = "Öffnen"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        guard ModelFormat.isSupported(url) else {
            phase = .failed(LoadError.unsupportedFormat(url.pathExtension).errorDescription ?? "")
            return
        }
        let token = UUID()
        loadToken = token
        phase = .loading(url.lastPathComponent)
        Task.detached(priority: .userInitiated) {
            do {
                let loaded = try SceneLoader.load(url: url)
                await MainActor.run {
                    guard self.loadToken == token else { return }
                    self.install(loaded, url: url)
                }
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                await MainActor.run {
                    guard self.loadToken == token else { return }
                    self.phase = .failed(message)
                }
            }
        }
    }

    /// Synchronous load (used by the command-line renderer).
    func openSynchronously(_ url: URL) throws {
        let loaded = try SceneLoader.load(url: url)
        install(loaded, url: url)
    }

    func dismissError() {
        phase = modelNode != nil && !isDemo ? .loaded : .empty
    }

    private func install(_ loaded: LoadedModel, url: URL) {
        modelNode?.removeFromParentNode()
        let node = loaded.node
        axisNode.addChildNode(node)
        modelNode = node
        isDemo = false
        collectMaterials()
        stats = loaded.stats
        formatName = loaded.format
        fileURL = url
        suppressFit = true
        zUp = loaded.prefersZUp
        suppressFit = false
        fitModel()
        frameCamera()
        applyDisplayMode()
        applyDoubleSided()
        applyTurntable()
        applyAnimationPlayback()
        phase = .loaded
        if loaded.stats.animated {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.refitAnimated() }
        }
        addRecent(url)
    }

    private func addRecent(_ url: URL) {
        var list = recentFiles.filter { $0.standardizedFileURL != url.standardizedFileURL }
        list.insert(url, at: 0)
        recentFiles = Array(list.prefix(8))
        UserDefaults.standard.set(recentFiles.map(\.path), forKey: "recentFiles")
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func clearRecents() {
        recentFiles = []
        UserDefaults.standard.removeObject(forKey: "recentFiles")
    }

    private func collectMaterials() {
        originalMaterials = []
        originallyDoubleSided = []
        modelNode?.enumerateHierarchy { n, _ in
            guard let g = n.geometry else { return }
            originalMaterials.append((g, g.materials))
            for m in g.materials where m.isDoubleSided { originallyDoubleSided.insert(ObjectIdentifier(m)) }
        }
    }

    // MARK: Demo scene

    private func installDemo() {
        let root = SCNNode()
        let base = SCNCylinder(radius: 0.95, height: 0.1)
        base.radialSegmentCount = 96
        base.firstMaterial = MeshBuilder.material(color: NSColor(white: 0.16, alpha: 1), roughness: 0.35)
        let baseNode = SCNNode(geometry: base)
        baseNode.position = SCNVector3(0, 0.05, 0)
        root.addChildNode(baseNode)

        let sphere = SCNSphere(radius: 0.5)
        sphere.segmentCount = 128
        sphere.firstMaterial = MeshBuilder.material(color: NSColor(srgbRed: 0.95, green: 0.95, blue: 0.97, alpha: 1), roughness: 0.08, metalness: 1)
        let sphereNode = SCNNode(geometry: sphere)
        sphereNode.position = SCNVector3(0, 0.66, 0)
        root.addChildNode(sphereNode)

        let torus = SCNTorus(ringRadius: 0.72, pipeRadius: 0.11)
        torus.ringSegmentCount = 160
        torus.pipeSegmentCount = 48
        torus.firstMaterial = MeshBuilder.material(color: NSColor(srgbRed: 1.0, green: 0.76, blue: 0.36, alpha: 1), roughness: 0.22, metalness: 1)
        let torusNode = SCNNode(geometry: torus)
        torusNode.position = SCNVector3(0, 0.66, 0)
        torusNode.eulerAngles = SCNVector3(0.5, 0, 0.25)
        root.addChildNode(torusNode)

        let small = SCNSphere(radius: 0.13)
        small.segmentCount = 64
        small.firstMaterial = MeshBuilder.material(color: NSColor(srgbRed: 0.25, green: 0.5, blue: 1.0, alpha: 1), roughness: 0.3)
        let smallNode = SCNNode(geometry: small)
        smallNode.position = SCNVector3(0.7, 0.23, 0.45)
        root.addChildNode(smallNode)

        axisNode.addChildNode(root)
        modelNode = root
        isDemo = true
        originalMaterials = []
        fitModel()
        frameCamera()
        applyTurntable()
    }

    // MARK: Framing

    /// Transform of `node` into normalizeNode space; optionally from the rendered (animated) state.
    private func toNormalized(_ node: SCNNode, presentation: Bool) -> simd_float4x4 {
        if presentation {
            let rel = axisNode.presentation.simdWorldTransform.inverse * node.presentation.simdWorldTransform
            return axisNode.simdTransform * rel
        }
        return node.simdConvertTransform(matrix_identity_float4x4, to: normalizeNode)
    }

    private func boundingBox(presentation: Bool = false) -> (SIMD3<Float>, SIMD3<Float>)? {
        guard let model = modelNode else { return nil }
        var mn = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var mx = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var found = false
        model.enumerateHierarchy { n, _ in
            guard let g = n.geometry, !n.isHidden else { return }
            let m = toNormalized(n, presentation: presentation)
            // Exact bounds from the vertex data (sampled for very large meshes).
            if let src = g.sources(for: .vertex).first, src.usesFloatComponents, src.bytesPerComponent == 4,
               src.componentsPerVector >= 3, src.vectorCount > 0 {
                let count = src.vectorCount, stride = src.dataStride, offset = src.dataOffset
                let step = max(1, count / 250_000)
                if let skin = Self.skinData(n, count: count, transform: { self.toNormalized($0, presentation: presentation) }) {
                    // Skinned: SceneKit places vertices by their bones, not by the mesh node.
                    src.data.withUnsafeBytes { raw in
                        guard offset + (count - 1) * stride + 12 <= raw.count else { return }
                        var i = 0
                        while i < count {
                            let o = offset + i * stride
                            let p = SIMD4<Float>(raw.loadUnaligned(fromByteOffset: o, as: Float.self),
                                                 raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self),
                                                 raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self), 1)
                            var acc = SIMD4<Float>(repeating: 0)
                            var total: Float = 0
                            for k in 0..<4 {
                                let wgt = skin.weights[i][k]
                                let b = Int(skin.indices[i][k])
                                guard wgt > 0, b >= 0, b < skin.matrices.count else { continue }
                                acc += wgt * (skin.matrices[b] * p)
                                total += wgt
                            }
                            if total > 0 {
                                let v = SIMD3<Float>(acc.x, acc.y, acc.z) / total
                                if v.x.isFinite && v.y.isFinite && v.z.isFinite {
                                    mn = simd_min(mn, v); mx = simd_max(mx, v)
                                    found = true
                                }
                            }
                            i += step
                        }
                    }
                    return
                }
                src.data.withUnsafeBytes { raw in
                    guard offset + (count - 1) * stride + 12 <= raw.count else { return }
                    var i = 0
                    while i < count {
                        let o = offset + i * stride
                        let p = SIMD4<Float>(raw.loadUnaligned(fromByteOffset: o, as: Float.self),
                                             raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self),
                                             raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self), 1)
                        let w = m * p
                        let v = SIMD3<Float>(w.x, w.y, w.z)
                        if v.x.isFinite && v.y.isFinite && v.z.isFinite {
                            mn = simd_min(mn, v); mx = simd_max(mx, v)
                            found = true
                        }
                        i += step
                    }
                }
                return
            }
            let (a, b) = g.boundingBox
            let lo = SIMD3<Float>(Float(a.x), Float(a.y), Float(a.z)), hi = SIMD3<Float>(Float(b.x), Float(b.y), Float(b.z))
            guard lo.x.isFinite, hi.x.isFinite, lo.x <= hi.x else { return }
            for i in 0..<8 {
                let c = SIMD3<Float>(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z)
                let w4 = m * SIMD4<Float>(c, 1)
                let w = SIMD3<Float>(w4.x, w4.y, w4.z)
                guard w.x.isFinite, w.y.isFinite, w.z.isFinite else { continue }
                mn = simd_min(mn, w); mx = simd_max(mx, w)
                found = true
            }
        }
        return found ? (mn, mx) : nil
    }

    private struct SkinData {
        var matrices: [simd_float4x4]
        var weights: [SIMD4<Float>]
        var indices: [SIMD4<Int32>]
    }

    private static func readComponents(_ s: SCNGeometrySource, count: Int) -> [SIMD4<Float>]? {
        guard s.vectorCount >= count, s.componentsPerVector >= 1 else { return nil }
        let comps = min(4, s.componentsPerVector), bpc = s.bytesPerComponent
        let stride = s.dataStride, offset = s.dataOffset
        var out = [SIMD4<Float>](repeating: .zero, count: count)
        let ok = s.data.withUnsafeBytes { raw -> Bool in
            guard count == 0 || offset + (count - 1) * stride + comps * bpc <= raw.count else { return false }
            for i in 0..<count {
                var v = SIMD4<Float>(repeating: 0)
                for c in 0..<comps {
                    let o = offset + i * stride + c * bpc
                    if s.usesFloatComponents {
                        v[c] = bpc == 8 ? Float(raw.loadUnaligned(fromByteOffset: o, as: Double.self))
                                        : raw.loadUnaligned(fromByteOffset: o, as: Float.self)
                    } else {
                        switch bpc {
                        case 1: v[c] = Float(raw.load(fromByteOffset: o, as: UInt8.self))
                        case 2: v[c] = Float(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                        default: v[c] = Float(raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))
                        }
                    }
                }
                out[i] = v
            }
            return true
        }
        return ok ? out : nil
    }

    private static func skinData(_ n: SCNNode, count: Int, transform: (SCNNode) -> simd_float4x4) -> SkinData? {
        guard let skinner = n.skinner, !skinner.bones.isEmpty,
              let w = readComponents(skinner.boneWeights, count: count),
              let idx = readComponents(skinner.boneIndices, count: count) else { return nil }
        let ibms = skinner.boneInverseBindTransforms ?? []
        let mats: [simd_float4x4] = skinner.bones.enumerated().map { k, bone in
            let ibm = ibms[safe: k].map { simd_float4x4($0.scnMatrix4Value) } ?? matrix_identity_float4x4
            return transform(bone) * ibm
        }
        // Single-influence skins store one weight per vertex.
        let weights = skinner.boneWeights.componentsPerVector == 1 ? w.map { SIMD4($0.x, 0, 0, 0) } : w
        return SkinData(matrices: mats, weights: weights, indices: idx.map { SIMD4<Int32>(Int32($0.x), Int32($0.y), Int32($0.z), Int32($0.w)) })
    }

    /// Re-fits using the animated pose actually on screen (call after a frame was rendered).
    func refitAnimated() {
        guard stats.animated, !isDemo else { return }
        fitModel(presentation: true)
        frameCamera()
    }

    private func fitModel(presentation: Bool = false) {
        axisNode.simdEulerAngles = SIMD3(zUp ? -.pi / 2 : 0, 0, 0)
        normalizeNode.simdScale = SIMD3(repeating: 1)
        normalizeNode.simdPosition = .zero
        guard let (mn, mx) = boundingBox(presentation: presentation) else { return }
        let size = mx - mn
        let maxDim = max(size.x, max(size.y, size.z))
        guard maxDim > 0 else { return }
        if !isDemo { dimensions = size }
        let s = 2 / maxDim
        let center = (mn + mx) / 2
        normalizeNode.simdScale = SIMD3(repeating: s)
        normalizeNode.simdPosition = SIMD3(-center.x * s, -mn.y * s, -center.z * s)
        let h = size.y * s
        radius = max(0.3, simd_length(size * s) / 2)
        target = SIMD3(0, h / 2, 0)
        updateLightPositions()
    }

    func frameCamera() {
        guard let cam = cameraNode.camera else { return }
        let fov = Float(fieldOfView) * .pi / 180
        var dist = radius / sin(fov / 2) * 1.18
        if let v = view, v.bounds.width > 0, v.bounds.height > v.bounds.width {
            dist *= Float(v.bounds.height / v.bounds.width)
        }
        let az: Float = 0.62, el: Float = 0.3
        let dir = SIMD3<Float>(sin(az) * cos(el), sin(el), cos(az) * cos(el))
        cameraNode.simdPosition = target + dir * dist
        cameraNode.simdLook(at: target)
        cam.zNear = Double(max(0.001, dist * 0.01))
        cam.zFar = Double(dist * 100)
        if let v = view {
            v.pointOfView = cameraNode
            v.defaultCameraController.target = SCNVector3(target)
        }
    }

    func resetView() {
        stageNode.simdEulerAngles = .zero
        frameCamera()
        applyTurntable()
    }

    // MARK: Apply settings

    private func applyAll() {
        applyEnvironment()
        applyLights()
        applyCamera()
        applySceneHelpers()
        applyDisplayMode()
    }

    private var environmentContents: Any {
        customHDRI ?? EnvironmentLibrary.url(for: environment)
    }

    private func applyEnvironment() {
        scene.lightingEnvironment.contents = environmentContents
        applyEnvironmentIntensity()
        applyBackground()
        applyEnvironmentRotation()
    }

    private func applyEnvironmentIntensity() {
        scene.lightingEnvironment.intensity = CGFloat(environmentIntensity)
        if backgroundMode == .environment {
            scene.background.intensity = CGFloat(max(0.05, environmentIntensity))
        }
    }

    private func applyEnvironmentRotation() {
        let m = SCNMatrix4MakeRotation(CGFloat(environmentRotation * .pi / 180), 0, 1, 0)
        scene.lightingEnvironment.contentsTransform = m
        scene.background.contentsTransform = backgroundMode == .environment ? m : SCNMatrix4Identity
    }

    private func applyBackground() {
        switch backgroundMode {
        case .environment:
            scene.background.contents = customHDRI ?? EnvironmentLibrary.backgroundURL(for: environment)
            scene.background.intensity = CGFloat(max(0.05, environmentIntensity))
        case .gradient:
            scene.background.contents = EnvironmentLibrary.gradientBackground(NSColor(backgroundColor))
            scene.background.intensity = 1
        case .color:
            scene.background.contents = NSColor(backgroundColor)
            scene.background.intensity = 1
        }
        let m = SCNMatrix4MakeRotation(CGFloat(environmentRotation * .pi / 180), 0, 1, 0)
        scene.background.contentsTransform = backgroundMode == .environment ? m : SCNMatrix4Identity
    }

    private func applyLights() {
        guard let key = keyLightNode.light, let fill = fillLightNode.light else { return }
        keyLightNode.isHidden = !keyLightEnabled
        key.intensity = CGFloat(keyIntensity * 1000)
        key.temperature = CGFloat(keyTemperature)
        key.castsShadow = shadowsEnabled
        key.shadowRadius = CGFloat(1 + shadowSoftness * 16)
        key.shadowSampleCount = shadowSoftness > 0.03 ? 24 : 1
        key.shadowColor = NSColor(white: 0, alpha: 0.62)
        fillLightNode.isHidden = !fillLightEnabled
        fill.intensity = CGFloat(260 * keyIntensity)
        updateLightPositions()
    }

    private func updateLightPositions() {
        let az = Float(keyAzimuth) * .pi / 180, el = Float(max(2, keyElevation)) * .pi / 180
        let dir = SIMD3<Float>(sin(az) * cos(el), sin(el), cos(az) * cos(el))
        keyLightNode.simdPosition = target + dir * 8
        keyLightNode.simdLook(at: target)
        keyLightNode.light?.orthographicScale = CGFloat(radius * 1.6)
        let faz = az + .pi * 0.85, fel: Float = 0.3
        let fdir = SIMD3<Float>(sin(faz) * cos(fel), sin(fel), cos(faz) * cos(fel))
        fillLightNode.simdPosition = target + fdir * 8
        fillLightNode.simdLook(at: target)
    }

    private var cameras: [SCNCamera] {
        var list: [SCNCamera] = []
        if let c = cameraNode.camera { list.append(c) }
        if let c = view?.pointOfView?.camera, c !== cameraNode.camera { list.append(c) }
        return list
    }

    private func applyCamera() {
        for cam in cameras {
            cam.wantsHDR = true
            cam.wantsExposureAdaptation = false
            cam.exposureOffset = CGFloat(exposure)
            cam.bloomIntensity = CGFloat(bloom * 1.6)
            cam.bloomThreshold = 0.9
            cam.bloomBlurRadius = 14
            cam.screenSpaceAmbientOcclusionIntensity = CGFloat(ambientOcclusion * 1.6)
            cam.screenSpaceAmbientOcclusionRadius = 0.12
            cam.screenSpaceAmbientOcclusionBias = 0.03
            cam.screenSpaceAmbientOcclusionDepthThreshold = 0.2
            cam.screenSpaceAmbientOcclusionNormalThreshold = 0.3
            cam.vignettingIntensity = CGFloat(vignette)
            cam.vignettingPower = 0.9
            cam.contrast = CGFloat(contrast)
            cam.saturation = CGFloat(saturation)
            cam.fieldOfView = CGFloat(fieldOfView)
        }
    }

    private func applySceneHelpers() {
        floorNode.isHidden = !showFloor
        gridNode.isHidden = !showGrid
    }

    private func applyTurntable() {
        stageNode.removeAction(forKey: "turntable")
        guard turntable || isDemo else { return }
        let speed = isDemo ? 0.5 : turntableSpeed
        let action = SCNAction.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 18 / max(0.1, speed)))
        stageNode.runAction(action, forKey: "turntable")
    }

    private func applyAnimationPlayback() {
        normalizeNode.isPaused = !animationsPlaying
    }

    private func applyDisplayMode() {
        var options: SCNDebugOptions = []
        if displayMode == .wireframe { options.insert(.renderAsWireframe) }
        if displayMode == .overlay { options.insert(.showWireframe) }
        view?.debugOptions = options
        for entry in originalMaterials {
            switch displayMode {
            case .shaded, .overlay, .wireframe:
                entry.geometry.materials = entry.materials
            case .clay:
                entry.geometry.materials = [clayMaterial]
            case .normals:
                entry.geometry.materials = [normalsMaterial]
            case .uv:
                entry.geometry.materials = [uvMaterial]
            }
        }
    }

    private func applyDoubleSided() {
        for entry in originalMaterials {
            for m in entry.materials {
                m.isDoubleSided = doubleSided || originallyDoubleSided.contains(ObjectIdentifier(m))
            }
        }
    }

    func resetSettings() {
        environment = .studio
        environmentIntensity = 1
        environmentRotation = 0
        backgroundMode = .environment
        keyLightEnabled = true
        keyIntensity = 1
        keyAzimuth = -50
        keyElevation = 40
        keyTemperature = 5600
        fillLightEnabled = true
        shadowsEnabled = true
        shadowSoftness = 0.4
        exposure = 0
        bloom = 0.15
        ambientOcclusion = 0.5
        vignette = 0.25
        contrast = 0
        saturation = 1
        fieldOfView = 35
        showFloor = true
        showGrid = false
        doubleSided = false
        displayMode = .shaded
    }

    // MARK: HDRI

    func presentHDRIPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["hdr", "exr", "png", "jpg", "jpeg", "heic", "tif", "tiff"].compactMap { UTType(filenameExtension: $0) }
        panel.message = "Wähle eine HDRI-Umgebung (equirektangulär, z. B. .hdr oder .exr)"
        panel.prompt = "Laden"
        if panel.runModal() == .OK, let url = panel.url { customHDRI = url }
    }

    // MARK: Snapshot

    func renderImage(size: CGSize) -> NSImage {
        let device = view?.device ?? MTLCreateSystemDefaultDevice()
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = view?.pointOfView ?? cameraNode
        renderer.debugOptions = view?.debugOptions ?? []
        renderer.autoenablesDefaultLighting = false
        return renderer.snapshot(atTime: CACurrentMediaTime(), with: size, antialiasingMode: .multisampling4X)
    }

    func saveSnapshot() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = (fileURL?.deletingPathExtension().lastPathComponent ?? "Lumen") + ".png"
        panel.message = "Schnappschuss in doppelter Auflösung sichern"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scale = view?.window?.backingScaleFactor ?? 2
        let base = view?.bounds.size ?? CGSize(width: 1600, height: 1000)
        let size = CGSize(width: base.width * scale * 1.5, height: base.height * scale * 1.5)
        let image = renderImage(size: size)
        try? Self.pngData(image)?.write(to: url)
    }

    static func pngData(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    // MARK: Text helpers

    var windowTitle: String { fileURL?.lastPathComponent ?? "Lumen" }

    var windowSubtitle: String {
        guard phase == .loaded else { return "3D-Viewer" }
        return "\(formatName) · \(stats.polygons.formatted()) Polygone"
    }

    var dimensionText: String {
        func f(_ v: Float) -> String { Double(v).formatted(.number.precision(.significantDigits(3))) }
        return "\(f(dimensions.x)) × \(f(dimensions.y)) × \(f(dimensions.z))"
    }

    // MARK: Static resources

    private static func checkerImage() -> CGImage? {
        let n = 512, cells = 8
        var bytes = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let cx = x * cells / n, cy = y * cells / n
                let dark = (cx + cy) % 2 == 0
                let u = Float(x) / Float(n), v = Float(y) / Float(n)
                let tint = SIMD3<Float>(0.55 + 0.45 * u, 0.55 + 0.45 * (1 - v), 0.95)
                let c = dark ? tint * 0.35 : tint
                let i = (y * n + x) * 4
                bytes[i] = UInt8(c.x * 255); bytes[i + 1] = UInt8(c.y * 255); bytes[i + 2] = UInt8(c.z * 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func gridGeometry() -> SCNGeometry {
        var minor: [SIMD3<Float>] = []
        var major: [SIMD3<Float>] = []
        let extent: Float = 3, step: Float = 0.25
        var v = -extent
        while v <= extent + 0.001 {
            let isMajor = abs(v.truncatingRemainder(dividingBy: 1)) < 0.001
            let lines: [SIMD3<Float>] = [SIMD3(v, 0, -extent), SIMD3(v, 0, extent), SIMD3(-extent, 0, v), SIMD3(extent, 0, v)]
            if isMajor { major += lines } else { minor += lines }
            v += step
        }
        let all = minor + major
        let src = MeshBuilder.vectorSource(all, semantic: .vertex)
        let minorIdx = (0..<UInt32(minor.count)).map { $0 }
        let majorIdx = (UInt32(minor.count)..<UInt32(all.count)).map { $0 }
        let g = SCNGeometry(sources: [src], elements: [MeshBuilder.element(minorIdx, .line), MeshBuilder.element(majorIdx, .line)])
        func mat(_ a: CGFloat) -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = NSColor(white: 1, alpha: a)
            m.blendMode = .alpha
            m.writesToDepthBuffer = false
            return m
        }
        g.materials = [mat(0.12), mat(0.3)]
        return g
    }
}
