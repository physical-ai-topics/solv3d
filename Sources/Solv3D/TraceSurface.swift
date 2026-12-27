import Foundation

#if canImport(simd) && !PORTABLE
    import simd
#endif

extension Picture {
    // glTF images use a top-left origin. Repeat across the UV seam.
    func sample(_ uv: Vec2) -> Vec3 {
        let t = (uv - uv.rounded(.down)) * Vec2(Float(width), Float(height)) - Vec2(repeating: 0.5)
        let i = t.rounded(.down)
        let f = t - i
        func texel(_ a: Int, _ b: Int) -> Vec3 {
            let x = (Int(i.x) + a + width) % width
            let y = (Int(i.y) + b + height) % height
            let j = 4 * (y * width + x)
            return Vec3(Float(pixels[j]), Float(pixels[j + 1]), Float(pixels[j + 2])) / 255
        }
        let top = texel(0, 0) * (1 - f.x) + texel(1, 0) * f.x
        let bottom = texel(0, 1) * (1 - f.x) + texel(1, 1) * f.x
        return top * (1 - f.y) + bottom * f.y
    }
}

func unit(_ v: Vec3, fallback: Vec3 = Vec3(0, 0, 1)) -> Vec3 {
    let len = simd_length(v)
    return len > 1e-15 ? v / len : fallback
}

func perpendicular(_ normal: Vec3) -> Vec3 {
    unit(simd_cross(abs(normal.z) > 0.9 ? Vec3(0, 1, 0) : Vec3(0, 0, 1), normal))
}

struct TraceSurface {
    let color, normal, geometric, tangent: Vec3
    let rough, metal, occlusion: Float
    let outside: Bool

    init(
        hit: TriangleTree.Hit, face: TriangleTree.Triangle, mesh: ExtractedMesh, material: MaterialDef,
        maps: [String: Picture], direction: Vec3, point: Vec3, wet: Float = 0
    ) {
        let i = Int(mesh.indices[face.first])
        let j = Int(mesh.indices[face.first + 1])
        let k = Int(mesh.indices[face.first + 2])
        let w = 1 - hit.u - hit.v
        let facet = unit(simd_cross(face.ab, face.ac))
        outside = simd_dot(facet, direction) < 0
        geometric = outside ? facet : -facet
        var n = facet
        if !mesh.flatShaded {
            let avg = mesh.normals[i] * w + mesh.normals[j] * hit.u + mesh.normals[k] * hit.v
            n = unit(avg, fallback: facet)
            if simd_dot(n, facet) < 0 { n = -n }
        }
        var base = material.color
        var r = material.roughness
        var m = material.metallic
        var ao: Float = 1
        var t = perpendicular(n)
        if !mesh.uv.isEmpty {
            let uv = mesh.uv[i] * w + mesh.uv[j] * hit.u + mesh.uv[k] * hit.v
            let a = mesh.uv[j] - mesh.uv[i]
            let b = mesh.uv[k] - mesh.uv[i]
            let det = a.x * b.y - b.x * a.y
            if abs(det) > 1e-12 {
                let axis = (face.ab * b.y - face.ac * a.y) / det
                t = unit(axis - n * simd_dot(axis, n), fallback: t)
            }
            if let value = maps["texture"]?.sample(uv) { base *= MaterialDef.srgbToLinear(value) }
            if let packed = maps["orm"]?.sample(uv) {
                ao = packed.x
                r *= packed.y
                m *= packed.z
            }
            if let packed = maps["normal_map"]?.sample(uv) {
                let xyz = packed * 2 - Vec3(repeating: 1)
                // The map's green channel points up while image V grows down.
                let bitangent = simd_cross(n, t) * (det < 0 ? 1 : -1 as Float)
                n = unit(t * xyz.x + bitangent * xyz.y + n * xyz.z, fallback: n)
            }
        }
        let q = point * material.patternScale
        switch material.pattern {
        case 1:
            let grain = sin(45 * q.x + 3 * sin(4 * q.y) + sin(q.z * 13))
            base *= 0.88 + 0.18 * grain
        case 2:
            base *= sin(q.x * Float.pi) * sin((q.y + q.z) * Float.pi) > 0 ? 1.15 : 0.72
        case 3:
            r *= 1 + 0.15 * sin(80 * q.z + sin(q.x * 9))
        case 4:
            let wave: Float = q.x * 15 + 3 * sin(q.y * 6) + q.z * 2
            let vein: Float = 0.92 + 0.08 * sin(wave)
            base *= vein
        default: break
        }
        if wet > 0 {
            let f = wet * clamp((n.z - 0.3) / 0.7, 0, 1)
            r = mix(r, 0.065, f)
            base *= 1 - 0.42 * f
        }
        n = outside ? n : -n
        normal = simd_dot(n, direction) < 0 ? n : geometric
        tangent = unit(t - normal * simd_dot(t, normal), fallback: perpendicular(normal))
        color = simd_min(base, Vec3(repeating: 1))
        rough = clamp(r, 0.04, 1)
        metal = m
        occlusion = ao
    }
}
