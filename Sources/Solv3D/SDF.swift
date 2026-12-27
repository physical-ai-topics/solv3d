import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

public struct MaterialDef: Equatable, Sendable, Codable {
    public var name: String
    public var color: Vec3         // linear RGB
    public var metallic: Float
    public var roughness: Float
    public var emission: Float
    public var pattern: Int32      // 0=solid, 1=wood, 2=checker, 3=brushed, 4=marble, 5=grid
    public var patternScale: Float
    var surface = SurfaceStyle()
    public var densityKgM3: Double

    public init(
        name: String = "default",
        color: Vec3 = Vec3(0.75, 0.76, 0.78),
        metallic: Float = 0.0,
        roughness: Float = 0.45,
        emission: Float = 0.0,
        pattern: Int32 = 0,
        patternScale: Float = 10.0,
        densityKgM3: Double = 1200.0
    ) {
        self.name = name
        self.color = color
        self.metallic = metallic
        self.roughness = roughness
        self.emission = emission
        self.pattern = pattern
        self.patternScale = patternScale
        self.densityKgM3 = densityKgM3
    }

    public static func defaultDensity(for name: String) -> Double {
        switch name.lowercased() {
        case "ceramic", "porcelain": return 2400.0
        case "walnut", "wood", "oak": return 650.0
        case "steel", "stainless", "iron", "dark_metal": return 7850.0
        case "aluminum", "alu", "anodized_orange", "orange", "anodized_blue", "blue": return 2700.0
        case "titanium": return 4430.0
        case "brass": return 8500.0
        case "gold": return 19300.0
        case "copper": return 8960.0
        case "rubber", "tpu": return 1150.0
        case "plastic", "pla", "abs": return 1240.0
        case "carbon": return 1600.0
        case "marble": return 2700.0
        default: return 1200.0
        }
    }

    public static func srgbToLinear(_ c: Vec3) -> Vec3 {
        Vec3(pow(max(c.x, 0), 2.2), pow(max(c.y, 0), 2.2), pow(max(c.z, 0), 2.2))
    }

    public static func preset(_ name: String) -> MaterialDef? {
        switch name.lowercased() {
        case "glass", "water":
            var m = MaterialDef(name:name, color:Vec3(0.96,0.99,1), roughness:0.06)
            m.surface.transmission = 1
            m.surface.ior = name.lowercased() == "water" ? 1.333 : 1.5
            return m
        case "lacquer":
            var m = MaterialDef(name:name, color:Vec3(0.16,0.19,0.22), roughness:0.3)
            m.surface.coat = 1
            return m
        case "velvet":
            var m = MaterialDef(name:name,color:Vec3(0.35,0.065,0.06),roughness:0.92)
            m.surface.sheen = 0.8
            return m
        case "ceramic", "porcelain":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.95, 0.93, 0.89)), metallic: 0.0, roughness: 0.14)
        case "walnut", "wood":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.36, 0.22, 0.13)), metallic: 0.0, roughness: 0.42, pattern: 1, patternScale: 18.0)
        case "oak":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.68, 0.52, 0.34)), metallic: 0.0, roughness: 0.48, pattern: 1, patternScale: 15.0)
        case "steel", "stainless":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.76, 0.78, 0.81)), metallic: 0.96, roughness: 0.24, pattern: 3, patternScale: 80.0)
        case "aluminum", "alu":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.84, 0.86, 0.89)), metallic: 0.94, roughness: 0.28, pattern: 3, patternScale: 60.0)
        case "titanium":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.56, 0.55, 0.53)), metallic: 0.92, roughness: 0.32, pattern: 3, patternScale: 70.0)
        case "brass":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.86, 0.68, 0.32)), metallic: 0.95, roughness: 0.22)
        case "gold":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.98, 0.78, 0.30)), metallic: 0.98, roughness: 0.16)
        case "copper":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.92, 0.50, 0.34)), metallic: 0.96, roughness: 0.20)
        case "rubber", "tpu":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.14, 0.15, 0.17)), metallic: 0.0, roughness: 0.86)
        case "plastic", "pla", "abs":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.22, 0.52, 0.88)), metallic: 0.0, roughness: 0.36)
        case "matte", "clay":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.76, 0.72, 0.66)), metallic: 0.0, roughness: 0.88)
        case "carbon":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.16, 0.17, 0.19)), metallic: 0.25, roughness: 0.34, pattern: 2, patternScale: 240.0)
        case "marble":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.92, 0.91, 0.89)), metallic: 0.0, roughness: 0.18, pattern: 4, patternScale: 8.0)
        case "emissive", "led", "glow":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(1.0, 0.92, 0.75)), metallic: 0.0, roughness: 0.2, emission: 6.0)
        case "anodized_orange", "orange":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.92, 0.36, 0.12)), metallic: 0.78, roughness: 0.30)
        case "anodized_blue", "blue":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.16, 0.44, 0.86)), metallic: 0.75, roughness: 0.30)
        case "dark_metal", "iron":
            return MaterialDef(name: name, color: srgbToLinear(Vec3(0.24, 0.25, 0.28)), metallic: 0.88, roughness: 0.38)
        default:
            return nil
        }
    }
}

public indirect enum SDFNode: Sendable {
    case box(halfSize: Vec3, round: Float)
    case sphere(radius: Float)
    case cylinder(radius: Float, halfHeight: Float, round: Float)
    case cone(r0: Float, r1: Float, halfHeight: Float)
    case torus(majorR: Float, minorR: Float)
    case capsule(a: Vec3, b: Vec3, radius: Float)
    case contours([[Vec2]], halfHeight: Float)
    case profile([Vec2], halfHeight: Float, revolve: Bool)
    case loft([[Vec2]], [Float])
    case thread(ScrewThread)
    case hexPrism(radius: Float, halfHeight: Float)

    case union(SDFNode, SDFNode, k: Float)
    case subtract(SDFNode, SDFNode, k: Float)
    case intersect(SDFNode, SDFNode, k: Float)

    case round(SDFNode, radius: Float)
    case shell(SDFNode, thickness: Float)
    case material(SDFNode, matIndex: Int32)

    case transform(SDFNode, matrix: simd_float4x4, invMatrix: simd_float4x4, uniformScale: Float)
    case mirror(SDFNode, axisMask: Int32)
    case radial(SDFNode, count: Int32)
    case warp(SDFNode, Warp)
    case twist(SDFNode, amount: Float)
    case bend(SDFNode, amount: Float)
    case repeatLinear(SDFNode, step: Vec3, count: Vec3)
}

public extension SDFNode {
    func conservativeAABB() -> AABB {
        switch self {
        case let .box(h, r):
            let e = h + Vec3(repeating: r)
            return AABB(min: -e, max: e)
        case let .sphere(r):
            return AABB(min: Vec3(repeating: -r), max: Vec3(repeating: r))
        case let .cylinder(r, hh, rd):
            let e = Vec3(r + rd, r + rd, hh + rd)
            return AABB(min: -e, max: e)
        case let .cone(r0, r1, hh):
            let r = max(r0, r1)
            return AABB(min: Vec3(-r, -r, -hh), max: Vec3(r, r, hh))
        case let .torus(R, r):
            return AABB(min: Vec3(-(R + r), -(R + r), -r), max: Vec3(R + r, R + r, r))
        case let .capsule(a, b, r):
            return AABB(min: simd_min(a, b) - Vec3(repeating: r), max: simd_max(a, b) + Vec3(repeating: r))
        case let .loft(profiles, heights):
            var bounds = AABB.empty
            for (profile,z) in zip(profiles,heights) {
                for point in profile { bounds.include(Vec3(point.x, point.y, z)) }
            }
            return bounds
        case let .contours(loops,h):
            var b = AABB.empty
            for loop in loops { for p in loop { b.include(Vec3(p.x,p.y,-h)) } }
            b.max.z = h
            return b
        case let .profile(points, h, revolve):
            let x = points.map { $0.x }, y = points.map { $0.y }
            let r = x.max()!, lo = y.min()!, hi = y.max()!
            if revolve { return AABB(min: Vec3(-r, -r, lo), max: Vec3(r, r, hi)) }
            return AABB(min: Vec3(x.min()!, lo, -h), max: Vec3(r, hi, h))
        case .thread(let screw):
            let half = Vec3(screw.radius,screw.radius,screw.halfHeight)
            return AABB(min:-half,max:half)
        case let .hexPrism(r, hh):
            let rx = r * 1.155
            return AABB(min: Vec3(-rx, -rx, -hh), max: Vec3(rx, rx, hh))
        case let .union(a, b, k):
            return a.conservativeAABB().union(b.conservativeAABB()).expanded(by: k * 0.35)
        case let .subtract(a, _, k):
            return a.conservativeAABB().expanded(by: k * 0.1)
        case let .intersect(a, b, _):
            let ba = a.conservativeAABB(), bb = b.conservativeAABB()
            return AABB(min: simd_max(ba.min, bb.min), max: simd_min(ba.max, bb.max))
        case let .round(n, r):
            return n.conservativeAABB().expanded(by: r)
        case let .shell(n, t):
            return n.conservativeAABB().expanded(by: t * 0.5)
        case let .material(n, _):
            return n.conservativeAABB()
        case let .transform(n, m, _, _):
            return n.conservativeAABB().transformed(by: m)
        case let .mirror(n, mask):
            var b = n.conservativeAABB()
            if (mask & 1) != 0 {
                let m = max(abs(b.min.x), abs(b.max.x))
                b.min.x = -m; b.max.x = m
            }
            if (mask & 2) != 0 {
                let m = max(abs(b.min.y), abs(b.max.y))
                b.min.y = -m; b.max.y = m
            }
            if (mask & 4) != 0 {
                let m = max(abs(b.min.z), abs(b.max.z))
                b.min.z = -m; b.max.z = m
            }
            return b
        case let .radial(n, _):
            let b = n.conservativeAABB()
            let r = hypot(max(abs(b.min.x), abs(b.max.x)), max(abs(b.min.y), abs(b.max.y)))
            return AABB(min: Vec3(-r, -r, b.min.z), max: Vec3(r, r, b.max.z))
        case let .warp(_, w): return w.bounds
        case let .twist(n, _):
            let b = n.conservativeAABB()
            let r = hypot(max(abs(b.min.x), abs(b.max.x)), max(abs(b.min.y), abs(b.max.y)))
            return AABB(min: Vec3(-r, -r, b.min.z), max: Vec3(r, r, b.max.z))
        case let .bend(n, _):
            let b = n.conservativeAABB()
            let ext = simd_length(b.size) * 0.75
            return AABB(min: b.center - Vec3(repeating: ext), max: b.center + Vec3(repeating: ext))
        case let .repeatLinear(n, step, count):
            let b = n.conservativeAABB()
            let span = Vec3(
                step.x * max(count.x - 1, 0) * 0.5,
                step.y * max(count.y - 1, 0) * 0.5,
                step.z * max(count.z - 1, 0) * 0.5
            )
            return AABB(min: b.min - span, max: b.max + span)
        }
    }

    /// Tighten conservative bounds using plane witnesses or approximate surface sampling.
    func exactAABB() -> AABB {
        let coarse = conservativeAABB()
        if coarse.isEmpty { return coarse }
        // Fast path for pure axis-aligned primitives
        switch self {
        case .box, .sphere, .thread, .cylinder, .cone, .torus, .capsule, .hexPrism, .profile, .contours, .loft:
            return coarse
        default:
            break
        }
        if case .subtract(_,_,0) = self, let section = Prism.make(self, segments: 72) {
            var bounds = AABB.empty
            for loop in section.loops {
                for v in loop { bounds.include(Vec3(v.x, v.y, section.low)) }
            }
            bounds.max.z = section.high
            return bounds
        }
        // If an actual surface witness exists on each bounding plane, the
        // conservative bounds are already tight (common for bores and slots).
        let field = DistanceField(self)
        let ops = field.ops
        let tolerance = max(1e-7, coarse.size.max() * 2e-7)
        var tightFaces = 0
        for axis in 0..<3 {
            for side in [coarse.min[axis], coarse.max[axis]] {
                if field.touchesPlane(axis, side, tolerance: tolerance) {
                    tightFaces += 1
                    continue
                }
                var p = coarse.center
                p[axis] = side
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                for (a, b): (Float, Float) in [(0,0), (0.25,0), (0,0.25), (0.25,0.25), (-0.25,-0.25), (0,0.35), (0.35,0), (0.1,0), (0,0.1), (0.35,-0.25), (-0.25,0.35)] {
                    p[u] = coarse.center[u] + a * coarse.size[u]
                    p[v] = coarse.center[v] + b * coarse.size[v]
                    if abs(SDFEvaluator.eval(ops, p).x) <= tolerance {
                        tightFaces += 1
                        break
                    }
                }
            }
        }
        if tightFaces == 6 { return coarse }
        let pad = max(simd_length(coarse.size) * 0.02, 1e-4)
        let b = coarse.expanded(by: pad)
        let n = 20
        let step = b.size / Float(n)
        let diag = simd_length(step) * 0.55
        var tight = AABB.empty
        for iz in 0...n {
            let z = b.min.z + Float(iz) * step.z
            for iy in 0...n {
                let y = b.min.y + Float(iy) * step.y
                for ix in 0...n {
                    let x = b.min.x + Float(ix) * step.x
                    let p = Vec3(x, y, z)
                    let d = SDFEvaluator.eval(ops, p).x
                    if d <= diag {
                        // Project sample onto surface along gradient for sub-millimeter accuracy
                        if d <= 0 {
                            tight.include(p)
                        } else {
                            let g = SDFEvaluator.gradient(ops, p)
                            let ps = p - g * d
                            if SDFEvaluator.eval(ops, ps).x <= diag * 0.25 {
                                tight.include(ps)
                            }
                        }
                    }
                }
            }
        }
        if tight.isEmpty { return coarse }
        // Refine 6 extreme faces by golden-section / raymarch from outside
        let c = tight.center
        let ext = tight.size * 0.5 + step
        var finalMin = tight.min
        var finalMax = tight.max
        let dirs: [(Int, Float)] = [(0, -1), (0, 1), (1, -1), (1, 1), (2, -1), (2, 1)]
        for (axis, sign) in dirs {
            var best: Float = sign < 0 ? Float.infinity : -Float.infinity
            let uAxis = (axis + 1) % 3
            let vAxis = (axis + 2) % 3
            let samples = 12
            for iu in 0...samples {
                let fu = Float(iu) / Float(samples) * 2.0 - 1.0
                for iv in 0...samples {
                    let fv = Float(iv) / Float(samples) * 2.0 - 1.0
                    var p = c
                    p[uAxis] += fu * ext[uAxis]
                    p[vAxis] += fv * ext[vAxis]
                    p[axis] = (sign < 0 ? b.min[axis] : b.max[axis])
                    let dirAxis = -sign
                    var t: Float = 0
                    let maxT = b.size[axis]
                    for _ in 0..<24 {
                        let d = SDFEvaluator.eval(ops, p).x
                        if d < 1e-5 {
                            if sign < 0 { best = min(best, p[axis]) }
                            else { best = max(best, p[axis]) }
                            break
                        }
                        t += max(d * 0.9, 1e-4)
                        if t > maxT { break }
                        p[axis] = (sign < 0 ? b.min[axis] : b.max[axis]) + dirAxis * t
                    }
                }
            }
            if best.isFinite {
                if sign < 0 { finalMin[axis] = min(finalMin[axis], best) }
                else { finalMax[axis] = max(finalMax[axis], best) }
            }
        }
        return AABB(min: finalMin, max: finalMax)
    }
}

// MARK: - GPU Flat Instruction Format (must match MetalShaders.swift bit-for-bit!)

public enum SDFOpcode: Int32 {
    case primBox = 0
    case primSphere = 1
    case primCyl = 2
    case primCone = 3
    case primTorus = 4
    case primCapsule = 5
    case primHex = 6
    case profileBegin = 7
    case profileEdge = 8
    case profileEnd = 9

    case opUnion = 10
    case opSub = 11
    case opIntersect = 12
    case primThread = 13

    case modRound = 20
    case modShell = 21
    case modSetMat = 22

    case pushTransform = 30
    case popTransform = 31
    case pushMirror = 32
    case pushRadial = 33
    case pushTwist = 34
    case pushBend = 35
    case pushRepeat = 36
    case pushGuide = 37
    case pushCage = 38
    case popSpace = 39
    case warpData = 40
}

public struct GPUOp: Equatable, Sendable {
    public var opcode: Int32
    public var i0: Int32
    public var i1: Int32
    public var i2: Int32
    public var p0: Vec4
    public var p1: Vec4
    public var p2: Vec4

    public init(
        opcode: SDFOpcode,
        i0: Int32 = 0,
        i1: Int32 = 0,
        i2: Int32 = 0,
        p0: Vec4 = .zero,
        p1: Vec4 = .zero,
        p2: Vec4 = .zero
    ) {
        self.opcode = opcode.rawValue
        self.i0 = i0
        self.i1 = i1
        self.i2 = i2
        self.p0 = p0
        self.p1 = p1
        self.p2 = p2
    }
}

public struct GPUMaterial: Sendable {
    public var colorAndMetallic: Vec4     // rgb = linear color, w = metallic
    public var roughEmitPatScale: Vec4    // x = roughness, y = emission, z = pattern, w = patternScale

    public init(from m: MaterialDef) {
        self.colorAndMetallic = Vec4(m.color.x, m.color.y, m.color.z, m.metallic)
        self.roughEmitPatScale = Vec4(m.roughness, m.emission, Float(m.pattern), m.patternScale)
    }
}

public enum SDFCompiler {
    // Prevent overflow of Metal's fixed interpreter stacks before dispatch.
    static func validateMetal(_ ops: [GPUOp]) throws {
        var p = 0, d = 0
        for op in ops {
            switch op.opcode {
            case 0...6, 9, 13: d += 1
            case 10...12: d -= 1
            case 30, 32...38: p += 1
            case 31, 39: p -= 1
            default: break
            }
            if p > 8 || d > 24 { throw DSLError("Metal stack limit exceeded, simplify nested transforms or booleans") }
        }
    }

    public static func compile(_ node: SDFNode) -> [GPUOp] {
        var ops: [GPUOp] = []
        ops.reserveCapacity(64)
        emit(node, into: &ops)
        return ops
    }

    private static func emit(_ node: SDFNode, into ops: inout [GPUOp]) {
        switch node {
        case let .box(h, r):
            ops.append(GPUOp(opcode: .primBox, p0: Vec4(h.x, h.y, h.z, r)))
        case let .sphere(r):
            ops.append(GPUOp(opcode: .primSphere, p0: Vec4(r, 0, 0, 0)))
        case let .cylinder(r, hh, rd):
            ops.append(GPUOp(opcode: .primCyl, p0: Vec4(r, hh, rd, 0)))
        case let .cone(r0, r1, hh):
            ops.append(GPUOp(opcode: .primCone, p0: Vec4(r0, r1, hh, 0)))
        case let .torus(R, r):
            ops.append(GPUOp(opcode: .primTorus, p0: Vec4(R, r, 0, 0)))
        case let .capsule(a, b, r):
            ops.append(GPUOp(opcode: .primCapsule, p0: Vec4(a.x, a.y, a.z, r), p1: Vec4(b.x, b.y, b.z, 0)))
        case let .loft(profiles, heights):
            let low = heights[0], high = heights[heights.count-1]
            ops.append(GPUOp(opcode: .profileBegin, i0: 2))
            var slope: Float = 0
            for j in 1..<profiles.count {
                let a = profiles[j-1], b = profiles[j]
                let z0 = heights[j-1], z1 = heights[j]
                let interval = Vec4(z0,z1,j == 1 ? 1 : 0,j == profiles.count-1 ? 1 : 0)
                for i in a.indices {
                    let k = (i+1) % a.count
                    let start = Vec4(a[i].x,a[i].y,a[k].x,a[k].y)
                    let end = Vec4(b[i].x,b[i].y,b[k].x,b[k].y)
                    ops.append(GPUOp(opcode: .profileEdge, i0: 2, p0:start, p1:end-start, p2:interval))
                    slope = max(slope,simd_length(b[i]-a[i])/(z1-z0))
                }
            }
            // Conservative step for sloped sidewalls, exact zero set.
            let info = Vec4((high-low)/2, (high+low)/2, 1/sqrt(1+slope*slope), 0)
            ops.append(GPUOp(opcode: .profileEnd, i0: 2, p0:info))
        case let .contours(loops, h):
            ops.append(GPUOp(opcode: .profileBegin))
            for loop in loops {
                for i in loop.indices {
                    let a = loop[i], b = loop[(i+1) % loop.count]
                    ops.append(GPUOp(opcode: .profileEdge, p0: Vec4(a.x,a.y,b.x,b.y)))
                }
            }
            ops.append(GPUOp(opcode: .profileEnd, p0: Vec4(h,0,0,0)))
        case let .profile(points, hh, revolve):
            ops.append(GPUOp(opcode: .profileBegin, i0: revolve ? 1 : 0))
            for i in points.indices {
                let a = points[i], b = points[(i + 1) % points.count]
                // The rotation axis is interior, not a cylindrical boundary.
                if revolve && a.x == 0 && b.x == 0 { continue }
                ops.append(GPUOp(opcode: .profileEdge, p0: Vec4(a.x, a.y, b.x, b.y)))
            }
            ops.append(GPUOp(opcode: .profileEnd, i0: revolve ? 1 : 0, p0: Vec4(hh, 0, 0, 0)))
        case .thread(let screw): ops.append(screw.op)
        case let .hexPrism(r, hh):
            ops.append(GPUOp(opcode: .primHex, p0: Vec4(r, hh, 0, 0)))

        case let .union(a, b, k):
            emit(a, into: &ops)
            emit(b, into: &ops)
            ops.append(GPUOp(opcode: .opUnion, p0: Vec4(k, 0, 0, 0)))
        case let .subtract(a, b, k):
            emit(a, into: &ops)
            emit(b, into: &ops)
            ops.append(GPUOp(opcode: .opSub, p0: Vec4(k, 0, 0, 0)))
        case let .intersect(a, b, k):
            emit(a, into: &ops)
            emit(b, into: &ops)
            ops.append(GPUOp(opcode: .opIntersect, p0: Vec4(k, 0, 0, 0)))

        case let .round(n, r):
            emit(n, into: &ops)
            ops.append(GPUOp(opcode: .modRound, p0: Vec4(r, 0, 0, 0)))
        case let .shell(n, t):
            emit(n, into: &ops)
            ops.append(GPUOp(opcode: .modShell, p0: Vec4(t, 0, 0, 0)))
        case let .material(n, matIdx):
            emit(n, into: &ops)
            ops.append(GPUOp(opcode: .modSetMat, i0: matIdx))

        case let .transform(n, _, inv, uniformScale):
            let row0 = Vec4(inv.columns.0.x, inv.columns.1.x, inv.columns.2.x, inv.columns.3.x)
            let row1 = Vec4(inv.columns.0.y, inv.columns.1.y, inv.columns.2.y, inv.columns.3.y)
            let row2 = Vec4(inv.columns.0.z, inv.columns.1.z, inv.columns.2.z, inv.columns.3.z)
            ops.append(GPUOp(opcode: .pushTransform, p0: row0, p1: row1, p2: row2))
            emit(n, into: &ops)
            ops.append(GPUOp(opcode: .popTransform, p0: Vec4(uniformScale, 0, 0, 0)))

        case let .mirror(n, mask):
            ops.append(GPUOp(opcode: .pushMirror, i0: mask))
            emit(n, into: &ops)
            ops.append(GPUOp(opcode: .popSpace, p0: Vec4(1.0, 0, 0, 0)))

        case let .radial(n, count):
            ops.append(GPUOp(opcode: .pushRadial, p0: Vec4(Float(max(count, 1)), 0, 0, 0)))
            emit(n, into: &ops)
            ops.append(GPUOp(opcode: .popSpace, p0: Vec4(1.0, 0, 0, 0)))

        case let .warp(n,w):
            ops.append(contentsOf:w.ops)
            emit(n, into:&ops)
            ops.append(GPUOp(opcode:.popSpace,p0:Vec4(w.stepScale,0,0,0)))
        case let .twist(n, amount):
            ops.append(GPUOp(opcode: .pushTwist, p0: Vec4(amount, 0, 0, 0)))
            emit(n, into: &ops)
            ops.append(GPUOp(opcode: .popSpace, p0: Vec4(0.65, 0, 0, 0)))

        case let .bend(n, amount):
            ops.append(GPUOp(opcode: .pushBend, p0: Vec4(amount, 0, 0, 0)))
            emit(n, into: &ops)
            ops.append(GPUOp(opcode: .popSpace, p0: Vec4(0.65, 0, 0, 0)))

        case let .repeatLinear(n, step, count):
            ops.append(GPUOp(opcode: .pushRepeat, p0: Vec4(step.x, step.y, step.z, 0), p1: Vec4(count.x, count.y, count.z, 0)))
            emit(n, into: &ops)
            ops.append(GPUOp(opcode: .popSpace, p0: Vec4(0.85, 0, 0, 0)))
        }
    }
}

// MARK: - CPU Exact Reference Evaluator (matches GPU Metal shader identically)

public enum SDFEvaluator {
    @inline(__always)
    public static func eval(_ ops: [GPUOp], _ worldP: Vec3) -> Vec2 {
        // Keep interpreter scratch storage on the stack, not on the heap per sample.
        withUnsafeTemporaryAllocation(of: Vec3.self, capacity: max(32, ops.count)) { pStack in
            withUnsafeTemporaryAllocation(of: Vec2.self, capacity: max(64, ops.count)) { dStack in
                evaluate(ops, worldP, pStack, dStack)
            }
        }
    }

    private static func evaluate(_ ops: [GPUOp], _ worldP: Vec3,
                                 _ pStack: UnsafeMutableBufferPointer<Vec3>,
                                 _ dStack: UnsafeMutableBufferPointer<Vec2>) -> Vec2 {
        var uv = Vec2.zero, minD2 = Float.infinity, inside = false
        var pTop = 0, dTop = 0
        var p = worldP
        @inline(__always) func pushP(_ np: Vec3) {
            pStack[pTop] = p
            pTop += 1
            p = np
        }
        @inline(__always) func popP() {
            pTop -= 1
            p = pStack[pTop]
        }

        for index in ops.indices {
            let op = ops[index]
            switch op.opcode {
            case 0: // Box
                let b = Vec3(op.p0.x, op.p0.y, op.p0.z)
                let q = simd_abs(p) - b
                let d = simd_length(simd_max(q, Vec3.zero)) + min(max(q.x, max(q.y, q.z)), 0) - op.p0.w
                dStack[dTop] = Vec2(d, 0); dTop += 1
            case 1: // Sphere
                let d = simd_length(p) - op.p0.x
                dStack[dTop] = Vec2(d, 0); dTop += 1
            case 2: // Cylinder (Z-up)
                let dxy = hypot(p.x, p.y) - op.p0.x
                let dz = abs(p.z) - op.p0.y
                let d = hypot(max(dxy, 0), max(dz, 0)) + min(max(dxy, dz), 0) - op.p0.z
                dStack[dTop] = Vec2(d, 0); dTop += 1
            case 3: // Capped Cone (Z-up)
                let r1 = op.p0.x, r2 = op.p0.y, h = op.p0.z
                let q = Vec2(hypot(p.x, p.y), p.z)
                let k1 = Vec2(r2, h)
                let k2 = Vec2(r2 - r1, 2.0 * h)
                let ca = Vec2(q.x - min(q.x, q.y < 0 ? r1 : r2), abs(q.y) - h)
                let dotK2 = simd_dot(k2, k2)
                let t = clamp(simd_dot(k1 - q, k2) / max(dotK2, 1e-8), 0.0, 1.0)
                let cb = q - k1 + k2 * t
                let s: Float = (cb.x < 0 && ca.y < 0) ? -1.0 : 1.0
                let d = s * sqrt(min(simd_dot(ca, ca), simd_dot(cb, cb)))
                dStack[dTop] = Vec2(d, 0); dTop += 1
            case 4: // Torus (XY ring, Z normal)
                let q = Vec2(hypot(p.x, p.y) - op.p0.x, p.z)
                let d = simd_length(q) - op.p0.y
                dStack[dTop] = Vec2(d, 0); dTop += 1
            case 5: // Capsule
                let a = Vec3(op.p0.x, op.p0.y, op.p0.z)
                let b = Vec3(op.p1.x, op.p1.y, op.p1.z)
                let pa = p - a, ba = b - a
                let h = clamp(simd_dot(pa, ba) / max(simd_dot(ba, ba), 1e-8), 0.0, 1.0)
                let d = simd_length(pa - ba * h) - op.p0.w
                dStack[dTop] = Vec2(d, 0); dTop += 1
            case 13: // Single-start screw thread
                let phase = p.z/op.p0.z - atan2(p.y,p.x)*op.p1.x
                let dr = hypot(p.x,p.y)-op.p0.x
                let flank = (dr+op.p0.w*ScrewThread.drop(phase))*op.p1.y
                let radial = max(dr,min(dr+op.p0.w,flank))
                dStack[dTop] = Vec2(max(radial,abs(p.z)-op.p0.y),0)
                dTop += 1
            case 6: // Hex prism (Z-up)
                let k = Vec3(-0.866025404, 0.5, 0.577350269)
                var q = simd_abs(p)
                let dot2 = 2.0 * min(k.x * q.x + k.y * q.y, 0.0)
                q.x -= dot2 * k.x
                q.y -= dot2 * k.y
                let d1 = simd_length(Vec2(q.x - clamp(q.x, -k.z * op.p0.x, k.z * op.p0.x), q.y - op.p0.x)) * (q.y - op.p0.x < 0 ? -1.0 : 1.0)
                let d2 = q.z - op.p0.y
                let d = min(max(d1, d2), 0.0) + hypot(max(d1, 0), max(d2, 0))
                dStack[dTop] = Vec2(d, 0); dTop += 1

            case 7:
                uv = op.i0 == 1 ? Vec2(hypot(p.x, p.y), p.z) : Vec2(p.x, p.y)
                minD2 = .infinity
                inside = false
            case 8:
                var edge = op.p0
                if op.i0 == 2 {
                    let interval = op.p2
                    if (interval.z == 0 && p.z < interval.x) || (interval.w == 0 && p.z >= interval.y) { continue }
                    edge += op.p1 * clamp((p.z-interval.x)/(interval.y-interval.x),0,1)
                }
                let a = Vec2(edge.x, edge.y), b = Vec2(edge.z, edge.w)
                let e = b - a, q = uv - a
                let delta = q - e * min(1, max(0, simd_dot(q,e) / simd_dot(e,e)))
                minD2 = min(minD2, simd_dot(delta,delta))
                if (a.y > uv.y) != (b.y > uv.y) && q.x < e.x * q.y / e.y { inside.toggle() }
            case 9:
                let d = (inside ? -1 : 1) * sqrt(minD2)
                let z = abs(p.z-op.p0.y) - op.p0.x
                let side = op.i0 == 2 ? d*op.p0.z : d
                let dist = op.i0 == 1 ? d : min(max(side,z),0) + hypot(max(side,0), max(z,0))
                dStack[dTop] = Vec2(dist,0); dTop += 1
            case 10: // Union
                let b = dStack[dTop - 1]; let a = dStack[dTop - 2]; dTop -= 1
                let k = op.p0.x
                if k <= 1e-6 {
                    dStack[dTop - 1] = a.x <= b.x ? a : b
                } else {
                    let h = max(k - abs(a.x - b.x), 0.0) / k
                    let d = min(a.x, b.x) - h * h * k * 0.25
                    dStack[dTop - 1] = Vec2(d, a.x <= b.x ? a.y : b.y)
                }
            case 11: // Subtract (a - b)
                let b = dStack[dTop - 1]; let a = dStack[dTop - 2]; dTop -= 1
                let k = op.p0.x
                if k <= 1e-6 {
                    let d = max(a.x, -b.x)
                    dStack[dTop - 1] = Vec2(d, a.y)
                } else {
                    let h = max(k - abs(-b.x - a.x), 0.0) / k
                    let d = max(a.x, -b.x) + h * h * k * 0.25
                    dStack[dTop - 1] = Vec2(d, a.y)
                }
            case 12: // Intersect
                let b = dStack[dTop - 1]; let a = dStack[dTop - 2]; dTop -= 1
                let k = op.p0.x
                if k <= 1e-6 {
                    dStack[dTop - 1] = a.x >= b.x ? a : b
                } else {
                    let h = max(k - abs(a.x - b.x), 0.0) / k
                    let d = max(a.x, b.x) + h * h * k * 0.25
                    dStack[dTop - 1] = Vec2(d, a.x >= b.x ? a.y : b.y)
                }

            case 20: // Round
                dStack[dTop - 1].x -= op.p0.x
            case 21: // Shell
                dStack[dTop - 1].x = abs(dStack[dTop - 1].x) - op.p0.x * 0.5
            case 22: // SetMat
                dStack[dTop - 1].y = Float(op.i0)

            case 30: // PushTransform
                let np = Vec3(
                    op.p0.x * p.x + op.p0.y * p.y + op.p0.z * p.z + op.p0.w,
                    op.p1.x * p.x + op.p1.y * p.y + op.p1.z * p.z + op.p1.w,
                    op.p2.x * p.x + op.p2.y * p.y + op.p2.z * p.z + op.p2.w
                )
                pushP(np)
            case 31: // PopTransform
                popP()
                dStack[dTop - 1].x *= op.p0.x
            case 32: // PushMirror
                var np = p
                if (op.i0 & 1) != 0 { np.x = abs(np.x) }
                if (op.i0 & 2) != 0 { np.y = abs(np.y) }
                if (op.i0 & 4) != 0 { np.z = abs(np.z) }
                pushP(np)
            case 33: // PushRadial
                let n = max(op.p0.x, 1.0)
                let an = 2.0 * Float.pi / n
                let angle = atan2(p.y, p.x)
                let sector = round(angle / an) * an
                let c = cos(-sector), s = sin(-sector)
                let np = Vec3(c * p.x - s * p.y, s * p.x + c * p.y, p.z)
                pushP(np)
            case 34: // PushTwist
                let k = op.p0.x
                let c = cos(k * p.z), s = sin(k * p.z)
                let np = Vec3(c * p.x - s * p.y, s * p.x + c * p.y, p.z)
                pushP(np)
            case 35: // PushBend
                let k = op.p0.x
                let c = cos(k * p.x), s = sin(k * p.x)
                let np = Vec3(c * p.x - s * p.z, p.y, s * p.x + c * p.z)
                pushP(np)
            case 36: // PushRepeat (exact for both odd & even counts)
                let step = Vec3(op.p0.x, op.p0.y, op.p0.z)
                let cnt = Vec3(op.p1.x, op.p1.y, op.p1.z)
                var np = p
                if step.x > 1e-6 && cnt.x > 1 {
                    let halfSpan = (cnt.x - 1) * 0.5
                    let id = clamp(round(p.x / step.x + halfSpan), 0, cnt.x - 1) - halfSpan
                    np.x = p.x - step.x * id
                }
                if step.y > 1e-6 && cnt.y > 1 {
                    let halfSpan = (cnt.y - 1) * 0.5
                    let id = clamp(round(p.y / step.y + halfSpan), 0, cnt.y - 1) - halfSpan
                    np.y = p.y - step.y * id
                }
                if step.z > 1e-6 && cnt.z > 1 {
                    let halfSpan = (cnt.z - 1) * 0.5
                    let id = clamp(round(p.z / step.z + halfSpan), 0, cnt.z - 1) - halfSpan
                    np.z = p.z - step.z * id
                }
                pushP(np)
            case 37: pushP(Warp.unguide(p,ops,index))
            case 38: pushP(Warp.uncage(p,ops,index))
            case 40: break // inline control point
            case 39: // PopSpace
                popP()
                dStack[dTop - 1].x *= op.p0.x
            default:
                break
            }
        }
        return dTop > 0 ? dStack[dTop - 1] : Vec2(1e6, 0)
    }

    @inline(__always)
    public static func gradient(_ ops: [GPUOp], _ p: Vec3, eps: Float = 2e-4) -> Vec3 {
        let e = Vec2(eps, -eps)
        let d1 = eval(ops, p + Vec3(e.x, e.y, e.y)).x
        let d2 = eval(ops, p + Vec3(e.y, e.y, e.x)).x
        let d3 = eval(ops, p + Vec3(e.y, e.x, e.y)).x
        let d4 = eval(ops, p + Vec3(e.x, e.x, e.x)).x
        let g = Vec3(e.x, e.y, e.y) * d1 + Vec3(e.y, e.y, e.x) * d2 + Vec3(e.y, e.x, e.y) * d3 + Vec3(e.x, e.x, e.x) * d4
        let len = simd_length(g)
        return len > 1e-8 ? g / len : Vec3(0, 0, 1)
    }
}
