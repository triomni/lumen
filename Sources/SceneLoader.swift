import Foundation
import SceneKit
import SceneKit.ModelIO
import ModelIO
import AppKit

struct LoadedModel: @unchecked Sendable {
    let node: SCNNode
    let format: String
    let prefersZUp: Bool
    let stats: ModelStats
}

enum SceneLoader {
    static func load(url: URL) throws -> LoadedModel {
        let ext = url.pathExtension.lowercased()
        var zUp = false
        var keepMaterials = false
        let root: SCNNode
        switch ext {
        case "gltf", "glb":
            root = try GLTFLoader.load(url: url)
            keepMaterials = true
        case "fbx":
            let r = try FBXLoader.load(url: url)
            root = r.node
            zUp = r.zUp
        case "3mf":
            root = try ThreeMFLoader.load(url: url)
            zUp = true
        case "3ds":
            root = try ThreeDSLoader.load(url: url)
            zUp = true
        case "off":
            root = try OFFLoader.load(url: url)
        case "scn", "scnz":
            root = try loadSceneKit(url)
            keepMaterials = true
        case "dae":
            root = try loadSceneKit(url)
        case "stl":
            root = try loadModelIO(url)
            zUp = true
        case "usdz", "usd", "usda", "usdc":
            root = try loadSceneKitThenModelIO(url)
            keepMaterials = true
        case "obj", "ply", "abc":
            root = try loadSceneKitThenModelIO(url)
        default:
            throw LoadError.unsupportedFormat(ext)
        }
        postProcess(root, convertLegacyMaterials: !keepMaterials)
        let stats = computeStats(root)
        guard stats.vertices > 0 else { throw LoadError.empty }
        return LoadedModel(node: root, format: ModelFormat.displayName(for: ext), prefersZUp: zUp, stats: stats)
    }

    // MARK: Native loaders

    private static func container(from scene: SCNScene) -> SCNNode {
        let node = SCNNode()
        node.name = "Model"
        for child in scene.rootNode.childNodes {
            child.removeFromParentNode()
            node.addChildNode(child)
        }
        return node
    }

    private static func loadSceneKit(_ url: URL) throws -> SCNNode {
        let options: [SCNSceneSource.LoadingOption: Any] = [
            .checkConsistency: false,
            .createNormalsIfAbsent: true,
            .convertToYUp: true,
            .animationImportPolicy: SCNSceneSource.AnimationImportPolicy.playRepeatedly
        ]
        let scene: SCNScene
        do {
            scene = try SCNScene(url: url, options: options)
        } catch {
            throw LoadError.invalidFile(error.localizedDescription)
        }
        return container(from: scene)
    }

    private static func loadModelIO(_ url: URL) throws -> SCNNode {
        guard MDLAsset.canImportFileExtension(url.pathExtension.lowercased()) else {
            throw LoadError.unsupportedFormat(url.pathExtension)
        }
        let asset = MDLAsset(url: url)
        asset.loadTextures()
        for case let mesh as MDLMesh in asset.childObjects(of: MDLMesh.self) {
            if mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeNormal) == nil {
                mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.5)
            }
        }
        return container(from: SCNScene(mdlAsset: asset))
    }

    private static func loadSceneKitThenModelIO(_ url: URL) throws -> SCNNode {
        if let node = try? loadSceneKit(url), computeStats(node).vertices > 0 {
            return node
        }
        return try loadModelIO(url)
    }

    // MARK: Post-processing

    private static func postProcess(_ root: SCNNode, convertLegacyMaterials: Bool) {
        var seen = Set<ObjectIdentifier>()
        root.enumerateHierarchy { node, _ in
            node.light = nil  // the viewer controls lighting
            guard let g = node.geometry else { return }
            for e in g.elements where e.primitiveType == .point {
                e.pointSize = 3
                e.minimumPointScreenSpaceRadius = 1
                e.maximumPointScreenSpaceRadius = 5
            }
            if g.materials.isEmpty { g.materials = [MeshBuilder.material()] }
            for m in g.materials where seen.insert(ObjectIdentifier(m)).inserted {
                guard convertLegacyMaterials else { continue }
                switch m.lightingModel {
                case .blinn, .phong, .lambert:
                    let shininess = m.shininess
                    m.lightingModel = .physicallyBased
                    if !isImageContents(m.roughness.contents) {
                        let r = shininess > 1 ? max(0.2, 0.85 - log10(Double(shininess)) * 0.3) : 0.6
                        m.roughness.contents = NSNumber(value: r)
                    }
                    if !isImageContents(m.metalness.contents) {
                        m.metalness.contents = NSNumber(value: 0)
                    }
                default:
                    break
                }
            }
        }
    }

    static func computeStats(_ root: SCNNode) -> ModelStats {
        var s = ModelStats()
        var materials = Set<ObjectIdentifier>()
        var textures = Set<ObjectIdentifier>()
        root.enumerateHierarchy { node, _ in
            if !node.animationKeys.isEmpty { s.animated = true }
            guard let g = node.geometry else { return }
            s.meshes += 1
            s.vertices += g.sources(for: .vertex).first?.vectorCount ?? 0
            for e in g.elements {
                switch e.primitiveType {
                case .triangles, .triangleStrip, .polygon: s.polygons += e.primitiveCount
                default: break
                }
            }
            for m in g.materials where materials.insert(ObjectIdentifier(m)).inserted {
                for p in [m.diffuse, m.normal, m.roughness, m.metalness, m.emission, m.ambientOcclusion] {
                    if let c = p.contents, !(c is NSColor), !(c is NSNumber) {
                        textures.insert(ObjectIdentifier(c as AnyObject))
                    }
                }
            }
        }
        s.materials = materials.count
        s.textures = textures.count
        return s
    }
}
