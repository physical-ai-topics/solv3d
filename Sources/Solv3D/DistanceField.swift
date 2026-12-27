import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

/// Flatten simple chains of turned parts and drilled bores once, outside the
/// grid loop. Keep the general interpreter for blends and nested cutters.
struct DistanceField: Sendable {
    private struct Cylinder: Sendable {
        let origin, axis: Vec3
        let radius, halfHeight, edge: Float
        let operation: Int
    }
    private let terms: [Cylinder]
    let ops: [GPUOp]

    init(_ node: SDFNode) {
        ops = SDFCompiler.compile(node)
        var list: [Cylinder] = []
        func collect(_ n: SDFNode, _ matrix: simd_float4x4, _ op: Int) -> Bool {
            switch n {
            case let .material(c,_): return collect(c,matrix,op)
            case let .transform(c,m,_,_): return collect(c,matrix*m,op)
            case let .union(a,b,0) where op == 0: return collect(a,matrix,0) && collect(b,matrix,1)
            case let .subtract(a,b,0) where op == 0: return collect(a,matrix,0) && collect(b,matrix,2)
            case let .intersect(a,b,0) where op == 0: return collect(a,matrix,0) && collect(b,matrix,3)
            case let .cylinder(r,h,f):
                let z = matrix.columns.2, t = matrix.columns.3
                let v = Vec3(z.x,z.y,z.z)
                let s = simd_length(v)
                guard s > 0 else { return false }
                list.append(Cylinder(origin: Vec3(t.x,t.y,t.z), axis: v/s,
                                     radius: r*s, halfHeight: h*s, edge: f*s, operation: op))
                return true
            default: return false
            }
        }
        terms = collect(node,matrix_identity_float4x4,0) ? list : []
    }

    @inline(__always)
    func distance(_ p: Vec3) -> Float {
        if terms.isEmpty { return SDFEvaluator.eval(ops,p).x }
        var value = Float.infinity
        for c in terms {
            let v = p-c.origin
            let axial = simd_dot(v,c.axis)
            let r = simd_length(v-c.axis*axial)-c.radius
            let z = abs(axial)-c.halfHeight
            let distance = (r > 0 && z > 0 ? sqrt(r*r+z*z) : max(r,z)) - c.edge
            switch c.operation {
            case 2: value = max(value,-distance)
            case 3: value = max(value,distance)
            default: value = min(value,distance)
            }
        }
        return value
    }

    @inline(__always)
    func gradient(_ p: Vec3, eps: Float) -> Vec3 {
        if terms.isEmpty { return SDFEvaluator.gradient(ops,p,eps:eps) }
        let a = Vec3(eps,-eps,-eps), b = Vec3(-eps,-eps,eps)
        let c = Vec3(-eps,eps,-eps), d = Vec3(repeating: eps)
        let first = a*distance(p+a) + b*distance(p+b)
        let last = c*distance(p+c) + d*distance(p+d)
        let g = first + last, length = simd_length(g)
        return length > 1e-8 ? g/length : Vec3(0,0,1)
    }
}
