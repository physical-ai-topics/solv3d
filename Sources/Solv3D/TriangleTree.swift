import Foundation

#if canImport(simd) && !PORTABLE
    import simd
#endif

/// Preorder, stackless bounding volume hierarchy. A missed box skips
/// the complete subtree. Rays only read the arrays after construction.
struct TriangleTree: Sendable {
    struct Triangle: Sendable {
        let a, ab, ac: Vec3
        let mesh, first: Int
        var center: Vec3 { a + (ab + ac) / 3 }
    }
    struct Hit {
        var distance: Float
        var triangle = -1
        var u: Float = 0, v: Float = 0
    }
    private struct Node: Sendable {
        let box: AABB
        var skip: Int
        let first, count: Int
    }
    private(set) var faces = [Triangle]()
    private var nodes = [Node]()

    init(_ meshes: [ExtractedMesh]) throws {
        let total = meshes.reduce(0) { $0 + $1.triangleCount }
        guard (1...2_000_000).contains(total) else { throw DSLError("trace expects 1..2000000 triangles") }
        faces.reserveCapacity(total)
        for (id, m) in meshes.enumerated() {
            for k in stride(from: 0, to: m.indices.count, by: 3) {
                let a = m.positions[Int(m.indices[k])]
                let ab = m.positions[Int(m.indices[k + 1])] - a
                let ac = m.positions[Int(m.indices[k + 2])] - a
                faces.append(Triangle(a: a, ab: ab, ac: ac, mesh: id, first: k))
            }
        }
        build(0, total, 0)
    }

    private mutating func build(_ start: Int, _ end: Int, _ depth: Int) {
        var box = AABB.empty
        var centers = AABB.empty
        for i in start..<end {
            let f = faces[i]
            centers.include(f.center)
            box.include(f.a)
            box.include(f.a + f.ab)
            box.include(f.a + f.ac)
        }
        let index = nodes.count
        let leaf = end - start <= 6 || depth >= 48
        nodes.append(Node(box: box, skip: index + 1, first: start, count: leaf ? end - start : 0))
        if leaf { return }
        let d = centers.size
        let axis = d.x >= max(d.y, d.z) ? 0 : (d.y >= d.z ? 1 : 2)
        let split = centers.center[axis]
        var middle = start
        for i in start..<end where faces[i].center[axis] < split {
            faces.swapAt(i, middle)
            middle += 1
        }
        if middle == start || middle == end { middle = (start + end) / 2 }
        build(start, middle, depth + 1)
        build(middle, end, depth + 1)
        nodes[index].skip = nodes.count
    }

    func cast(_ origin: Vec3, _ dir: Vec3, _ near: Float, limit: Float = .infinity) -> Hit {
        var best = Hit(distance: limit)
        var i = 0
        var inv = Vec3(repeating: 1) / dir
        for k in 0..<3 where !inv[k].isFinite { inv[k] = 1e30 }
        while i < nodes.count {
            let node = nodes[i]
            let a = (node.box.min - origin) * inv
            let b = (node.box.max - origin) * inv
            let entry = max(simd_min(a, b).max(), near)
            let exit = min(simd_max(a, b).min(), best.distance)
            if exit < entry {
                i = node.skip
                continue
            }
            i += 1
            for id in node.first..<(node.first + node.count) {
                let t = faces[id]
                let p = simd_cross(dir, t.ac)
                let det = simd_dot(t.ab, p)
                if abs(det) < 1e-24 { continue }
                let offset = origin - t.a
                let u = simd_dot(offset, p) / det
                if u < 0 || u > 1 { continue }
                let q = simd_cross(offset, t.ab)
                let v = simd_dot(dir, q) / det
                if v < 0 || u + v > 1 { continue }
                let distance = simd_dot(t.ac, q) / det
                if distance > near && distance < best.distance {
                    best = Hit(distance: distance, triangle: id, u: u, v: v)
                }
            }
        }
        return best
    }
}
