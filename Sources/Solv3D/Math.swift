import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

public typealias Vec2 = SIMD2<Float>
public typealias Vec3 = SIMD3<Float>
public typealias Vec4 = SIMD4<Float>

public struct AABB: Sendable, Codable {
    public var min: Vec3
    public var max: Vec3

    public init(min: Vec3, max: Vec3) {
        self.min = min
        self.max = max
    }

    public static let empty = AABB(
        min: Vec3(Float.infinity, Float.infinity, Float.infinity),
        max: Vec3(-Float.infinity, -Float.infinity, -Float.infinity)
    )

    public var isEmpty: Bool {
        min.x > max.x || min.y > max.y || min.z > max.z
    }

    public var center: Vec3 { (min + max) * 0.5 }
    public var size: Vec3 { max - min }
    public var halfSize: Vec3 { (max - min) * 0.5 }

    public mutating func include(_ p: Vec3) {
        min = simd_min(min, p)
        max = simd_max(max, p)
    }

    public func union(_ other: AABB) -> AABB {
        if isEmpty { return other }
        if other.isEmpty { return self }
        return AABB(min: simd_min(min, other.min), max: simd_max(max, other.max))
    }

    public func expanded(by margin: Float) -> AABB {
        AABB(min: min - Vec3(repeating: margin), max: max + Vec3(repeating: margin))
    }

    public func transformed(by m: simd_float4x4) -> AABB {
        if isEmpty { return self }
        var out = AABB.empty
        let xs = [min.x, max.x]
        let ys = [min.y, max.y]
        let zs = [min.z, max.z]
        for x in xs {
            for y in ys {
                for z in zs {
                    let v = m * Vec4(x, y, z, 1)
                    out.include(Vec3(v.x, v.y, v.z))
                }
            }
        }
        return out
    }

    public func distanceTo(_ other: AABB) -> Float {
        let dx = Swift.max(0, Swift.max(min.x - other.max.x, other.min.x - max.x))
        let dy = Swift.max(0, Swift.max(min.y - other.max.y, other.min.y - max.y))
        let dz = Swift.max(0, Swift.max(min.z - other.max.z, other.min.z - max.z))
        return sqrt(dx * dx + dy * dy + dz * dz)
    }

    public func overlaps(_ other: AABB) -> Bool {
        min.x <= other.max.x && max.x >= other.min.x &&
        min.y <= other.max.y && max.y >= other.min.y &&
        min.z <= other.max.z && max.z >= other.min.z
    }
}

public enum Mat4Util {
    public static let identity = matrix_identity_float4x4

    public static func translation(_ t: Vec3) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = Vec4(t.x, t.y, t.z, 1)
        return m
    }

    public static func scale(_ s: Vec3) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.0.x = s.x
        m.columns.1.y = s.y
        m.columns.2.z = s.z
        return m
    }

    public static func rotX(_ deg: Float) -> simd_float4x4 {
        let r = deg * .pi / 180.0
        let c = cos(r), s = sin(r)
        return simd_float4x4(columns: (
            Vec4(1, 0, 0, 0),
            Vec4(0, c, s, 0),
            Vec4(0, -s, c, 0),
            Vec4(0, 0, 0, 1)
        ))
    }

    public static func rotY(_ deg: Float) -> simd_float4x4 {
        let r = deg * .pi / 180.0
        let c = cos(r), s = sin(r)
        return simd_float4x4(columns: (
            Vec4(c, 0, -s, 0),
            Vec4(0, 1, 0, 0),
            Vec4(s, 0, c, 0),
            Vec4(0, 0, 0, 1)
        ))
    }

    public static func rotZ(_ deg: Float) -> simd_float4x4 {
        let r = deg * .pi / 180.0
        let c = cos(r), s = sin(r)
        return simd_float4x4(columns: (
            Vec4(c, s, 0, 0),
            Vec4(-s, c, 0, 0),
            Vec4(0, 0, 1, 0),
            Vec4(0, 0, 0, 1)
        ))
    }

    public static func rotationXYZ(_ deg: Vec3) -> simd_float4x4 {
        rotZ(deg.z) * rotY(deg.y) * rotX(deg.x)
    }

    public static func transformPoint(_ m: simd_float4x4, _ p: Vec3) -> Vec3 {
        let r = m * Vec4(p.x, p.y, p.z, 1)
        return Vec3(r.x, r.y, r.z)
    }
}

@inline(__always)
public func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
    min(max(x, lo), hi)
}

@inline(__always)
public func mix(_ a: Float, _ b: Float, _ t: Float) -> Float {
    a * (1 - t) + b * t
}

@inline(__always)
public func mix(_ a: Vec3, _ b: Vec3, _ t: Float) -> Vec3 {
    a * (1 - t) + b * t
}
