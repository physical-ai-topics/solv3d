import Foundation

/// FBX 7.4, uncompressed arrays, Z up, metres. Bind translations
/// use the same world origins as the neutral meshes.
extension Data {
    fileprivate mutating func put<T>(_ v: T) { Swift.withUnsafeBytes(of: v) { append(contentsOf: $0) } }
}

enum BinaryFBX {
    private enum Value {
        case i(Int), l(Int), s(String), d(Double), ints([Int32]), doubles([Double]), floats([Float]), times(
            [Int64])

        func append(to out: inout Data) {
            switch self {
            case .i(let x):
                out.append(73)
                out.put(Int32(x).littleEndian)
            case .l(let x):
                out.append(76)
                out.put(Int64(x).littleEndian)
            case .d(let x):
                out.append(68)
                out.put(x.bitPattern.littleEndian)
            case .s(let x):
                out.append(83)
                out.put(UInt32(x.utf8.count).littleEndian)
                out.append(contentsOf: x.utf8)
            case .ints(let a):
                out.append(105)
                out.put(UInt32(a.count))
                out.put(UInt32(0))
                out.put(UInt32(a.count * 4))
                a.withUnsafeBytes { out.append(contentsOf: $0) }
            case .floats(let a):
                out.append(102)
                out.put(UInt32(a.count))
                out.put(UInt32(0))
                out.put(UInt32(a.count * 4))
                a.withUnsafeBytes { out.append(contentsOf: $0) }
            case .times(let a):
                out.append(108)
                out.put(UInt32(a.count))
                out.put(UInt32(0))
                out.put(UInt32(a.count * 8))
                a.withUnsafeBytes { out.append(contentsOf: $0) }
            case .doubles(let a):
                out.append(100)
                out.put(UInt32(a.count))
                out.put(UInt32(0))
                out.put(UInt32(a.count * 8))
                a.withUnsafeBytes { out.append(contentsOf: $0) }
            }
        }
    }

    private struct Node {
        var key: String
        var props: [Value]
        var children: [Node]
        init(_ key: String, _ props: [Value] = [], _ children: [Node] = []) {
            self.key = key
            self.props = props
            self.children = children
        }
        func write(_ data: inout Data) {
            let start = data.count
            data.put(UInt32(0))
            data.put(UInt32(props.count))
            data.put(UInt32(0))
            data.append(UInt8(key.utf8.count))
            data.append(contentsOf: key.utf8)
            let offset = data.count
            for v in props { v.append(to: &data) }
            let size = data.count - offset
            if !children.isEmpty {
                for n in children { n.write(&data) }
                data.append(Data(count: 13))
            }
            let end = data.count
            data.withUnsafeMutableBytes { bytes in
                bytes.storeBytes(of: UInt32(end), toByteOffset: start, as: UInt32.self)
                bytes.storeBytes(of: UInt32(size), toByteOffset: start + 8, as: UInt32.self)
            }
        }
    }

    static func encode(_ meshes: [ExtractedMesh], _ scene: EvaluatedScene, takes: [[AutoRig]] = [], fps: Int = 24)
        throws -> Data
    {
        guard meshes.reduce(0, { $0 + $1.triangleCount }) <= 2_000_000 else {
            throw DSLError("FBX exceeds 2M triangles")
        }
        func property(_ key: String, _ type: String, _ v: [Value]) -> Node {
            let label = type == "int" ? "Integer" : (type == "double" ? "Number" : "")
            return Node("P", [.s(key), .s(type), .s(label), .s("")] + v)
        }
        func xyz(_ p: Vec3) -> [Value] { [.d(Double(p.x)), .d(Double(p.y)), .d(Double(p.z))] }
        func matrix(_ p: Vec3) -> Value {
            .doubles([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, Double(p.x), Double(p.y), Double(p.z), 1])
        }
        var out = Data("Kaydara FBX Binary  \0\u{1a}\0".utf8)
        out.put(UInt32(7400))
        Node(
            "FBXHeaderExtension", [],
            [
                Node("FBXHeaderVersion", [.i(1003)]), Node("FBXVersion", [.i(7400)]),
                Node("Creator", [.s("solv3d")]),
            ]
        ).write(&out)
        let settings = [
            ("UpAxis", 2), ("UpAxisSign", 1), ("FrontAxis", 1), ("FrontAxisSign", -1), ("CoordAxis", 0),
            ("CoordAxisSign", 1),
        ]
        let axes = settings.map { property($0.0, "int", [.i($0.1)]) }
        Node(
            "GlobalSettings", [],
            [
                Node("Version", [.i(1000)]),
                Node(
                    "Properties70", [],
                    axes + [
                        property("UnitScaleFactor", "double", [.d(100)]),
                        property("TimeMode", "enum", [.i(14)]),
                        property("CustomFrameRate", "double", [.d(Double(fps))]),
                    ]),
            ]
        ).write(&out)
        var objects = [Node]()
        var edges = [Node]()
        func connect(_ from: Int, _ to: Int) { edges.append(Node("C", [.s("OO"), .l(from), .l(to)])) }
        @discardableResult func add(
            _ key: String, _ name: String, _ type: String, _ children: [Node], _ parent: Int
        ) -> Int {
            let id = objects.count + 1
            let objectClass = key.replacingOccurrences(of: "Animation", with: "Anim")
            objects.append(Node(key, [.l(id), .s(name + "\0\u{1}" + objectClass), .s(type)], children))
            if parent >= 0 { connect(id, parent) }
            return id
        }
        var bones = [String: Int]()
        var origins = [String: Vec3]()
        var links = scene.links
        if let rig = scene.renderSettings.rig {
            links = rig.bones.map { bone in
                RobotLink(
                    id: bone.name, parent: bone.parent.map { rig.bones[$0].name }, parts: [], origin: bone.head,
                    axis: unit(bone.tip - bone.head), kind: "fixed", lower: 0, upper: 0)
            }
        }
        for link in links {
            let t = link.origin
            let delta = t - (origins[link.parent ?? ""] ?? .zero)
            let prop = property("Lcl Translation", "Lcl Translation", xyz(delta))
            let id = add(
                "Model", link.id, "LimbNode",
                [
                    Node("Version", [.i(232)]),
                    Node(
                        "Properties70", [],
                        [
                            prop, property("RotationOrder", "enum", [.i(2)]),
                            property("RotationActive", "bool", [.i(1)]),
                        ]),
                ],
                bones[link.parent ?? ""] ?? 0)
            add("NodeAttribute", link.id, "LimbNode", [Node("TypeFlags", [.s("Skeleton")])], id)
            bones[link.id] = id
            origins[link.id] = t
        }
        for m in meshes {
            let model = add("Model", m.name, "Mesh", [Node("Version", [.i(232)]), Node("Properties70")], 0)
            let coords: [Double] = m.positions.flatMap { v -> [Double] in
                [Double(v.x), Double(v.y), Double(v.z)]
            }
            let faces: [Int32] = m.indices.enumerated().map {
                $0.offset % 3 == 2 ? ~Int32($0.element) : Int32($0.element)
            }
            let mat = scene.materials[Int(m.materialIndex)]
            var fields = [
                Node("Vertices", [.doubles(coords)]), Node("PolygonVertexIndex", [.ints(faces)]),
                Node("GeometryVersion", [.i(124)]),
            ]
            var layers = [Node("Version", [.i(100)])]
            func layer(_ kind: String, _ mapping: String, _ reference: String, _ child: Node) {
                fields.append(
                    Node(
                        kind, [.i(0)],
                        [
                            Node("Version", [.i(101)]), Node("Name", [.s("")]),
                            Node("MappingInformationType", [.s(mapping)]),
                            Node("ReferenceInformationType", [.s(reference)]), child,
                        ]))
                layers.append(Node("LayerElement", [], [Node("Type", [.s(kind)]), Node("TypedIndex", [.i(0)])]))
            }
            layer("LayerElementMaterial", "AllSame", "IndexToDirect", Node("Materials", [.ints([0])]))
            if !m.uv.isEmpty {
                let uv = m.uv.flatMap { [Double($0.x), 1 - Double($0.y)] }
                layer("LayerElementUV", "ByVertice", "Direct", Node("UV", [.doubles(uv)]))
            }
            if !m.flatShaded {
                let normals = m.normals.flatMap { [Double($0.x), Double($0.y), Double($0.z)] }
                layer("LayerElementNormal", "ByVertice", "Direct", Node("Normals", [.doubles(normals)]))
            }
            fields.append(Node("Layer", [.i(0)], layers))
            let geom = add("Geometry", m.name, "Mesh", fields, model)
            let rgb = property("DiffuseColor", "Color", xyz(mat.color))
            add(
                "Material", mat.name, "",
                [
                    Node("Version", [.i(102)]), Node("ShadingModel", [.s("phong")]),
                    Node("Properties70", [], [rgb]),
                ], model)
            var weights = [String: ([Int32], [Double])]()
            if let rig = scene.renderSettings.rig, rig.parts.contains(m.name) {
                for (i, p) in m.positions.enumerated() {
                    let binding = rig.bind(p)
                    for j in 0..<4 where binding.weights[j] > 0 {
                        let key = rig.bones[Int(binding.joints[j])].name
                        weights[key, default: ([], [])].0.append(Int32(i))
                        weights[key, default: ([], [])].1.append(Double(binding.weights[j]))
                    }
                }
            } else if let owner = links.first(where: { $0.parts.contains(m.name) }) {
                weights[owner.id] = (
                    m.positions.indices.map(Int32.init), Array(repeating: 1, count: m.positions.count)
                )
            }
            if !weights.isEmpty {
                let skin = add("Deformer", m.name, "Skin", [Node("Version", [.i(101)])], geom)
                for key in weights.keys.sorted() {
                    guard let bone = bones[key], let origin = origins[key], let pair = weights[key] else {
                        continue
                    }
                    let cluster = add(
                        "Deformer", key, "Cluster",
                        [
                            Node("Version", [.i(100)]), Node("Indexes", [.ints(pair.0)]),
                            Node("Weights", [.doubles(pair.1)]),
                            Node("Transform", [matrix(-origin)]), Node("TransformLink", [matrix(origin)]),
                        ], skin)
                    connect(bone, cluster)
                }
            }
        }
        // FBX time units are 1 / 46,186,158,000 s. The template composes
        // Rx * Rz * Ry, corresponding to the FBX YZX Euler order.
        for poses in takes {
            guard let first = poses.first, poses.count >= 2 else { throw DSLError("empty FBX take") }
            let times = poses.indices.map { Int64($0) * 46_186_158_000 / Int64(fps) }
            let end = Int(times.last!)
            let interval = ["LocalStart", "LocalStop", "ReferenceStart", "ReferenceStop"].map {
                property($0, "KTime", [.l($0.hasSuffix("Stop") ? end : 0)])
            }
            let stack = add("AnimationStack", first.motion, "", [Node("Properties70", [], interval)], 0)
            let layer = add("AnimationLayer", first.motion, "", [Node("Properties70")], stack)
            var animated = false
            func target(_ id: Int, _ to: Int, _ property: String) {
                edges.append(Node("C", [.s("OP"), .l(id), .l(to), .s(property)]))
            }
            for (index, bone) in first.bones.enumerated() {
                guard let id = bones[bone.name] else { throw DSLError("missing FBX bone") }
                for rotation in [true, false] {
                    let keys = poses.map { rotation ? $0.angles[index] : $0.offsets[index] }
                    let rest: Vec3 =
                        rotation ? .zero : bone.head - (bone.parent.map { first.bones[$0].head } ?? .zero)
                    // A new action must reset properties keyed by the previous one.
                    guard takes.count > 1 || keys.contains(where: { $0 != rest }) else { continue }
                    if keys.contains(where: { $0 != keys[0] }) { animated = true }
                    let props = ["d|X", "d|Y", "d|Z"]
                    let axes = props.indices.map { property(props[$0], "Number", [.d(Double(keys[0][$0]))]) }
                    let node = add(
                        "AnimationCurveNode", rotation ? "R" : "T", "", [Node("Properties70", [], axes)], layer)
                    target(node, id, rotation ? "Lcl Rotation" : "Lcl Translation")
                    for k in 0..<3 {
                        let curve = add(
                            "AnimationCurve", "", "",
                            [
                                Node("Default", [.d(Double(keys[0][k]))]),
                                Node("KeyVer", [.i(4008)]),
                                Node("KeyTime", [.times(times)]),
                                Node("KeyValueFloat", [.floats(keys.map { $0[k] })]),
                                Node("KeyAttrFlags", [.ints([4])]),
                                Node("KeyAttrDataFloat", [.floats([0, 0, 0, 0])]),
                                Node("KeyAttrRefCount", [.ints([Int32(keys.count)])]),
                            ], -1)
                        target(curve, node, props[k])
                    }
                }
            }
            guard animated else { throw DSLError("no joint motion to export") }
        }
        Node("Definitions", [], [Node("Version", [.i(100)]), Node("Count", [.i(objects.count)])]).write(&out)
        Node("Objects", [], objects).write(&out)
        Node("Connections", [], edges).write(&out)
        out.append(Data(count: 13))
        out.append(contentsOf: [
            0xfa, 0xbc, 0xab, 0x09, 0xd0, 0xc8, 0xd4, 0x66, 0xb1, 0x76, 0xfb, 0x83, 0x1c, 0xf7, 0x26, 0x7e,
        ])
        out.append(Data(count: 16 - out.count % 16 + 4))
        out.put(UInt32(7400))
        out.append(Data(count: 120))
        out.append(contentsOf: [
            0xf8, 0x5a, 0x8c, 0x6a, 0xde, 0xf5, 0xd9, 0x7e, 0xec, 0xe9, 0x0c, 0xe3, 0x75, 0x8f, 0x29, 0x0b,
        ])
        return out
    }
}
