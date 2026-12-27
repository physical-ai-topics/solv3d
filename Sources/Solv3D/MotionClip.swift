import Foundation

#if canImport(simd) && !PORTABLE
    import simd
#endif

/// Mesh vertices are converted from Z-up to glTF Y-up on export. Change both
/// the basis and the coordinates of the object transform to match them.
private func yUp(_ v: Vec3) -> Vec3 { Vec3(v.x, v.z, -v.y) }

private struct Pose {
    let t: Vec3
    var r: Vec4
    var s: Float = 1

    static func quaternion(_ x: Vec3, _ y: Vec3, _ z: Vec3) -> Vec4 {
        // Use the largest diagonal near a half turn, where the trace is unstable.
        let sum = x.x + y.y + z.z
        let q: Vec4
        if sum > 0 {
            q = Vec4(y.z - z.y, z.x - x.z, x.y - y.x, 1 + sum)
        } else if x.x >= y.y && x.x >= z.z {
            q = Vec4(1 + x.x - y.y - z.z, x.y + y.x, x.z + z.x, y.z - z.y)
        } else if y.y >= z.z {
            q = Vec4(x.y + y.x, 1 + y.y - x.x - z.z, y.z + z.y, z.x - x.z)
        } else {
            q = Vec4(x.z + z.x, y.z + z.y, 1 + z.z - x.x - y.y, x.y - y.x)
        }
        return q / sqrt((q * q).sum())
    }

    static func object(_ m: simd_float4x4, scale: Float) throws -> Pose {
        func project(_ v: Vec4) -> Vec3 { Vec3(v.x, v.z, -v.y) }
        let (a, b, c, d) = m.columns
        guard scale.isFinite, scale > 0 else { throw DSLError("invalid object scale") }
        let q = quaternion(project(a) / scale, project(c) / scale, -project(b) / scale)
        return Pose(t: project(d), r: q, s: scale)
    }

    static func camera(_ scene: EvaluatedScene) throws -> Pose? {
        guard let eye = scene.camera.eye else { return nil }
        let backward = eye - (scene.camera.look ?? scene.sceneAABB.center)
        guard simd_length(backward) > 0 else { throw DSLError("camera position equals its target") }
        let z = unit(backward)
        let x = unit(simd_cross(Vec3(0, 0, 1), z), fallback: Vec3(1, 0, 0))
        let y = simd_cross(z, x)
        return Pose(t: yUp(eye), r: quaternion(yUp(x), yUp(y), yUp(z)))
    }
}

struct MotionClip {
    let name: String
    let fps: Int
    private(set) var scene: EvaluatedScene?
    private(set) var local: [PartObj] = []
    private var shapes: [[GPUOp]] = []
    private var tracks: [[Pose]] = []
    private var camera: [Pose] = []
    private var jointTracks = [[[Pose]]]()
    let motions: [String]
    private let fbx: Bool
    private var takes = [[AutoRig]]()

    mutating func sample(_ frame: EvaluatedScene) throws {
        let parts = frame.visibleParts
        let first = scene == nil
        if let reference = scene {
            guard parts.count == local.count, reference.materials == frame.materials,
                reference.lights == frame.lights, frame.camera.fov == reference.camera.fov,
                (frame.camera.eye != nil) == (reference.camera.eye != nil)
            else {
                throw DSLError("GLB clips need constant materials, lighting, camera FOV and part count")
            }
        } else {
            scene = frame
            tracks = Array(repeating: [], count: parts.count)
        }
        let rig = frame.renderSettings.rig
        guard scene?.renderSettings.rig?.bones == rig?.bones, scene?.renderSettings.rig?.parts == rig?.parts else {
            throw DSLError("keep the same rig parts and neutral geometry across poses")
        }
        if fbx && (rig?.parts.count != parts.count || frame.camera != scene?.camera) {
            throw DSLError("animated FBX requires all parts bound to one rig and a fixed camera")
        }
        if let rig {
            let names = motions.isEmpty ? [rig.motion] : motions
            if first {
                if fbx {
                    takes = Array(repeating: [], count: names.count)
                } else {
                    jointTracks = Array(
                        repeating: Array(repeating: [], count: rig.bones.count), count: names.count)
                }
            }
            for (j, name) in names.enumerated() {
                let pose = try rig.performing(name)
                if fbx {
                    takes[j].append(pose)
                    continue
                }
                for (i, m) in pose.locals().enumerated() {
                    jointTracks[j][i].append(try Pose.object(m, scale: 1))
                }
            }
        } else if !motions.isEmpty {
            throw DSLError("--motions requires a template rig")
        }
        for (i, part) in parts.enumerated() {
            var node = part.node
            var matrix = Mat4Util.identity
            var scale: Float = 1
            strip: while rig?.parts.contains(part.name) != true {
                switch node {
                case .material(let child, _): node = child
                case .transform(let child, let m, _, let factor):
                    scale *= factor
                    matrix = matrix * m
                    node = child
                default: break strip
                }
            }
            let ops = SDFCompiler.compile(node)
            if first {
                shapes.append(ops)
                local.append(
                    PartObj(
                        name: part.name, node: node, aabb: node.exactAABB(), isHelper: false,
                        materialIndex: part.materialIndex, warnings: []))
            } else if local[i].name != part.name || local[i].materialIndex != part.materialIndex
                || shapes[i] != ops
            {
                throw DSLError(
                    "part '\(part.name)' changes geometry. Animate transforms after all booleans, or export MP4")
            }
            tracks[i].append(try Pose.object(matrix, scale: scale))
        }
        if let pose = try Pose.camera(frame) { camera.append(pose) }
    }

    init(name: String, fps: Int, motions: [String] = [], fbx: Bool = false) {
        self.fbx = fbx
        self.motions = motions
        self.name = name
        self.fps = fps
    }

    func write(_ path: String, engine: MetalEngine?) throws {
        guard let scene else { throw DSLError("empty animation") }
        let meshes = try local.map { part in
            let mesh = try MeshExporter.extractMesh(part: part, metal: engine, resolution: 72)
            guard !mesh.indices.isEmpty else { throw DSLError("empty part: \(part.name)") }
            return try mesh.mapped(scene.materials[Int(part.materialIndex)].surface)
        }
        let url = URL(fileURLWithPath: path)
        let data =
            try fbx
            ? BinaryFBX.encode(meshes, scene, takes: takes, fps: fps)
            : MeshExporter.encodeGLB(
                meshes: meshes, materials: scene.materials,
                jsonOnly: url.pathExtension.lowercased() == "gltf", stage: scene, motion: self)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Append the authored camera and lights for stills as well as animations.
    static func appendStage(
        _ stage: EvaluatedScene, clip: MotionClip?, nodes: inout [[String: Any]],
        data: inout Data, views: inout [[String: Any]], accessors: inout [[String: Any]],
        extensions: inout Set<String>
    ) throws -> [String: Any] {
        var extra: [String: Any] = [:]
        var tracks = clip?.tracks ?? []
        if let rig = stage.renderSettings.rig {
            let base = nodes.count
            let start = data.count
            var matrices = [Float]()
            let local = rig.locals()
            for (i, bone) in rig.bones.enumerated() {
                let t = -yUp(bone.head)
                matrices += [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, t.x, t.y, t.z, 1]
                let pose = try Pose.object(local[i], scale: 1)
                var node: [String: Any] = [
                    "name": bone.name, "translation": [pose.t.x, pose.t.y, pose.t.z],
                    "rotation": [pose.r.x, pose.r.y, pose.r.z, pose.r.w],
                ]
                let children = rig.bones.indices.filter { rig.bones[$0].parent == i }.map { base + $0 }
                if !children.isEmpty { node["children"] = children }
                nodes.append(node)
            }
            matrices.withUnsafeBytes { data.append(contentsOf: $0) }
            let joints = Array(base..<nodes.count)
            let skin: [String: Any] = [
                "name": rig.kind, "joints": joints, "skeleton": base, "inverseBindMatrices": accessors.count,
            ]
            extra["skins"] = [skin]
            accessors.append([
                "bufferView": views.count, "type": "MAT4", "componentType": 5126, "count": joints.count,
            ])
            views.append(["buffer": 0, "byteOffset": start, "byteLength": data.count - start])
            if let clip { tracks += clip.jointTracks[0] }
        }
        if let eye = try Pose.camera(stage) {
            let perspective: [String: Float] = ["yfov": stage.camera.fov * .pi / 180, "znear": 0.0001]
            extra["cameras"] = [["type": "perspective", "perspective": perspective] as [String: Any]]
            let i = nodes.count
            nodes.append(["name": "Camera", "camera": 0])
            if let clip {
                tracks.append(clip.camera)
            } else {
                nodes[i]["translation"] = [eye.t.x, eye.t.y, eye.t.z]
                nodes[i]["rotation"] = [eye.r.x, eye.r.y, eye.r.z, eye.r.w]
            }
        }
        if !stage.lights.isEmpty {
            let ext = "KHR_lights_punctual"
            extensions.insert(ext)
            var lights = [[String: Any]]()
            for lamp in stage.lights {
                let p = yUp(lamp.pos)
                let scale = max(1, lamp.color.max())
                let c = lamp.color / scale
                nodes.append(["translation": [p.x, p.y, p.z], "extensions": [ext: ["light": lights.count]]])
                lights.append(["type": "point", "intensity": lamp.power * scale, "color": [c.x, c.y, c.z]])
            }
            extra["extensions"] = [ext: ["lights": lights]]
        }
        guard let clip, let count = tracks.first?.count, count > 1 else { return extra }
        func floats(_ array: [Float], _ type: String) -> Int {
            let start = data.count
            array.withUnsafeBytes { data.append(contentsOf: $0) }
            var accessor: [String: Any] = [
                "bufferView": views.count, "componentType": 5126, "type": type, "count": count,
            ]
            if type == "SCALAR" {
                accessor["min"] = [array[0]]
                accessor["max"] = [array[count - 1]]
            }
            views.append(["buffer": 0, "byteOffset": start, "byteLength": data.count - start])
            accessors.append(accessor)
            return accessors.count - 1
        }
        let times = floats((0..<count).map { Float($0) / Float(clip.fps) }, "SCALAR")
        let names = clip.motions.isEmpty ? [stage.renderSettings.rig?.motion ?? clip.name] : clip.motions
        var animations = [[String: Any]]()
        for (j, name) in names.enumerated() {
            if j > 0 {
                let start = clip.tracks.count
                tracks.replaceSubrange(start..<(start + clip.jointTracks[j].count), with: clip.jointTracks[j])
            }
            var channels = [[String: Any]]()
            var samplers = [[String: Any]]()
            for (i, track) in tracks.enumerated() {
                if nodes[i]["skin"] != nil { continue }
                guard track.count == count else { throw DSLError("incomplete animation track") }
                func channel(_ path: String, _ values: [[Float]]) {
                    if j == 0 { nodes[i][path] = values[0] }
                    let initial = nodes[i][path] as? [Float]
                    // Include constant joint keys in each action, so that players
                    // switching actions cannot retain the previous joint pose.
                    let joint = i - clip.tracks.count
                    let reset = names.count > 1 && clip.jointTracks[0].indices.contains(joint) && path != "scale"
                    guard reset || values.contains(where: { $0 != initial }) else { return }
                    let output = floats(values.flatMap { $0 }, path == "rotation" ? "VEC4" : "VEC3")
                    channels.append([
                        "sampler": samplers.count, "target": ["node": i, "path": path] as [String: Any],
                    ])
                    samplers.append(["input": times, "output": output, "interpolation": "LINEAR"])
                }
                channel("translation", track.map { [$0.t.x, $0.t.y, $0.t.z] })
                var prev = track[0].r
                channel(
                    "rotation",
                    track.map { pose in
                        let q = (prev * pose.r).sum() < 0 ? -pose.r : pose.r
                        prev = q
                        return [q.x, q.y, q.z, q.w]
                    })
                channel("scale", track.map { [$0.s, $0.s, $0.s] })
            }
            guard !channels.isEmpty else { throw DSLError("no part or camera motion to export") }
            animations.append(["name": name, "channels": channels, "samplers": samplers])
        }
        extra["animations"] = animations
        return extra
    }
}
