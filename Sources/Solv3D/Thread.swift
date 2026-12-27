import Foundation

#if canImport(simd) && !PORTABLE
    import simd
#endif

/// One start, constant pitch, flat crests and roots. Radius varies in
/// helical phase (axial turns minus angular turns), including at the seam.
public struct ScrewThread: Sendable {
    let radius, halfHeight, pitch, depth, hand: Float

    var op: GPUOp {
        let slope = depth / (0.375 * pitch)
        let angular = depth / (0.375 * 2 * .pi * (radius - depth))
        let step = 1 / sqrt(1 + slope * slope + angular * angular)
        return GPUOp(
            opcode: .primThread, p0: Vec4(radius, halfHeight, pitch, depth),
            p1: Vec4(hand / (2 * .pi), step, 0, 0))
    }

    static func drop(_ phase: Float) -> Float {
        clamp((abs(phase - phase.rounded()) - 0.0625) / 0.375, 0, 1)
    }

    /// Connect the diagonal along the helix to preserve narrow crests.
    /// Sample the end planes explicitly even for fractional turns.
    static func mesh(_ part: PartObj, _ resolution: Int) -> ExtractedMesh? {
        var node = part.node
        var matrix = Mat4Util.identity
        while true {
            switch node {
            case .material(let next, _): node = next
            case .transform(let next, let m, _, _):
                matrix = matrix * m
                node = next
            case .thread(let screw): return screw.build(part, matrix, resolution)
            default: return nil
            }
        }
    }

    private func build(_ part: PartObj, _ matrix: simd_float4x4, _ resolution: Int) -> ExtractedMesh {
        let n = min(96, max(32, 16 * ((resolution + 15) / 16)))
        let slices = max(1, Int((2 * halfHeight / pitch * Float(n)).rounded()))
        let angles = (0..<n).map { Float($0) / Float(n) }
        let rays = angles.map { Vec3(cos(2 * .pi * $0), sin(2 * .pi * $0), 0) }
        var points: [Vec3] = []
        var indices: [UInt32] = []
        points.reserveCapacity(n * (slices + 1) + 2)
        indices.reserveCapacity(n * (slices + 1) * 6)
        for j in 0...slices {
            let z = halfHeight * (2 * Float(j) / Float(slices) - 1)
            for i in 0..<n {
                let r = radius - depth * Self.drop(z / pitch - hand * angles[i])
                let v = rays[i] * r + Vec3(0, 0, z)
                points.append(Mat4Util.transformPoint(matrix, v))
                if j == 0 { continue }
                let a = UInt32((j - 1) * n + i)
                let b = UInt32((j - 1) * n + (i + 1) % n)
                let c = a + UInt32(n)
                let d = b + UInt32(n)
                indices += hand > 0 ? [a, b, d, a, d, c] : [a, b, c, b, d, c]
            }
        }
        let bottom = UInt32(points.count)
        let top = bottom + 1
        let end = UInt32(slices * n)
        points.append(Mat4Util.transformPoint(matrix, Vec3(0, 0, -halfHeight)))
        points.append(Mat4Util.transformPoint(matrix, Vec3(0, 0, halfHeight)))
        for i in 0..<n {
            let a = UInt32(i)
            let b = UInt32((i + 1) % n)
            indices += [bottom, b, a, top, end + a, end + b]
        }
        return ExtractedMesh(
            name: part.name, materialIndex: part.materialIndex, positions: points,
            normals: Array(repeating: Vec3(0, 0, 1), count: points.count), indices: indices, flatShaded: true)
    }
}
