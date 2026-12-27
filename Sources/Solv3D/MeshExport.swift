import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

public struct ExtractedMesh: Sendable {
    public let name: String
    public let materialIndex: Int32
    public var positions: [Vec3]
    public var normals: [Vec3]
    public var indices: [UInt32]
    var offsets: [Vec3] = []
    var flatShaded = false
    var uv: [Vec2] = []
    public var triangleCount: Int { indices.count / 3 }
}

/// GPU-Accelerated Surface Nets Mesh Extractor (produces clean, indexed, watertight manifold meshes)
/// + Zero-dependency Binary glTF 2.0 (.glb), Binary STL (.stl), and Wavefront OBJ (.obj) exporters.
public enum MeshExporter {
    public static func extractMesh(
        part: PartObj,
        metal: MetalEngine?,
        resolution: Int = 72
    ) throws -> ExtractedMesh {
        if let pattern = part.disjointArray {
            let unit = try extractMesh(part: pattern.prototype, metal: metal, resolution: resolution)
            let offsets = try pattern.offsets()
            guard unit.triangleCount * offsets.count <= 5_000_000 else {
                throw DSLError("too many triangles for expanded array, use GLB instances or reduce --res")
            }
            var mesh = ExtractedMesh(name: part.name, materialIndex: part.materialIndex, positions: [], normals: [], indices: [])
            for delta in offsets {
                let base = UInt32(mesh.positions.count)
                mesh.positions.append(contentsOf: unit.positions.map { $0 + delta })
                mesh.normals.append(contentsOf: unit.normals)
                mesh.indices.append(contentsOf: unit.indices.map { $0 + base })
            }
            mesh.flatShaded = unit.flatShaded
            return mesh
        }
        if let mesh = ScrewThread.mesh(part,resolution) { return mesh }
        if let section = Prism.make(part.node, segments: max(24, 4 * ((resolution + 3) / 4))),
           let mesh = section.mesh(part) { return mesh }
        let fieldEvaluator = DistanceField(part.node)
        if let mesh = fieldEvaluator.pipeMesh(part, resolution: resolution) { return mesh }
        let bb = part.aabb
        let pad = max(simd_length(bb.size) * 0.06, 0.002)
        let box = bb.expanded(by: pad)

        // Proportional voxel grid so aspect ratios stay crisp without wasting memory
        let maxExtent = max(box.size.x, max(box.size.y, box.size.z))
        let voxelSize = max(maxExtent / Float(max(resolution, 16)), 1e-4)
        let nx = max(12, min(160, Int(ceil(box.size.x / voxelSize)) + 2))
        let ny = max(12, min(160, Int(ceil(box.size.y / voxelSize)) + 2))
        let nz = max(12, min(160, Int(ceil(box.size.z / voxelSize)) + 2))

        let step = Vec3(
            box.size.x / Float(nx - 1),
            box.size.y / Float(ny - 1),
            box.size.z / Float(nz - 1)
        )

        // Evaluate SDF grid on Metal GPU (typically 1-4ms!) with CPU fallback
        let field: [Vec2]
        if let metal {
            let (gpuField, _) = try metal.evaluateGrid(ops: fieldEvaluator.ops, box: box, nx: nx, ny: ny, nz: nz)
            field = gpuField
        } else {
            field = CPUGrid.evaluate(fieldEvaluator.ops, evaluator: fieldEvaluator, box: box, nx: nx, ny: ny, nz: nz)
        }

        @inline(__always) func val(_ x: Int, _ y: Int, _ z: Int) -> Float {
            field[(z * ny + y) * nx + x].x
        }

        // Step 1: For every cell with sign change, place one vertex at average of zero-crossing edges
        // then project onto exact SDF=0 surface via Newton step.
        let cellCount = (nx - 1) * (ny - 1) * (nz - 1)
        var cellVert = [Int32](repeating: -1, count: cellCount)
        var positions: [Vec3] = []
        positions.reserveCapacity(cellCount / 16)

        let cornerOffsets: [(Int, Int, Int)] = [
            (0,0,0), (1,0,0), (0,1,0), (1,1,0),
            (0,0,1), (1,0,1), (0,1,1), (1,1,1)
        ]
        let edges: [(Int, Int)] = [
            (0,1), (2,3), (4,5), (6,7),
            (0,2), (1,3), (4,6), (5,7),
            (0,4), (1,5), (2,6), (3,7)
        ]

        let cny = ny - 1
        let cnx = nx - 1
        @inline(__always) func cellIdx(_ x: Int, _ y: Int, _ z: Int) -> Int { (z * cny + y) * cnx + x }

        for z in 0..<(nz - 1) {
            for y in 0..<(ny - 1) {
                for x in 0..<(nx - 1) {
                    var vals = SIMD8<Float>.zero
                    var mask = 0
                    for c in 0..<8 {
                        let (dx, dy, dz) = cornerOffsets[c]
                        let v = val(x + dx, y + dy, z + dz)
                        vals[c] = v
                        if v < 0 { mask |= (1 << c) }
                    }
                    if mask == 0 || mask == 255 { continue }

                    var sum = Vec3.zero
                    var count: Float = 0
                    for (a, b) in edges {
                        let va = vals[a], vb = vals[b]
                        if (va < 0) != (vb < 0) {
                            let t = clamp(va / (va - vb), 0.0, 1.0)
                            let ca = cornerOffsets[a], cb = cornerOffsets[b]
                            let pa = Vec3(Float(x + ca.0), Float(y + ca.1), Float(z + ca.2))
                            let pb = Vec3(Float(x + cb.0), Float(y + cb.1), Float(z + cb.2))
                            sum += mix(pa, pb, t)
                            count += 1
                        }
                    }
                    if count > 0 {
                        let avgGrid = sum / count
                        let p = box.min + avgGrid * step
                        let vid = Int32(positions.count)
                        cellVert[cellIdx(x, y, z)] = vid
                        positions.append(p)
                    }
                }
            }
        }

        let seeds = positions
        let eps = max(voxelSize * 0.2, 1e-4)
        let projected = CPUGrid.map(seeds.count) { i in
            var p = seeds[i]
            let d0 = fieldEvaluator.distance(p)
            let n0 = fieldEvaluator.gradient(p, eps: eps)
            p -= n0 * clamp(d0, -voxelSize * 0.6, voxelSize * 0.6)
            return (p, fieldEvaluator.gradient(p, eps: eps))
        }
        positions = projected.map { $0.0 }
        let normals = projected.map { $0.1 }

        // Step 2: Emit quads across every interior grid edge that changes sign
        var indices: [UInt32] = []
        indices.reserveCapacity(positions.count * 6)

        @inline(__always) func emitQuad(_ v0: Int32, _ v1: Int32, _ v2: Int32, _ v3: Int32, flip: Bool) {
            guard v0 >= 0 && v1 >= 0 && v2 >= 0 && v3 >= 0 else { return }
            let a = UInt32(v0), b = UInt32(v1), c = UInt32(v2), d = UInt32(v3)
            if !flip {
                indices.append(contentsOf: [a, b, c, a, c, d])
            } else {
                indices.append(contentsOf: [a, c, b, a, d, c])
            }
        }

        for z in 1..<(nz - 1) {
            for y in 1..<(ny - 1) {
                for x in 1..<(nx - 1) {
                    let v0 = val(x, y, z)
                    // Edge along +X: shared by 4 cells around (x, y, z)-(x+1, y, z)
                    if x + 1 < nx {
                        let vx = val(x + 1, y, z)
                        if (v0 < 0) != (vx < 0) {
                            emitQuad(
                                cellVert[cellIdx(x, y - 1, z - 1)],
                                cellVert[cellIdx(x, y,     z - 1)],
                                cellVert[cellIdx(x, y,     z)],
                                cellVert[cellIdx(x, y - 1, z)],
                                flip: v0 >= 0
                            )
                        }
                    }
                    // Edge along +Y
                    if y + 1 < ny {
                        let vy = val(x, y + 1, z)
                        if (v0 < 0) != (vy < 0) {
                            emitQuad(
                                cellVert[cellIdx(x - 1, y, z - 1)],
                                cellVert[cellIdx(x - 1, y, z)],
                                cellVert[cellIdx(x,     y, z)],
                                cellVert[cellIdx(x,     y, z - 1)],
                                flip: v0 >= 0
                            )
                        }
                    }
                    // Edge along +Z
                    if z + 1 < nz {
                        let vz = val(x, y, z + 1)
                        if (v0 < 0) != (vz < 0) {
                            emitQuad(
                                cellVert[cellIdx(x - 1, y - 1, z)],
                                cellVert[cellIdx(x,     y - 1, z)],
                                cellVert[cellIdx(x,     y,     z)],
                                cellVert[cellIdx(x - 1, y,     z)],
                                flip: v0 >= 0
                            )
                        }
                    }
                }
            }
        }

        // Use the sign change for both triangles. Independent flips break winding.
        let mesh = ExtractedMesh(
            name: part.name,
            materialIndex: part.materialIndex,
            positions: positions,
            normals: normals,
            indices: indices
        )
        if mesh.closedEdges { return mesh }
        var fallback = TetraMesher(field, nx, ny, nz, box.min, step)
        return try fallback.build(part)
    }

    public static func exportScene(
        scene: EvaluatedScene,
        to path: String,
        metal: MetalEngine?,
        resolution: Int = 72, includeStage: Bool = true
    ) throws -> (triangles: Int, vertices: Int, ms: Double) {
        let t0 = monotonicSeconds()
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        var meshes = try scene.visibleParts.map { part in
            if ["glb","gltf"].contains(ext), scene.renderSettings.rig?.parts.contains(part.name) != true, let pattern = part.disjointArray {
                var mesh = try extractMesh(part: pattern.prototype, metal: metal, resolution: resolution)
                mesh.offsets = try pattern.offsets()
                return mesh
            }
            return try extractMesh(part: part, metal: metal, resolution: resolution)
        }
        if ["glb","obj","gltf","fbx"].contains(ext) {
            meshes = try meshes.map { try $0.mapped(scene.materials[Int($0.materialIndex)].surface) }
        }
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        switch ext {
        case "glb", "gltf":
            let data = try encodeGLB(meshes:meshes,materials:scene.materials,jsonOnly:ext == "gltf",stage:includeStage ? scene : nil)
            try data.write(to:url,options:.atomic)
        case "fbx":
            try BinaryFBX.encode(meshes,scene).write(to:url,options:.atomic)
        case "step","stp":
            var step = FacetedSTEP()
            try step.encode(meshes).write(to:url,options:.atomic)
        case "ply","off","3mf","wrl","x3d","amf":
            try PortableMesh.encode(meshes,format:ext).write(to:url,options:.atomic)
        case "stl":
            let data = encodeBinarySTL(meshes: meshes)
            try data.write(to: url)
        case "obj":
            let text = encodeOBJ(meshes: meshes)
            try text.write(to: url, atomically: true, encoding: .utf8)
        default:
            throw DSLError("unsupported export format '.\(ext)' (see solv3d spec for exchange options)")
        }

        let tris = meshes.reduce(0) { $0 + $1.triangleCount }
        let verts = meshes.reduce(0) { $0 + $1.positions.count }
        let ms = (monotonicSeconds() - t0) * 1000.0
        return (tris, verts, ms)
    }

    // MARK: - Binary STL (Z-up, meters -> millimeters optional? keep meters or standard CAD; meters matches Bob)

    static func encodeBinarySTL(meshes: [ExtractedMesh]) -> Data {
        let totalTris = meshes.reduce(0) { $0 + $1.triangleCount }
        var data = Data(capacity: 84 + totalTris * 50)
        var header = [UInt8](repeating: 0, count: 80)
        let title = Array("solv3d watertight SDF mesh".utf8)
        for i in 0..<min(title.count, 80) { header[i] = title[i] }
        data.append(contentsOf: header)
        var triCountLE = UInt32(totalTris).littleEndian
        withUnsafeBytes(of: &triCountLE) { data.append(contentsOf: $0) }

        func appendF32(_ v: Float) {
            var bits = v.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        for mesh in meshes {
            for i in stride(from: 0, to: mesh.indices.count, by: 3) {
                let p0 = mesh.positions[Int(mesh.indices[i])]
                let p1 = mesh.positions[Int(mesh.indices[i + 1])]
                let p2 = mesh.positions[Int(mesh.indices[i + 2])]
                let n = simd_normalize(simd_cross(p1 - p0, p2 - p0))
                let safeN = n.x.isFinite ? n : Vec3(0, 0, 1)
                appendF32(safeN.x); appendF32(safeN.y); appendF32(safeN.z)
                appendF32(p0.x); appendF32(p0.y); appendF32(p0.z)
                appendF32(p1.x); appendF32(p1.y); appendF32(p1.z)
                appendF32(p2.x); appendF32(p2.y); appendF32(p2.z)
                data.append(contentsOf: [0, 0])
            }
        }
        return data
    }

    // MARK: - Wavefront OBJ

    private static func encodeOBJ(meshes: [ExtractedMesh]) -> String {
        var lines = ["# Exported by solv3d (watertight SDF mesh)"]
        var vOffset = 1, uvOffset = 1
        for m in meshes {
            lines.append("o \(m.name)")
            for p in m.positions {
                lines.append(String(format: "v %.6f %.6f %.6f", p.x, p.y, p.z))
            }
            for uv in m.uv { lines.append("vt \(uv.x) \(1-uv.y)") }
            for n in m.normals {
                lines.append(String(format: "vn %.5f %.5f %.5f", n.x, n.y, n.z))
            }
            for i in stride(from: 0, to: m.indices.count, by: 3) {
                let a = Int(m.indices[i]) + vOffset
                let b = Int(m.indices[i + 1]) + vOffset
                let c = Int(m.indices[i + 2]) + vOffset
                if !m.uv.isEmpty {
                    let face = [a,b,c].map { v in
                        "\(v)/\(v-vOffset+uvOffset)" + (m.flatShaded ? "" : "/\(v)")
                    }
                    lines.append("f " + face.joined(separator: " "))
                    continue
                }
                if m.flatShaded { lines.append("f \(a) \(b) \(c)"); continue }
                lines.append("f \(a)//\(a) \(b)//\(b) \(c)//\(c)")
            }
            vOffset += m.positions.count
            uvOffset += m.uv.count
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Binary glTF 2.0 (.glb) with Y-up conversion & PBR Materials (Three.js / Blender ready!)

    static func encodeGLB(meshes: [ExtractedMesh], materials: [MaterialDef], jsonOnly:Bool,
                          stage:EvaluatedScene?, motion:MotionClip? = nil) throws -> Data {
        var bin = Data()
        var bufferViews: [[String: Any]] = []
        var accessors: [[String: Any]] = []
        var gltfMeshes: [[String: Any]] = []
        var nodes: [[String: Any]] = []

        func pad4(_ d: inout Data) {
            while d.count % 4 != 0 { d.append(0) }
        }
        func toYUp(_ v: Vec3) -> Vec3 { Vec3(v.x, v.z, -v.y) }

        for m in meshes where !m.indices.isEmpty {
            let meshIdx = gltfMeshes.count
            // Positions (Y-up)
            pad4(&bin)
            let posOffset = bin.count
            var minP = Vec3(repeating: Float.infinity)
            var maxP = Vec3(repeating: -Float.infinity)
            var packed = [Float]()
            packed.reserveCapacity(m.positions.count * 3)
            for p in m.positions {
                let q = toYUp(p)
                minP = simd_min(minP, q)
                maxP = simd_max(maxP, q)
                packed.append(q.x)
                packed.append(q.y)
                packed.append(q.z)
            }
            packed.withUnsafeBytes { bin.append(contentsOf: $0) }
            let posLen = bin.count - posOffset
            let posBV = bufferViews.count
            bufferViews.append(["buffer": 0, "byteOffset": posOffset, "byteLength": posLen, "target": 34962])
            let posAcc = accessors.count
            accessors.append([
                "bufferView": posBV,
                "componentType": 5126,
                "count": m.positions.count,
                "type": "VEC3",
                "min": [Double(minP.x), Double(minP.y), Double(minP.z)],
                "max": [Double(maxP.x), Double(maxP.y), Double(maxP.z)]
            ])

            var attributes = ["POSITION":posAcc]
            // Without NORMAL glTF readers compute flat face normals.
            if !m.flatShaded {
                // Normals (Y-up)
                pad4(&bin)
                let nrmOffset = bin.count
                packed.removeAll(keepingCapacity: true)
                for n in m.normals {
                    let q = simd_normalize(toYUp(n))
                    packed.append(q.x)
                    packed.append(q.y)
                    packed.append(q.z)
                }
                packed.withUnsafeBytes { bin.append(contentsOf: $0) }
                let nrmLen = bin.count - nrmOffset
                let nrmBV = bufferViews.count
                bufferViews.append(["buffer": 0, "byteOffset": nrmOffset, "byteLength": nrmLen, "target": 34962])
                let nrmAcc = accessors.count
                accessors.append([
                    "bufferView": nrmBV,
                    "componentType": 5126,
                    "count": m.normals.count,
                    "type": "VEC3"
                ])

                attributes["NORMAL"] = nrmAcc
            }
            if !m.uv.isEmpty {
                pad4(&bin)
                let start = bin.count
                m.uv.withUnsafeBytes { bin.append(contentsOf:$0) }
                attributes["TEXCOORD_0"] = accessors.count
                accessors.append(["bufferView":bufferViews.count, "componentType":5126,"count":m.uv.count,"type":"VEC2"])
                bufferViews.append(["buffer":0,"byteOffset":start,"byteLength":bin.count-start,"target":34962])
            }
            if let rig=stage?.renderSettings.rig,rig.parts.contains(m.name) {
                let weights=m.positions.map { rig.bind($0) }
                func attribute<T>(_ name:String,_ array:[T],_ kind:Int) {
                    let start=bin.count
                    array.withUnsafeBytes { bin.append(contentsOf:$0) }
                    attributes[name]=accessors.count
                    accessors.append(["bufferView":bufferViews.count,"componentType":kind,"count":array.count,"type":"VEC4"])
                    bufferViews.append(["buffer":0,"byteOffset":start,"byteLength":bin.count-start,"target":34962])
                }
                attribute("JOINTS_0",weights.map(\.joints),5123)
                attribute("WEIGHTS_0",weights.map(\.weights),5126)
            }
            // Indices
            pad4(&bin)
            let idxOffset = bin.count
            let shortIndices = m.positions.count <= 65535
            if shortIndices {
                m.indices.map { UInt16($0) }.withUnsafeBytes { bin.append(contentsOf: $0) }
            } else {
                m.indices.withUnsafeBytes { bin.append(contentsOf: $0) }
            }
            let idxLen = bin.count - idxOffset
            let idxBV = bufferViews.count
            bufferViews.append(["buffer": 0, "byteOffset": idxOffset, "byteLength": idxLen, "target": 34963])
            let idxAcc = accessors.count
            accessors.append([
                "bufferView": idxBV,
                "componentType": shortIndices ? 5123 : 5125,
                "count": m.indices.count,
                "type": "SCALAR"
            ])

            let matId = max(0, min(Int(m.materialIndex), max(materials.count - 1, 0)))
            gltfMeshes.append([
                "name": m.name,
                "primitives": [[
                    "attributes": attributes,
                    "indices": idxAcc,
                    "material": matId
                ]]
            ])
            if m.offsets.isEmpty {
                var node: [String:Any] = ["name": m.name, "mesh": meshIdx]
                if attributes["JOINTS_0"] != nil { node["skin"]=0 }
                nodes.append(node)
            } else {
                for (index, offset) in m.offsets.enumerated() {
                    let t = toYUp(offset)
                    nodes.append(["name": "\(m.name)_\(index)", "mesh": meshIdx,
                                  "translation": [t.x, t.y, t.z]])
                }
            }
        }
        pad4(&bin)

        var images: [[String: Any]] = []
        var textures: [[String: Int]] = []
        var imageIDs: [URL:Int] = [:]
        var extensions: Set<String> = []
        let active = Set(meshes.map { Int($0.materialIndex) })
        let gltfMaterials: [[String: Any]] = try (materials.isEmpty ? [MaterialDef()] : materials).enumerated().map { id,m in
            var dict: [String: Any] = [
                "name": m.name,
                "pbrMetallicRoughness": [
                    "baseColorFactor": [Double(m.color.x), Double(m.color.y), Double(m.color.z), 1.0],
                    "metallicFactor": Double(m.metallic),
                    "roughnessFactor": Double(m.roughness)
                ]
            ]
            guard active.contains(id) else { return dict }
            let features = m.surface.extensions([Double(m.color.x),Double(m.color.y),Double(m.color.z)])
            if !features.isEmpty {
                extensions.formUnion(features.keys)
                dict["extensions"] = features
            }
            if var pbr = dict["pbrMetallicRoughness"] as? [String:Any] {
                for (key,url) in m.surface.images.sorted(by: { $0.key < $1.key }) {
                    if imageIDs[url] == nil {
                        let image = try Picture(url)
                        pad4(&bin)
                        images.append(["bufferView":bufferViews.count,"mimeType":image.mime])
                        imageIDs[url] = textures.count
                        textures.append(["source":images.count-1])
                        bufferViews.append(["buffer":0,"byteOffset":bin.count,"byteLength":image.bytes.count])
                        bin.append(image.bytes)
                    }
                    let ref = ["index":imageIDs[url]!]
                    if key == "normal_map" { dict["normalTexture"] = ref }
                    if key == "texture" { pbr["baseColorTexture"] = ref }
                    if key == "orm" { dict["occlusionTexture"] = ref; pbr["metallicRoughnessTexture"] = ref }
                }
                dict["pbrMetallicRoughness"] = pbr
            }
            if m.emission > 0 {
                dict["emissiveFactor"] = [
                    min(1.0, Double(m.color.x * m.emission)),
                    min(1.0, Double(m.color.y * m.emission)),
                    min(1.0, Double(m.color.z * m.emission))
                ]
            }
            return dict
        }

        pad4(&bin)
        var stageInfo: [String:Any] = [:]
        if let stage {
            stageInfo = try MotionClip.appendStage(stage, clip:motion, nodes:&nodes, data:&bin,
                views:&bufferViews, accessors:&accessors, extensions:&extensions)
        }
        let base=meshes.reduce(0) { $0 + ($1.indices.isEmpty ? 0 : max(1,$1.offsets.count)) }
        let roots=nodes.indices.filter { index in
            guard let rig=stage?.renderSettings.rig else { return true }
            return index<=base || index>=base+rig.bones.count
        }
        var gltf: [String: Any] = [
            "asset": ["version": "2.0", "generator": "solv3d"],
            "scene": 0,
            "scenes": [["nodes": roots]],
            "nodes": nodes,
            "meshes": gltfMeshes,
            "materials": gltfMaterials,
            "accessors": accessors,
            "bufferViews": bufferViews,
            "buffers": [["byteLength": bin.count]]
        ]

        for (key, value) in stageInfo { gltf[key] = value }
        if !images.isEmpty { gltf["images"] = images; gltf["textures"] = textures }
        if !extensions.isEmpty { gltf["extensionsUsed"] = extensions.sorted() }
        if jsonOnly {
            gltf["buffers"] = [["byteLength":bin.count, "uri":"data:application/octet-stream;base64," + bin.base64EncodedString()]]
            return try JSONSerialization.data(withJSONObject:gltf)
        }
        var jsonData = try JSONSerialization.data(withJSONObject:gltf)
        while jsonData.count % 4 != 0 { jsonData.append(0x20) } // space padding for JSON chunk

        let totalLength = 12 + 8 + jsonData.count + 8 + bin.count
        var glb = Data(capacity: totalLength)
        func appendLE32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { glb.append(contentsOf: $0) }
        }
        appendLE32(0x46546C67) // "glTF"
        appendLE32(2)
        appendLE32(UInt32(totalLength))
        // JSON chunk
        appendLE32(UInt32(jsonData.count))
        appendLE32(0x4E4F534A) // "JSON"
        glb.append(jsonData)
        // BIN chunk
        appendLE32(UInt32(bin.count))
        appendLE32(0x004E4942) // "BIN\0"
        glb.append(bin)
        return glb
    }
}
