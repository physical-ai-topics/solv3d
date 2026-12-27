import Foundation

#if canImport(simd) && !PORTABLE
    import simd
#endif

/// Fit an anatomical template to selected neutral-pose parts. Bone frames
/// use parallel world axes in the bind pose, with translation-only inverses.
struct AutoRig: Sendable {
    struct Bone: Sendable, Equatable {
        let name: String
        let parent: Int?
        let head, tip: Vec3
    }
    struct Binding {
        var joints = SIMD4<UInt16>.zero
        var weights = Vec4.zero
    }
    let kind: String
    private(set) var motion: String
    let parts: Set<String>
    let bounds: AABB
    let phase, travel: Float
    var bones = [Bone]()
    var offsets = [Vec3]()
    var angles = [Vec3]()
    init(kind: String, parts: Set<String>, bounds: AABB, motion: String, phase: Float, travel: Float) throws {
        self.kind = kind
        self.parts = parts
        self.bounds = bounds
        self.motion = motion
        self.phase = phase
        self.travel = travel
        let human = kind == "human"
        let bird = kind == "bird"
        let allowed = ["rest", "idle", "jump", "walk", "run"] + (bird ? ["flap"] : (human ? ["wave"] : []))
        guard
            ((human || bird || kind == "quadruped") && allowed.contains(motion))
                || (kind == "custom" && motion == "rest" && travel == 0),
            bounds.size.min() > 0, bounds.size.max().isFinite, abs(phase) <= 10000,
            abs(travel) <= 10000
        else {
            throw DSLError(
                "expected human, bird, quadruped or custom rig with a compatible motion and nonempty parts")
        }
        if kind == "custom" { return }
        func point(_ x: Float, _ y: Float, _ z: Float) -> Vec3 {
            bounds.min + bounds.size * Vec3(x + 0.5, y + 0.5, z)
        }
        let c = phase * 2 * Float.pi
        let moving = motion == "walk" || motion == "run"
        let bounce = motion == "jump" ? max(0, sin(phase * .pi)) : 0
        let h = bounds.size.z
        var delta = Vec3(0, 0, h * bounce * 0.28)
        if moving {
            delta += (human ? Vec3(0, -1, 0) : Vec3(1, 0, 0)) * travel * phase
            delta.z -= h * (0.027 + 0.009 * cos(2 * c))
        }
        if motion == "idle" { delta.z = h * 0.004 * sin(c) }
        @discardableResult func bone(_ id: String, _ parent: Int?, _ a: Vec3, _ b: Vec3, _ rot: Vec3 = .zero)
            -> Int
        {
            let local = a - (parent.map { bones[$0].head } ?? .zero)
            offsets.append(parent == nil ? local + delta : local)
            bones.append(Bone(name: id, parent: parent, head: a, tip: b))
            angles.append(rot)
            return bones.count - 1
        }
        func leg(
            _ label: String, _ parent: Int, _ hip: Vec3, _ knee: Vec3, _ ankle: Vec3, _ foot: Vec3,
            _ phaseShift: Float, _ bend: Float
        ) {
            var a: Float = 0
            var b: Float = 0
            if moving {
                // Piecewise stance and return. Solve a two-link chain for
                // the moving foot in the sagittal plane.
                let u = phase + phaseShift - floor(phase + phaseShift)
                let swing = max(0, (u - 0.5) * 2)
                let stride = travel == 0 ? h * (motion == "run" ? 0.49 : 0.32) : travel
                let forward = stride * (0.25 - u + swing * swing * (3 - 2 * swing))
                let lift = h * sin(swing * .pi) * (motion == "run" ? 0.12 : 0.055)
                let l1 = hip.z - knee.z
                let l2 = knee.z - ankle.z
                let down = l1 + l2 + delta.z - lift
                let d = max(0.000001, hypot(down, forward))
                let theta = atan2(forward, down)
                let f = acos(clamp((l1 * l1 + d * d - l2 * l2) / (2 * l1 * d), -1, 1))
                let g = acos(clamp((l2 * l2 + d * d - l1 * l1) / (2 * l2 * d), -1, 1))
                a = -(theta + bend * f) * 180 / .pi
                b = bend * (f + g) * 180 / .pi
            }
            if bird && motion == "flap" {
                a = 83 + 5 * sin(c - 0.3)
                b = -24
            }
            func r(_ t: Float) -> Vec3 { human ? Vec3(t, 0, 0) : Vec3(0, t, 0) }
            let upper = bone(label + "_thigh", parent, hip, knee, r(a))
            let lower = bone(label + "_shin", upper, knee, ankle, r(b))
            bone(label + "_foot", lower, ankle, foot, r(-a - b))
        }
        if human {
            let pelvis = bone("hips", nil, point(0, 0, 0.51), point(0, 0, 0.60))
            let chest = bone("spine", pelvis, point(0, 0, 0.60), point(0, 0, 0.84))
            bone("head", chest, point(0, 0, 0.84), point(0, 0, 1), Vec3(0, 0, motion == "idle" ? sin(c) * 9 : 0))
            for sign: Float in [-1, 1] {
                let side = sign < 0 ? "right" : "left"
                let x = sign * 0.065
                leg(
                    side, pelvis, point(x, 0, 0.51), point(x, 0, 0.28), point(x, 0, 0.055), point(x, -0.42, 0.035),
                    sign < 0 ? 0 : 0.5, 1)
                var shoulder: Float = 0
                var elbow: Float = 0
                var roll: Float = 0
                if moving {
                    shoulder = sign * 80
                    roll = -sign * cos(c) * (motion == "run" ? 40 : 24)
                    elbow = sign * 8
                } else if motion == "wave" {
                    shoulder = sign * (sign < 0 ? -22 : 79)
                    elbow = sign < 0 ? 63 + 24 * sin(c * 2) : 0
                } else if motion == "jump" {
                    shoulder = -sign * bounce * 55
                }
                let upper = bone(
                    side + "_arm", chest, point(sign * 0.115, 0, 0.789), point(sign * 0.28, 0, 0.789),
                    Vec3(roll, shoulder, 0))
                let lower = bone(
                    side + "_forearm", upper, point(sign * 0.28, 0, 0.789), point(sign * 0.427, 0, 0.789),
                    Vec3(0, elbow, 0))
                bone(side + "_hand", lower, point(sign * 0.427, 0, 0.789), point(sign * 0.5, 0, 0.789))
            }
        } else {
            let root = bone("body", nil, point(-0.22, 0, 0.59), point(0.21, 0, 0.63))
            let neck = bone("neck", root, point(0.21, 0, 0.63), point(0.30, 0, 0.83))
            bone(
                "head", neck, point(0.30, 0, 0.83), point(0.48, 0, 0.86),
                Vec3(0, motion == "idle" ? 10 * sin(c) : 0, 0))
            let tail = bone(
                "tail", root, point(-0.22, 0, 0.59), point(-0.36, 0, 0.68),
                Vec3(0, 0, motion == "rest" ? 0 : 16 * sin(c)))
            bone(
                "tail_end", tail, point(-0.36, 0, 0.68), point(-0.5, 0, 0.75),
                Vec3(0, 0, motion == "rest" ? 0 : 19 * sin(c - 0.8)))
            for sign: Float in [-1, 1] {
                let side = sign < 0 ? "right" : "left"
                let y = sign * (bird ? 0.055 : 0.245)
                let start: Float = sign < 0 ? 0 : 0.5
                if bird {
                    let flap: Float = motion == "flap" ? 48 * sin(c) : 0
                    let wing = bone(
                        side + "_wing", root, point(0, sign * 0.078, 0.62), point(0, sign * 0.27, 0.62),
                        Vec3(sign * flap, 0, 0))
                    bone(
                        side + "_tip", wing, point(0, sign * 0.27, 0.62), point(0, sign * 0.5, 0.62),
                        Vec3(motion == "flap" ? sign * 29 * sin(c - 1.1) : 0, 0, 0))
                }
                for front in (bird ? [false] : [false, true]) {
                    let x: Float = bird ? 0 : (front ? 0.19 : -0.19)
                    leg(
                        side + (front ? "_front" : "_rear"), root, point(x, y, 0.5), point(x, y, 0.27),
                        point(x, y, 0.055), point(x + 0.06, y, 0.04), start + (front ? 0.5 : 0), front ? -1 : 1)
                }
            }
        }
    }

    mutating func addBone(_ id: String, parent: String?, head: Vec3, tip: Vec3) throws {
        let index = bones.firstIndex { $0.name == parent }
        guard !id.isEmpty, !id.contains("\0"), bones.count < 256,
            !bones.contains(where: { $0.name == id }),
            bones.isEmpty ? parent == nil : index != nil,
            simd_length(head) < 1e6, simd_length(tip) < 1e6, simd_length(tip - head) > 1e-8
        else {
            throw DSLError(
                "use a unique bone name, a previously defined parent after the root, and distinct endpoints")
        }
        offsets.append(head - (index.map { bones[$0].head } ?? .zero))
        bones.append(Bone(name: id, parent: index, head: head, tip: tip))
        angles.append(.zero)
    }

    // Replace the template motion while retaining extra bones and additive poses.
    func performing(_ name: String) throws -> AutoRig {
        if name == motion { return self }
        func template(_ move: String) throws -> AutoRig {
            try AutoRig(kind: kind, parts: parts, bounds: bounds, motion: move, phase: phase, travel: travel)
        }
        let previous = try template(motion)
        let next = try template(name)
        var result = self
        result.motion = name
        for i in next.bones.indices {
            result.offsets[i] = next.offsets[i]
            result.angles[i] = next.angles[i] + (angles[i] - previous.angles[i])
        }
        return result
    }

    func locals() -> [simd_float4x4] {
        bones.indices.map { i in
            let a = angles[i]
            let rotation = Mat4Util.rotX(a.x) * Mat4Util.rotZ(a.z) * Mat4Util.rotY(a.y)
            return Mat4Util.translation(offsets[i]) * rotation
        }
    }
    func bind(_ p: Vec3) -> Binding {
        var distances = Vec4(repeating: Float.infinity)
        var result = Binding()
        for (index, b) in bones.enumerated() {
            let v = b.tip - b.head
            let t = clamp(simd_dot(p - b.head, v) / max(1e-16, simd_dot(v, v)), 0, 1)
            let diff = p - (b.head + v * t)
            let d = simd_dot(diff, diff)
            if d >= distances.w { continue }
            var j = 3
            while j > 0 && d < distances[j - 1] {
                distances[j] = distances[j - 1]
                result.joints[j] = result.joints[j - 1]
                j -= 1
            }
            distances[j] = d
            result.joints[j] = UInt16(index)
        }
        let width = max(1e-9, bounds.size.z * (kind == "human" ? 0.035 : 0.072))
        for i in 0..<4 {
            result.weights[i] = exp(-(distances[i] - distances[0]) / (width * width))
        }
        for i in 0..<4 where result.weights[i] < 0.00001 {
            result.weights[i] = 0
            result.joints[i] = 0
        }
        result.weights /= result.weights.sum()
        return result
    }
    func deform(_ input: ExtractedMesh) -> ExtractedMesh {
        guard parts.contains(input.name) else { return input }
        var world = locals()
        for i in bones.indices {
            if let parent = bones[i].parent { world[i] = world[parent] * world[i] }
        }
        let skin = bones.indices.map { world[$0] * Mat4Util.translation(-bones[$0].head) }
        var mesh = input
        for i in input.positions.indices {
            let p = input.positions[i]
            let n = input.normals[i]
            let b = bind(p)
            var v = Vec4.zero
            var normal = Vec4.zero
            for k in 0..<4 {
                let m = skin[Int(b.joints[k])]
                v += (m * Vec4(p, 1)) * b.weights[k]
                normal += (m * Vec4(n, 0)) * b.weights[k]
            }
            mesh.positions[i] = Vec3(v.x, v.y, v.z)
            mesh.normals[i] = unit(Vec3(normal.x, normal.y, normal.z))
        }
        return mesh
    }
}
