import Foundation
import Dispatch
#if canImport(simd) && !PORTABLE
import simd
#else
// The core uses only affine transforms and Swift's built-in SIMD vectors.
public struct simd_float4x4: Sendable {
    var columns: (Vec4, Vec4, Vec4, Vec4)
    static func * (m: Self, v: Vec4) -> Vec4 {
        let (x,y,z,w) = m.columns
        return (x*v.x + y*v.y) + (z*v.z + w*v.w)
    }
    static func * (m: Self, n: Self) -> Self {
        let (x,y,z,w) = n.columns
        return Self(columns: (m*x,m*y,m*z,m*w))
    }
}
let matrix_identity_float4x4 = simd_float4x4(columns: (
    Vec4(1,0,0,0), Vec4(0,1,0,0), Vec4(0,0,1,0), Vec4(0,0,0,1)
))
func simd_min(_ a: Vec3, _ b: Vec3) -> Vec3 { Vec3(min(a.x,b.x),min(a.y,b.y),min(a.z,b.z)) }
func simd_max(_ a: Vec3, _ b: Vec3) -> Vec3 { Vec3(max(a.x,b.x),max(a.y,b.y),max(a.z,b.z)) }
func simd_abs(_ a: Vec3) -> Vec3 { Vec3(abs(a.x),abs(a.y),abs(a.z)) }
func simd_cross(_ a: Vec3, _ b: Vec3) -> Vec3 {
    Vec3(a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x)
}
func simd_dot(_ a: Vec3, _ b: Vec3) -> Float { (a*b).sum() }
func simd_dot(_ a: Vec2, _ b: Vec2) -> Float { (a*b).sum() }
func simd_length(_ v: Vec3) -> Float { sqrt(simd_dot(v,v)) }
func simd_length(_ v: Vec2) -> Float { sqrt(simd_dot(v,v)) }
func simd_normalize(_ v: Vec3) -> Vec3 { v / max(simd_length(v),1e-20) }
#endif

enum CPUGrid {
    // Small contiguous batches minimize scheduling overhead and preserve order.
    static func map<T: Sendable>(_ n: Int, _ body: @Sendable (Int) -> T) -> [T] {
        guard n > 0 else { return [] }
        return Array(unsafeUninitializedCapacity: n) { buffer, count in
            nonisolated(unsafe) let start = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: (n + 255) / 256) { block in
                for i in (block*256)..<min(n, (block+1)*256) {
                    start.advanced(by: i).initialize(to: body(i))
                }
            }
            count = n
        }
    }

    // concurrentPerform joins before the buffer is released. Each worker owns one Z slice.
    static func evaluate(_ ops: [GPUOp], evaluator: DistanceField? = nil, box: AABB, nx: Int, ny: Int, nz: Int) -> [Vec2] {
        let step = box.size / Vec3(Float(nx-1),Float(ny-1),Float(nz-1))
        return Array(unsafeUninitializedCapacity: nx*ny*nz) { buffer, count in
            nonisolated(unsafe) let start = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: nz) { z in
                let pz = box.min.z + Float(z)*step.z
                for y in 0..<ny {
                    let py = box.min.y + Float(y)*step.y
                    let row = start.advanced(by: (z*ny+y)*nx)
                    for x in 0..<nx {
                        let p = Vec3(box.min.x+Float(x)*step.x,py,pz)
                        row.advanced(by: x).initialize(to: evaluator.map { Vec2($0.distance(p),0) } ?? SDFEvaluator.eval(ops,p))
                    }
                }
            }
            count = buffer.count
        }
    }
}

func monotonicSeconds() -> Double {
    Double(DispatchTime.now().uptimeNanoseconds) * 1e-9
}
