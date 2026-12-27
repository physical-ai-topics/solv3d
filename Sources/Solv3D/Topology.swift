import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

extension ExtractedMesh {
    // Closed, consistently oriented indexed edges. Check coincident positions too:
    // STL discards indexing. This test does not detect self-intersection.
    var closedEdges: Bool {
        guard !indices.isEmpty, Set(positions).count == positions.count else { return false }
        // Each vertex owns a short list of outgoing half-edges. Each undirected
        // edge must appear exactly once in each direction.
        var first = [Int32](repeating: -1, count: positions.count)
        var next = [Int32](repeating: -1, count: indices.count)
        @inline(__always) func end(_ i: Int) -> Int { Int(indices[i % 3 == 2 ? i - 2 : i + 1]) }
        for i in indices.indices {
            let a = Int(indices[i])
            if i % 3 == 0 {
                let n = simd_cross(positions[Int(indices[i+1])] - positions[a], positions[Int(indices[i+2])] - positions[a])
                guard simd_dot(n,n) > 0 else { return false }
            }
            next[i] = first[a]
            first[a] = Int32(i)
        }
        for i in indices.indices {
            let a = Int(indices[i]), b = end(i)
            var k = Int(first[b]), found = false
            while k >= 0 {
                if end(k) == a {
                    guard !found else { return false }
                    found = true
                }
                k = Int(next[k])
            }
            if !found { return false }
        }
        return true
    }
}

// A simple surface net has a single vertex per cell. A face with alternating
// signs can connect four sheets to the same edge. In that case triangulate
// a conforming six-tetrahedra subdivision with one vertex per crossing edge.
struct TetraMesher {
    let field: [Vec2]
    let nx: Int, ny: Int, nz: Int
    let origin: Vec3, step: Vec3
    private var ids: [UInt64: UInt32] = [:]
    private var points: [Vec3] = []
    private var triangles: [UInt32] = []

    init(_ field: [Vec2], _ nx: Int, _ ny: Int, _ nz: Int, _ origin: Vec3, _ step: Vec3) {
        self.field = field
        self.nx = nx
        self.ny = ny
        self.nz = nz
        self.origin = origin
        self.step = step
    }
    private func point(_ index: Int) -> Vec3 {
        Vec3(Float(index%nx), Float((index/nx)%ny), Float(index/(nx*ny)))
    }
    private mutating func vertex(_ inside: Int, _ outside: Int) -> UInt32 {
        let key = UInt64(inside) << 32 | UInt64(outside)
        if let v = ids[key] { return v }
        let t = field[inside].x / (field[inside].x - field[outside].x)
        let grid = mix(point(inside), point(outside), clamp(t, 0.0001, 0.9999))
        let id = UInt32(points.count)
        points.append(origin + step * grid)
        ids[key] = id
        return id
    }
    private mutating func face(_ a: UInt32, _ b: UInt32, _ c: UInt32, toward d: Vec3) {
        let n = simd_cross(points[Int(b)]-points[Int(a)], points[Int(c)]-points[Int(a)])
        triangles.append(contentsOf: simd_dot(n,d) > 0 ? [a,b,c] : [a,c,b])
    }
    mutating func build(_ part: PartObj) throws -> ExtractedMesh {
        let plane = nx*ny
        let ring = [1,1+nx,nx,nx+plane,plane,plane+1,1]
        for z in 0..<(nz-1) {
            for y in 0..<(ny-1) {
                for x in 0..<(nx-1) {
                    let first = (z*ny+y)*nx+x, last = first + plane + nx + 1
                    let sign = field[first].x < 0
                    if (field[last].x < 0) == sign && ring.allSatisfy({ (field[first+$0].x < 0) == sign }) { continue }
                    for k in 0..<6 {
                        let tet = [first,first+ring[k],first+ring[k+1],last]
                        let ins = tet.filter { field[$0].x < 0 }
                        if ins.isEmpty || ins.count == 4 { continue }
                        let outs = tet.filter { field[$0].x >= 0 }
                        let d = step * (point(outs[0]) - point(ins[0]))
                        let a = vertex(ins[0],outs[0])
                        if ins.count == 2 {
                            let b = vertex(ins[0],outs[1])
                            let c = vertex(ins[1],outs[1])
                            let e = vertex(ins[1],outs[0])
                            face(a,b,c,toward:d)
                            face(a,c,e,toward:d)
                        } else {
                            let b = ins.count == 1 ? vertex(ins[0],outs[1]) : vertex(ins[1],outs[0])
                            let c = ins.count == 1 ? vertex(ins[0],outs[2]) : vertex(ins[2],outs[0])
                            face(a,b,c,toward:d)
                        }
                    }
                }
            }
        }
        let ops = SDFCompiler.compile(part.node)
        let normals = points.map { SDFEvaluator.gradient(ops, $0, eps: step.min()*0.2) }
        let mesh = ExtractedMesh(name: part.name, materialIndex: part.materialIndex,
                                 positions: points, normals: normals, indices: triangles)
        guard mesh.closedEdges else {
            throw DSLError("cannot form a closed mesh for '\(part.name)' at this resolution, try --res or check feature sizes")
        }
        return mesh
    }
}
