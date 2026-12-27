import Foundation
import CoreFoundation
#if canImport(simd) && !PORTABLE
import simd
#endif

/// All anchors and axes are expressed in the design's reference pose, in world coordinates.
struct RobotLink: Sendable {
    let id: String
    let parent: String?
    let parts: [String]
    let origin: Vec3
    let axis: Vec3
    let kind: String
    let lower: Double
    let upper: Double

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    static func export(_ scene: EvaluatedScene, diagnostics: SceneDiagnosticsReport,
                       to url: URL, metal: MetalEngine?, resolution: Int) throws -> ExportStat {
        let start = CFAbsoluteTimeGetCurrent()
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let mj = url.pathExtension.lowercased() == "xml"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let links = scene.links
        let design = Dictionary(uniqueKeysWithValues: links.map { ($0.id,$0) })
        let metrics = Dictionary(uniqueKeysWithValues: diagnostics.parts.map { ($0.name,$0) })
        func xyz(_ p: Vec3) -> String { "\(p.x) \(p.y) \(p.z)" }
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var assets = "", motors = "", bodies = [String:String]()
        var triangles = 0, vertices = 0
        for link in links {
            let name = link.id, joint = "j_" + name
            let delta = link.origin - (link.parent.flatMap { design[$0]?.origin } ?? .zero)
            var body = mj ? "<body name=\"\(name)\" pos=\"\(xyz(delta))\">\n" : "<link name=\"\(name)\">\n"
            let range = "\(link.lower) \(link.upper)"
            if mj && link.kind != "fixed" {
                body += "<joint name=\"\(joint)\" type=\"\(link.kind)\" axis=\"\(xyz(link.axis))\" range=\"\(range)\" damping=\"1\"/>\n"
                motors += "<position name=\"drive_\(name)\" joint=\"\(joint)\" kp=\"500\" kv=\"12\" ctrlrange=\"\(range)\"/>\n"
            }
            var mass = 0.0, weighted = Vec3.zero
            for key in link.parts {
                guard let part = scene.partsByName[key], let d = metrics[key], d.mass_kg > 0 else {
                    throw DSLError("missing mass or geometry for link \(name), part \(key)")
                }
                var res = resolution
                var mesh = try MeshExporter.extractMesh(part: part, metal: metal, resolution: res)
                while mj && mesh.triangleCount > 200_000 && res > 20 {
                    res = max(20, res*3/4)
                    mesh = try MeshExporter.extractMesh(part: part, metal: metal, resolution: res)
                }
                guard !mj || mesh.triangleCount <= 200_000 else { throw DSLError("split oversized MJCF mesh '\(key)'") }
                triangles += mesh.triangleCount
                vertices += mesh.positions.count
                // Mesh vertices are in the scene frame. Translate them once into the link frame.
                let local = ExtractedMesh(name: key, materialIndex: mesh.materialIndex,
                    positions: mesh.positions.map { $0-link.origin }, normals: mesh.normals, indices: mesh.indices)
                let file = stem + "_" + url.pathExtension + "_" + key + ".stl"
                try MeshExporter.encodeBinarySTL(meshes: [local]).write(to: folder.appendingPathComponent(file), options: .atomic)
                let asset = escape(file)
                let colour = scene.materials[Int(part.materialIndex)].color
                let rgba = "\(xyz(colour)) 1"
                if mj {
                    assets += "<mesh name=\"\(key)\" file=\"\(asset)\"/>\n"
                    // External contacts only. Nested actuator meshes overlap in the illustrated assembly.
                    body += "<geom type=\"mesh\" mesh=\"\(key)\" rgba=\"\(rgba)\" contype=\"2\" conaffinity=\"1\"/>\n"
                } else {
                    let geometry = "<geometry><mesh filename=\"\(asset)\"/></geometry>"
                    body += "<visual>\(geometry)<material name=\"m_\(key)\"><color rgba=\"\(rgba)\"/></material></visual>\n<collision>\(geometry)</collision>\n"
                }
                mass += d.mass_kg
                weighted += Vec3(d.center_of_mass.map { Float($0) }) * Float(d.mass_kg)
            }
            let com = weighted / Float(mass)
            var inertia = Vec3.zero
            for key in link.parts {
                guard let d = metrics[key] else { continue }
                let r = Vec3(d.center_of_mass.map { Float($0) }) - com
                inertia += Vec3(d.inertia_diag.map { Float($0) }) + (Vec3(repeating: simd_dot(r,r)) - r*r) * Float(d.mass_kg)
            }
            if mj {
                body += "<inertial pos=\"\(xyz(com-link.origin))\" mass=\"\(mass)\" diaginertia=\"\(xyz(inertia))\"/>\n"
            } else {
                body += "<inertial><origin xyz=\"\(xyz(com-link.origin))\"/><mass value=\"\(mass)\"/><inertia ixx=\"\(inertia.x)\" iyy=\"\(inertia.y)\" izz=\"\(inertia.z)\" ixy=\"0\" ixz=\"0\" iyz=\"0\"/></inertial>\n</link>\n"
                if let parent = link.parent {
                    let type = link.kind == "slide" ? "prismatic" : link.kind == "hinge" ? "revolute" : "fixed"
                    body += "<joint name=\"\(joint)\" type=\"\(type)\"><parent link=\"\(parent)\"/><child link=\"\(name)\"/><origin xyz=\"\(xyz(delta))\"/>"
                    if type != "fixed" {
                        body += "<axis xyz=\"\(xyz(link.axis))\"/><limit lower=\"\(link.lower)\" upper=\"\(link.upper)\" effort=\"100\" velocity=\"2\"/>"
                    }
                    body += "</joint>\n"
                }
            }
            bodies[name] = body
        }
        func tree(_ link: RobotLink) -> String {
            (bodies[link.id] ?? "") + links.filter { $0.parent == link.id }.map(tree).joined() + "</body>\n"
        }
        let xml = mj
            ? "<mujoco model=\"\(escape(stem))\"><compiler angle=\"radian\" autolimits=\"true\"/><option integrator=\"implicitfast\"/><asset>\(assets)</asset><worldbody>\(tree(links[0]))</worldbody><actuator>\(motors)</actuator></mujoco>"
            : "<robot name=\"\(escape(stem))\">\n" + links.compactMap { bodies[$0.id] }.joined() + "</robot>"
        try xml.write(to: url, atomically: true, encoding: .utf8)
        return ExportStat(path: url.path, triangles: triangles, vertices: vertices,
                          export_ms: DiagnosticsEngine.roundTo((CFAbsoluteTimeGetCurrent()-start)*1000,2))
    }
}
