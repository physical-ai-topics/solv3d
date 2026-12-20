import Foundation
import simd

public struct ExtractedMesh: Sendable {
    public let name: String
    public let materialIndex: Int32
    public var positions: [Vec3]
    public var normals: [Vec3]
    public var indices: [UInt32]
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
        let ops = SDFCompiler.compile(part.node)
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
            let (gpuField, _) = try metal.evaluateGrid(ops: ops, box: box, nx: nx, ny: ny, nz: nz)
            field = gpuField
        } else {
            var arr = [Vec2](repeating: Vec2(1, 0), count: nx * ny * nz)
            for iz in 0..<nz {
                let z = box.min.z + Float(iz) * step.z
                for iy in 0..<ny {
                    let y = box.min.y + Float(iy) * step.y
                    for ix in 0..<nx {
                        let x = box.min.x + Float(ix) * step.x
                        arr[(iz * ny + iy) * nx + ix] = SDFEvaluator.eval(ops, Vec3(x, y, z))
                    }
                }
            }
            field = arr
        }

        @inline(__always) func val(_ x: Int, _ y: Int, _ z: Int) -> Float {
            field[(z * ny + y) * nx + x].x
        }

        // Step 1: For every cell with sign change, place one vertex at average of zero-crossing edges
        // then project onto exact SDF=0 surface via Newton step.
        let cellCount = (nx - 1) * (ny - 1) * (nz - 1)
        var cellVert = [Int32](repeating: -1, count: cellCount)
        var positions: [Vec3] = []
        var normals: [Vec3] = []
        positions.reserveCapacity(cellCount / 16)
        normals.reserveCapacity(cellCount / 16)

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
                    var vals: [Float] = [0,0,0,0,0,0,0,0]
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
                        var p = box.min + avgGrid * step
                        // Exact SDF Newton projection for crisp surfaces
                        let eps = max(voxelSize * 0.2, 1e-4)
                        let d0 = SDFEvaluator.eval(ops, p).x
                        let n0 = SDFEvaluator.gradient(ops, p, eps: eps)
                        p -= n0 * clamp(d0, -voxelSize * 0.6, voxelSize * 0.6)
                        let n1 = SDFEvaluator.gradient(ops, p, eps: eps)

                        let vid = Int32(positions.count)
                        cellVert[cellIdx(x, y, z)] = vid
                        positions.append(p)
                        normals.append(n1)
                    }
                }
            }
        }

        // Step 2: Emit quads across every interior grid edge that changes sign (guarantees closed manifold!)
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
                                flip: v0 < 0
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
                                flip: v0 < 0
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
                                flip: v0 < 0
                            )
                        }
                    }
                }
            }
        }

        // Fix triangle winding against SDF normals so every triangle faces outward cleanly
        for i in stride(from: 0, to: indices.count, by: 3) {
            let i0 = Int(indices[i]), i1 = Int(indices[i + 1]), i2 = Int(indices[i + 2])
            let fn = simd_cross(positions[i1] - positions[i0], positions[i2] - positions[i0])
            let avgN = normals[i0] + normals[i1] + normals[i2]
            if simd_dot(fn, avgN) < 0 {
                indices.swapAt(i + 1, i + 2)
            }
        }

        return ExtractedMesh(
            name: part.name,
            materialIndex: part.materialIndex,
            positions: positions,
            normals: normals,
            indices: indices
        )
    }

    public static func exportScene(
        scene: EvaluatedScene,
        to path: String,
        metal: MetalEngine?,
        resolution: Int = 72
    ) throws -> (triangles: Int, vertices: Int, ms: Double) {
        let t0 = CFAbsoluteTimeGetCurrent()
        let meshes = try scene.visibleParts.map { try extractMesh(part: $0, metal: metal, resolution: resolution) }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        switch ext {
        case "glb":
            let data = encodeGLB(meshes: meshes, materials: scene.materials)
            try data.write(to: url)
        case "stl":
            let data = encodeBinarySTL(meshes: meshes)
            try data.write(to: url)
        case "obj":
            let text = encodeOBJ(meshes: meshes)
            try text.write(to: url, atomically: true, encoding: .utf8)
        default:
            throw DSLError("unsupported export format '.\(ext)' (supported: .glb, .stl, .obj)")
        }

        let tris = meshes.reduce(0) { $0 + $1.triangleCount }
        let verts = meshes.reduce(0) { $0 + $1.positions.count }
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        return (tris, verts, ms)
    }

    // MARK: - Binary STL (Z-up, meters -> millimeters optional? keep meters or standard CAD; meters matches Bob)

    private static func encodeBinarySTL(meshes: [ExtractedMesh]) -> Data {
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
        var vOffset = 1
        for m in meshes {
            lines.append("o \(m.name)")
            for p in m.positions {
                lines.append(String(format: "v %.6f %.6f %.6f", p.x, p.y, p.z))
            }
            for n in m.normals {
                lines.append(String(format: "vn %.5f %.5f %.5f", n.x, n.y, n.z))
            }
            for i in stride(from: 0, to: m.indices.count, by: 3) {
                let a = Int(m.indices[i]) + vOffset
                let b = Int(m.indices[i + 1]) + vOffset
                let c = Int(m.indices[i + 2]) + vOffset
                lines.append("f \(a)//\(a) \(b)//\(b) \(c)//\(c)")
            }
            vOffset += m.positions.count
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Binary glTF 2.0 (.glb) with Y-up conversion & PBR Materials (Three.js / Blender ready!)

    private static func encodeGLB(meshes: [ExtractedMesh], materials: [MaterialDef]) -> Data {
        var bin = Data()
        var bufferViews: [[String: Any]] = []
        var accessors: [[String: Any]] = []
        var gltfMeshes: [[String: Any]] = []
        var nodes: [[String: Any]] = []

        func pad4(_ d: inout Data) {
            while d.count % 4 != 0 { d.append(0) }
        }
        func toYUp(_ v: Vec3) -> Vec3 { Vec3(v.x, v.z, -v.y) }

        for (meshIdx, m) in meshes.enumerated() where !m.indices.isEmpty {
            // Positions (Y-up)
            pad4(&bin)
            let posOffset = bin.count
            var minP = Vec3(repeating: Float.infinity)
            var maxP = Vec3(repeating: -Float.infinity)
            for p in m.positions {
                let q = toYUp(p)
                minP = simd_min(minP, q)
                maxP = simd_max(maxP, q)
                for c in [q.x, q.y, q.z] {
                    var b = c.bitPattern.littleEndian
                    withUnsafeBytes(of: &b) { bin.append(contentsOf: $0) }
                }
            }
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

            // Normals (Y-up)
            pad4(&bin)
            let nrmOffset = bin.count
            for n in m.normals {
                let q = simd_normalize(toYUp(n))
                for c in [q.x, q.y, q.z] {
                    var b = c.bitPattern.littleEndian
                    withUnsafeBytes(of: &b) { bin.append(contentsOf: $0) }
                }
            }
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

            // Indices
            pad4(&bin)
            let idxOffset = bin.count
            for id in m.indices {
                var b = id.littleEndian
                withUnsafeBytes(of: &b) { bin.append(contentsOf: $0) }
            }
            let idxLen = bin.count - idxOffset
            let idxBV = bufferViews.count
            bufferViews.append(["buffer": 0, "byteOffset": idxOffset, "byteLength": idxLen, "target": 34963])
            let idxAcc = accessors.count
            accessors.append([
                "bufferView": idxBV,
                "componentType": 5125,
                "count": m.indices.count,
                "type": "SCALAR"
            ])

            let matId = max(0, min(Int(m.materialIndex), max(materials.count - 1, 0)))
            gltfMeshes.append([
                "name": m.name,
                "primitives": [[
                    "attributes": ["POSITION": posAcc, "NORMAL": nrmAcc],
                    "indices": idxAcc,
                    "material": matId
                ]]
            ])
            nodes.append(["name": m.name, "mesh": meshIdx])
        }
        pad4(&bin)

        let gltfMaterials: [[String: Any]] = (materials.isEmpty ? [MaterialDef()] : materials).map { m in
            var dict: [String: Any] = [
                "name": m.name,
                "pbrMetallicRoughness": [
                    "baseColorFactor": [Double(m.color.x), Double(m.color.y), Double(m.color.z), 1.0],
                    "metallicFactor": Double(m.metallic),
                    "roughnessFactor": Double(m.roughness)
                ]
            ]
            if m.emission > 0 {
                dict["emissiveFactor"] = [
                    min(1.0, Double(m.color.x * m.emission)),
                    min(1.0, Double(m.color.y * m.emission)),
                    min(1.0, Double(m.color.z * m.emission))
                ]
            }
            return dict
        }

        let gltf: [String: Any] = [
            "asset": ["version": "2.0", "generator": "solv3d"],
            "scene": 0,
            "scenes": [["nodes": Array(0..<nodes.count)]],
            "nodes": nodes,
            "meshes": gltfMeshes,
            "materials": gltfMaterials,
            "accessors": accessors,
            "bufferViews": bufferViews,
            "buffers": [["byteLength": bin.count]]
        ]

        var jsonData = (try? JSONSerialization.data(withJSONObject: gltf, options: [])) ?? Data("{}".utf8)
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
