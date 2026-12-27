import Foundation
import Surface
#if canImport(simd) && !PORTABLE
import simd
#endif

struct SurfaceStyle: Equatable, Codable, Sendable {
    var fur: Strands?
    var transmission: Float = 0
    var ior: Float = 1.5
    var coat: Float = 0
    var coatRoughness: Float = 0.12
    var sheen: Float = 0
    var anisotropy: Float = 0
    var mapping: String?
    var padding: UInt32 = 3
    var repeatUV: Float = 1
    var images: [String: URL] = [:]

    var advanced: Bool {
        fur != nil || transmission > 0 || coat > 0 || sheen > 0 || anisotropy > 0 || !images.isEmpty
    }

    mutating func image(_ filename: String, slot: String, relativeTo root: URL) throws {
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let url = base.appendingPathComponent(filename).standardizedFileURL.resolvingSymlinksInPath()
        guard !filename.isEmpty, !filename.hasPrefix("/"), !filename.contains("\\"),
              !filename.split(separator: "/").contains(".."),
              url.pathComponents.starts(with:base.pathComponents),
              ["jpg","jpeg","png"].contains(url.pathExtension.lowercased()),
              FileManager.default.isReadableFile(atPath:url.path) else {
            throw DSLError("expected a local PNG or JPEG under the model directory: \(filename)")
        }
        images[slot] = url
    }

    func extensions(_ color: [Double]) -> [String:Any] {
        var result: [String:Any] = [:]
        if transmission > 0 || ior != 1.5 { result["KHR_materials_ior"] = ["ior":ior] }
        if transmission > 0 { result["KHR_materials_transmission"] = ["transmissionFactor":transmission] }
        if coat > 0 { result["KHR_materials_clearcoat"] = ["clearcoatFactor":coat,"clearcoatRoughnessFactor":coatRoughness] }
        if sheen > 0 {
            result["KHR_materials_sheen"] = ["sheenColorFactor":color.map { $0*Double(sheen) },"sheenRoughnessFactor":0.5] as [String:Any]
        }
        if anisotropy > 0 { result["KHR_materials_anisotropy"] = ["anisotropyStrength":anisotropy] }
        return result
    }
}

struct Picture: Sendable {
    let bytes: Data
    let mime: String
    let pixels: [UInt8]
    let width, height: Int

    init(_ url: URL) throws {
        let info = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard info.isRegularFile == true, let n = info.fileSize, (1...33_554_432).contains(n) else {
            throw DSLError("textures must be regular files up to 32 MiB")
        }
        let data = try Data(contentsOf:url)
        var w:Int32=0, h:Int32=0
        guard data.count <= 33_554_432,
              let image = data.withUnsafeBytes({ raw in
                  surface_decode(raw.bindMemory(to:UInt8.self).baseAddress, Int32(raw.count), &w, &h)
              }) else { throw DSLError("invalid or oversized texture: \(url.lastPathComponent)") }
        defer { surface_free(image) }
        width = Int(w)
        height = Int(h)
        pixels = Array(UnsafeBufferPointer(start:image,count:width*height*4))
        bytes = data
        mime = data.first == 0x89 ? "image/png" : "image/jpeg"
    }
}

extension ExtractedMesh {
    // Split vertices only where charts require different coordinates.
    // Positions remain identical, so positional topology is unchanged.
    func mapped(_ style: SurfaceStyle) throws -> ExtractedMesh {
        guard let mode = style.mapping ?? (style.images.isEmpty ? nil : "box") else { return self }
        guard !indices.isEmpty, indices.count <= 3_000_000 else {
            throw DSLError("UV generation requires 1..1000000 triangles per mesh")
        }
        var output = self
        var lo = positions[0], hi = lo
        for v in positions { lo = simd_min(lo,v); hi = simd_max(hi,v) }
        let span = hi-lo
        if mode == "atlas" {
            // xatlas uses absolute geometric tolerances. Normalize first.
            let points = positions.map { ($0-lo) / max(span.max(),1e-12) }
            var source = [UInt32](repeating:0,count:indices.count)
            var ids = [UInt32](repeating:0,count:indices.count)
            var uv = [Float](repeating:0,count:indices.count*2)
            let count = points.withUnsafeBytes { raw in
                surface_atlas(raw.baseAddress, UInt32(MemoryLayout<Vec3>.stride), UInt32(points.count),
                              indices, UInt32(indices.count), style.padding, &source, &uv, &ids)
            }
            guard count > 0 else { throw DSLError("UV unwrap failed for \(name), check for degenerate faces") }
            let sources = source.prefix(Int(count))
            output.indices = ids
            output.positions = sources.map { positions[Int($0)] }
            output.normals = sources.map { normals[Int($0)] }
            output.uv = (0..<Int(count)).map { Vec2(uv[2*$0],uv[2*$0+1]) }
        } else {
            output.positions = []
            output.normals = []
            output.indices = []
            var remap: [UInt64:UInt32] = [:]
            for i in stride(from:0,to:indices.count,by:3) {
                let a = positions[Int(indices[i])]
                let normal = simd_cross(positions[Int(indices[i+1])]-a,positions[Int(indices[i+2])]-a)
                let absN = simd_abs(normal)
                let axis = absN.z == absN.max() ? 2 : (absN.y > absN.x ? 1 : 0)
                let side = normal[axis] < 0
                let u = axis == 0 ? 1 : 0, v = axis == 2 ? 1 : 2
                for id in indices[i..<(i+3)] {
                    let key = UInt64(id)*6+UInt64(axis*2+(side ? 1 : 0))
                    if let j = remap[key] { output.indices.append(j); continue }
                    let j = UInt32(output.positions.count)
                    remap[key] = j
                    let p = positions[Int(id)]
                    output.positions.append(p)
                    output.normals.append(normals[Int(id)])
                    output.indices.append(j)
                    let q = (p-lo)/simd_max(span,Vec3(repeating:1e-12))
                    let s = side != (axis == 1) ? 1-q[u] : q[u]
                    output.uv.append(Vec2(s,1-q[v]))
                }
            }
        }
        if style.repeatUV != 1 { output.uv = output.uv.map { $0 * style.repeatUV } }
        return output
    }
}
