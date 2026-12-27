import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

enum Exchange {
    static let solids = Set(["step","stp","brep","iges","igs"])
    static let extensions = solids.union(["ply","off","3mf","usda","usdz","dae","amf","wrl","x3d","gltf"])

    static func python(_ relative: String, _ arguments: [String]) throws -> Process {
        let env = ProcessInfo.processInfo.environment
        let binary = Bundle.main.executableURL!.resolvingSymlinksInPath()
        var root = binary.deletingLastPathComponent()
        for _ in 0..<7 {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).path) { break }
            root.deleteLastPathComponent()
        }
        if let override = env["SOLV3D_ROOT"] { root = URL(fileURLWithPath: override) }
        let script = root.appendingPathComponent(relative).path
        guard FileManager.default.fileExists(atPath: script) else { throw CLIError("set SOLV3D_ROOT to the solv3d checkout") }
        #if os(Windows)
        let pythonPath = "Scripts/python.exe"
        #else
        let pythonPath = "bin/python"
        #endif
        let roots = relative.contains("sim/") ? [".venv", ".bench-venv"] : [".cad-venv", ".venv", ".bench-venv"]
        let venv = roots.map { root.appendingPathComponent("\($0)/\(pythonPath)").path }
        let python = try env["SOLV3D_PYTHON"] ?? venv.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) ?? executable("python3")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: python)
        proc.arguments = [script] + arguments
        proc.environment = env.merging(["SOLV3D":binary.path]) { _, new in new }
        return proc
    }

    static func export(scene: EvaluatedScene, path: String, metal: MetalEngine?, resolution: Int) throws -> ExportStat {
        let start = monotonicSeconds()
        let output = URL(fileURLWithPath: path)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let native = solids.contains(output.pathExtension.lowercased())
        let input = tmp.appendingPathComponent(native ? "parts.json" : "parts.glb")
        var triangles = 0, vertices = 0
        if native {
            let nodes = try scene.visibleParts.map { try solid($0.node) }
            try JSONSerialization.data(withJSONObject: nodes).write(to: input)
        } else {
            (triangles,vertices,_) = try MeshExporter.exportScene(scene: scene, to: input.path, metal: metal, resolution: resolution)
        }
        let staged = tmp.appendingPathComponent("export." + output.pathExtension)
        let proc = try python(native ? "tools/cad_solid.py" : "tools/inspect_mesh.py",
                              [input.path, "--export", staged.path])
        let log = tmp.appendingPathComponent("result.txt")
        _ = FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        proc.standardOutput = handle
        proc.standardError = handle
        try proc.run()
        proc.waitUntilExit()
        try handle.close()
        guard proc.terminationStatus == 0, FileManager.default.fileExists(atPath: staged.path) else {
            let message = try String(contentsOf: log, encoding: .utf8)
            throw DSLError("export failed: \(message.suffix(800))")
        }
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: staged, options: .mappedIfSafe).write(to: output, options: .atomic)
        return ExportStat(path: path, triangles: triangles, vertices: vertices,
                          export_ms: DiagnosticsEngine.roundTo((monotonicSeconds()-start)*1000,2))
    }

    // Keep analytical primitives, booleans and transformations until Open CASCADE.
    private static func solid(_ n: SDFNode) throws -> [Any] {
        func v(_ p: Vec3) -> [Float] { [p.x,p.y,p.z] }
        switch n {
        case .material(let a, _): return try solid(a)
        case let .box(p,r): return ["box",v(p),r]
        case let .cylinder(r,h,f): return ["cylinder",r,h,f]
        case let .sphere(r): return ["sphere",r]
        case let .capsule(a,b,r): return ["capsule",v(a),v(b),r]
        case let .cone(r,t,h): return ["cone",r,t,h]
        case let .torus(r,t): return ["torus",r,t]
        case let .hexPrism(r,h): return ["hex",r,h]
        case let .loft(profiles,heights):
            return ["loft",profiles.map { loop in loop.map { [$0.x,$0.y] } },heights]
        case let .profile(points,h,revolve):
            return [revolve ? "revolve" : "extrude",points.map { [$0.x,$0.y] },h]
        case let .transform(a,m,_,_):
            let c = m.columns
            return ["transform",try solid(a),(0..<3).map { [c.0[$0],c.1[$0],c.2[$0],c.3[$0]] }]
        case let .radial(a,count): return ["radial",try solid(a),Int(count)]
        case let .repeatLinear(a,step,count): return ["array",try solid(a),v(step),v(count)]
        case let .union(a,b,0): return ["union",try solid(a),try solid(b)]
        case let .subtract(a,b,0): return ["subtract",try solid(a),try solid(b)]
        case let .intersect(a,b,0): return ["intersect",try solid(a),try solid(b)]
        default: throw DSLError("unsupported solid operation, use hard booleans or export a mesh instead")
        }
    }
}
