import Foundation
import CTess
#if canImport(simd) && !PORTABLE
import simd
#endif

// Preserve constant-height solids as planar contours. Curves are sampled in
// the sketch plane only. Unsupported combinations go to the general SDF path.
struct Prism {
    var loops: [[Vec2]]
    var low: Float
    var high: Float

    static func make(_ node: SDFNode, segments: Int) -> Prism? {
        func centered(_ xy: [Vec2], _ h: Float) -> Prism {
            Prism(loops: [xy], low: -h, high: h)
        }
        switch node {
        case let .material(child, _): return make(child, segments: segments)
        case let .box(v, 0):
            return centered([Vec2(-v.x,-v.y),Vec2(v.x,-v.y),Vec2(v.x,v.y),Vec2(-v.x,v.y)], v.z)
        case let .cylinder(r,h,0):
            return centered((0..<segments).map { i in
                let t = Float(i)*2 * Float.pi / Float(segments)
                return Vec2(cos(t),sin(t)) * r
            }, h)
        case let .profile(points,h,false):
            let area = zip(points, points.dropFirst() + [points[0]]).reduce(Float(0)) { s, ab in
                s + ab.0.x * ab.1.y - ab.0.y * ab.1.x
            }
            return centered(area > 0 ? points : Array(points.reversed()), h)
        case let .transform(child, m, _, _):
            let c = m.columns
            guard c.2.x == 0, c.2.y == 0, c.2.z > 0, var p = make(child, segments: segments) else { return nil }
            p.low = p.low*c.2.z + c.3.z
            p.high = p.high*c.2.z + c.3.z
            p.loops = p.loops.map { loop in loop.map { v in
                let q = m * Vec4(v.x,v.y,0,1)
                return Vec2(q.x,q.y)
            }}
            return p
        case let .radial(child, count):
            guard count > 1, count <= 512, var p = make(child, segments: segments) else { return nil }
            let a = Float.pi / Float(count)
            guard p.loops.allSatisfy({ $0.allSatisfy { abs(atan2($0.y,$0.x)) < a } }),
                  p.loops.reduce(0, { $0+$1.count }) * Int(count) <= 32_768 else { return nil }
            let base = p.loops
            for k in 1..<Int(count) {
                let t = 2*a*Float(k), x = Vec2(cos(t),sin(t)), y = Vec2(-x.y,x.x)
                for loop in base { p.loops.append(loop.map { x * $0.x + y * $0.y }) }
            }
            return p
        case let .repeatLinear(child, step, count):
            guard count.z == 1, count.x*count.y <= 1024, var p = make(child, segments: segments) else { return nil }
            let base = p.loops
            guard base.reduce(0, { $0+$1.count }) * Int(count.x*count.y) <= 32_768 else { return nil }
            for i in 0..<2 where count[i] > 1 {
                guard base.allSatisfy({ $0.allSatisfy { abs($0[i]) < step[i]/2 } }) else { return nil }
            }
            p.loops.removeAll()
            for i in 0..<Int(count.x) {
                for j in 0..<Int(count.y) {
                    let offset = Vec2((Float(i)-(count.x-1)/2)*step.x,(Float(j)-(count.y-1)/2)*step.y)
                    for loop in base { p.loops.append(loop.map { $0 + offset }) }
                }
            }
            return p
        case let .subtract(a,b,0), let .union(a,b,0), let .intersect(a,b,0):
            guard var lhs = make(a, segments: segments), var rhs = make(b, segments: segments) else { return nil }
            var rule = TESS_WINDING_POSITIVE
            switch node {
            case .subtract:
                guard rhs.low <= lhs.low && rhs.high >= lhs.high else { return nil }
                rhs.loops = rhs.loops.map { Array($0.reversed()) }
            case .intersect:
                lhs.low = max(lhs.low,rhs.low)
                lhs.high = min(lhs.high,rhs.high)
                guard lhs.high > lhs.low else { return nil }
                rule = TESS_WINDING_ABS_GEQ_TWO
            default:
                guard lhs.low == rhs.low && lhs.high == rhs.high else { return nil }
            }
            lhs.loops += rhs.loops
            guard let merged = lhs.tessellate(rule, boundary: true) else { return nil }
            lhs.loops = merged.elements.map { range in
                Array(merged.vertices[range[0]..<(range[0]+range[1])])
            }
            return lhs
        default: return nil
        }
    }

    private func tessellate(_ rule: TessWindingRule, boundary: Bool) -> (vertices: [Vec2], elements: [[Int]])? {
        guard let t = tessNewTess(nil) else { return nil }
        defer { tessDeleteTess(t) }
        for loop in loops {
            loop.withUnsafeBytes { tessAddContour(t,2,$0.baseAddress,8,Int32(loop.count)) }
        }
        let mode = boundary ? TESS_BOUNDARY_CONTOURS : TESS_CONNECTED_POLYGONS
        let axis: [Float] = [0,0,1]
        guard tessTesselate(t,Int32(rule.rawValue),Int32(mode.rawValue),3,2,axis) != 0,
              tessGetElementCount(t) > 0, let v = tessGetVertices(t), let e = tessGetElements(t) else { return nil }
        let points = (0..<Int(tessGetVertexCount(t))).map { Vec2(v[2*$0],v[2*$0+1]) }
        let stride = boundary ? 2 : 6
        let elements = (0..<Int(tessGetElementCount(t))).map { i in
            (0..<stride).map { j in Int(e[i*stride+j]) }
        }
        return (points, elements)
    }

    func mesh(_ part: PartObj) -> ExtractedMesh? {
        guard let (xy, faces) = tessellate(TESS_WINDING_POSITIVE, boundary: false) else { return nil }
        let n = UInt32(xy.count)
        var indices = [UInt32]()
        indices.reserveCapacity(faces.count * 12)
        for f in faces {
            let a = UInt32(f[0]), b = UInt32(f[1]), c = UInt32(f[2])
            indices += [a,c,b, a+n,b+n,c+n]
            for i in 0..<3 where f[i+3] < 0 {
                let x = UInt32(f[i]), y = UInt32(f[(i+1)%3])
                indices += [x,y,y+n, x,y+n,x+n]
            }
        }
        let verts = [low, high].flatMap { z in xy.map { Vec3($0.x,$0.y,z) } }
        let normals = [Float(-1),1].flatMap { Array(repeating: Vec3(0,0,$0), count: xy.count) }
        var m = ExtractedMesh(name: part.name, materialIndex: part.materialIndex,
                              positions: verts, normals: normals, indices: indices)
        m.flatShaded = true
        return m.closedEdges ? m : nil
    }
}
