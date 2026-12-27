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
            guard var lhs = make(a, segments: segments) else { return nil }
            // Bound chord error relative to the extent of a plate for small bores.
            var cutterSegments = segments
            if case .subtract = node, let radius = b.boreRadius {
                let span = a.conservativeAABB().size.max()
                let proportion = min(1, sqrt(2*radius / max(span,1e-7)))
                cutterSegments = max(24, 4 * Int(ceil(Float(segments)*proportion/4)))
            }
            guard var rhs = make(b, segments: cutterSegments) else { return nil }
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

extension Prism {
    // Green's theorem over oriented contours. Holes subtract from area and
    // second moments, but add to perimeter. Units are metres.
    func properties(_ part: PartObj, density: Double, meshResolution: Int?) -> PartDiagnostics? {
        typealias Point = SIMD2<Double>
        let n = loops.reduce(0) { $0 + $1.count }
        guard n > 2, n < 4096 else { return nil }
        var edges: [(Point,Point)] = []
        var points: [Point] = []
        var area = 0.0, perimeter = 0.0, components = 0
        var centroid = Point.zero, moment = Point.zero
        var box = AABB.empty
        for loop in loops {
            var signed = 0.0
            for i in loop.indices {
                let a = Point(loop[i]), b = Point(loop[(i+1)%loop.count])
                let cross = a.x*b.y - b.x*a.y
                let delta = b-a
                let length = sqrt((delta*delta).sum())
                guard length > 1e-10 else { return nil }
                perimeter += length
                signed += cross / 2
                centroid += (a+b) * (cross / 6)
                let diagonal: Point = a*a + b*b
                let quadratic: Point = diagonal + a*b
                moment += quadratic * (cross / 12.0)
                edges.append((a,delta))
                points.append(a)
                box.include(Vec3(loop[i].x,loop[i].y,low))
            }
            if signed > 0 { components += 1 }
            area += signed
        }
        guard area > 1e-15, components > 0 else { return nil }
        box.max.z = high
        let height = Double(high - low)
        let volume = area * height
        let mass = volume * density
        centroid /= area
        let varXY = moment/area - centroid*centroid
        let varZ = height*height/12
        let inertia = [varXY.y+varZ,varXY.x+varZ,varXY.sum()].map { mass * max(0,$0) }
        let margin = DiagnosticsEngine.supportPolygonMargin(points: points, query: centroid)
        // Sample inward rays through the material from edge midpoints.
        var wall = height
        for i in stride(from: 0, to: edges.count, by: max(1,edges.count/128)) {
            let (start, d) = edges[i]
            let origin = start + d*0.5
            let dir = Point(-d.y,d.x) / sqrt((d*d).sum())
            for (p,e) in edges {
                let det = dir.x*e.y-dir.y*e.x
                if abs(det) < 1e-14 { continue }
                let t = p-origin
                let u = (t.x*dir.y-t.y*dir.x)/det
                if u < 0 || u > 1 { continue }
                let dist = (t.x*e.y-t.y*e.x)/det
                if dist > 1e-8 { wall = min(wall,dist) }
            }
        }
        var closed: Bool?
        if let resolution = meshResolution {
            closed = (try? MeshExporter.extractMesh(part: part, metal: nil, resolution: resolution)) != nil
        }
        return PartDiagnostics(name: part.name, watertight: closed, components: components,
            volume_m3: volume, volume_ml: volume * 1e6, mass_kg: mass, inertia_diag: inertia,
            surface_area_m2: 2*area + perimeter*height,
            bbox_min: (0..<3).map { Double(box.min[$0]) }, bbox_max: (0..<3).map { Double(box.max[$0]) },
            size_mm: (0..<3).map { Double(box.size[$0])*1000 },
            center_of_mass: [centroid.x,centroid.y,Double(high+low)/2],
            stands_upright: margin >= -0.0005, support_margin_mm: margin * 1000,
            overhang_ratio: 0, min_wall_mm: wall*1000)
    }
}

private extension SDFNode {
    var boreRadius: Float? {
        switch self {
        case let .cylinder(r,_,0): return r
        case let .transform(c,_,_,s): return c.boreRadius.map { $0*s }
        case let .material(c,_), let .repeatLinear(c,_,_): return c.boreRadius
        default: return nil
        }
    }
}
