import Foundation
#if os(Windows)
import ucrt
#endif
#if canImport(simd) && !PORTABLE
import simd
#endif

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func parseParamOverride(_ str: String) throws -> (String, Double) {
    let parts = str.split(separator: "=", maxSplits: 1)
    guard parts.count == 2 else { throw CLIError("invalid --set '\(str)', expected name=value") }
    let key = String(parts[0])
    let valStr = String(parts[1])
    let v = try parseUnitNumber(valStr)
    return (key, v)
}

func parseUnitNumber(_ s: String) throws -> Double {
    var numPart = ""
    var unitPart = ""
    var seenLetter = false
    for ch in s {
        if !seenLetter && (ch.isNumber || ch == "." || ch == "-" || ch == "+") {
            numPart.append(ch)
        } else {
            seenLetter = true
            unitPart.append(ch)
        }
    }
    guard var v = Double(numPart) else { throw CLIError("invalid number '\(s)'") }
    switch unitPart {
    case "", "m", "deg": break
    case "mm": v *= 1e-3
    case "cm": v *= 1e-2
    case "ml", "cm3": v *= 1e-6
    default: throw CLIError("unknown unit '\(unitPart)' in '\(s)'")
    }
    return v
}

func parseSize(_ s: String) -> (Int, Int) {
    let parts = s.lowercased().split(separator: "x")
    if parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) {
        return (max(64, w), max(64, h))
    }
    return (1024, 768)
}

func loadSource(_ pathOrDash: String) throws -> String {
    if pathOrDash == "-" {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }
    return try String(contentsOfFile: pathOrDash, encoding: .utf8)
}

func printJSON<T: Encodable>(_ value: T) throws {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try enc.encode(value)
    if let s = String(data: data, encoding: .utf8) {
        print(s)
    }
}

func printUsage() {
    print("""
    solv3d — GPU-native Constraint-First 3D Modeling Engine for AI Agents

    Usage:
      solv3d spec                                          Print language reference
      solv3d eval [--json] [--export out.glb|stl|obj|xml|urdf|step|3mf|usdz|blend|fbx] [--native-exchange] [--res 72] [--set k=v] <file.s3d | ->
      solv3d diagnose --out sheet.png [--json] [--set k=v] <file.s3d | ->
      solv3d render --out img.png [--engine native|trace|cycles] [--transparent] [--shutter t=0:1 --steps 8] [--size 1280x720] [--spp 4] [--sheet s.png] [--export out.glb|xml|urdf] <file.s3d | ->
      solv3d variants --param k=lo:hi [--param k2=lo:hi] --out grid.png [--count 4] <file.s3d>
      solv3d grasp [--shape bottle|box] [--mass-g 500] [--budget 10] [--exhaustive] [--out-dir out/grasp]
      solv3d inspect <model.glb|gltf|stl|obj|ply|off|3mf|step|iges|brep> [--export output.stl] [--scale 1]
      solv3d animate --param phase=0:1 [--out movie.mp4|movie.gif|movie.y4m|frame.png|motion.glb|motion.fbx] [--frames 48] [--motions walk,run] [--blur 0.5 --steps 4] [--verify] [--all-pairs] [--check-only] [--report checks.json] <file.s3d>
      solv3d dataset --count 16 --out-dir dir [--res 56] [--seed 42] <template.s3d>        Physical AI synthetic asset factory (GLB+STL+MJCF+URDF+Catalog)
      solv3d orbit --out movie.mp4 [--gif loop.gif] [--frames 60] [--fps 24] [--size 800x600] [--spp 2] <file.s3d>
      solv3d serve [--port 3333] <file.s3d>                Start interactive live GPU studio
      solv3d bench <file.s3d>                              Benchmark eval, GPU render, 6-view sheet & GLB export
    """)
}

struct RenderOutputJSON: Codable {
    let ok: Bool
    let gpu: String
    let render_ms: Double?
    let sheet_ms: Double?
    let exports: [ExportStat]
    let diagnostics: SceneDiagnosticsReport
}

struct ExportStat: Codable {
    let path: String
    let triangles: Int
    let vertices: Int
    let export_ms: Double
}

struct BenchResult: Codable {
    let gpu: String
    let metal_init_ms: Double
    let parse_and_eval_ms: Double
    let diagnostics_ms: Double
    let gpu_beauty_1280x720_ms: Double
    let gpu_6view_sheet_1200x600_ms: Double
    let gpu_glb_export_ms: Double
    let glb_triangles: Int
    let all_contracts_passed: Bool
}

func executable(_ name: String) throws -> String {
    #if os(Windows)
    let separator: Character = ";"
    let file = name + ".exe"
    #else
    let separator: Character = ":"
    let file = name
    #endif
    let paths = ProcessInfo.processInfo.environment["PATH"] ?? ""
    for dir in paths.split(separator: separator) {
        let path = URL(fileURLWithPath: String(dir)).appendingPathComponent(file).path
        if FileManager.default.isExecutableFile(atPath: path) { return path }
    }
    throw CLIError("missing executable on PATH: \(file)")
}

func runMain() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let cmd = args.first else {
        printUsage()
        return
    }

    switch cmd {
    case "grasp", "inspect":
        let relative = cmd == "grasp" ? "tools/sim/design_grasp.py" : "tools/inspect_mesh.py"
        let proc = try Exchange.python(relative, Array(args.dropFirst()))
        try proc.run()
        proc.waitUntilExit()
        exit(proc.terminationStatus)

    case "licenses":
        print(Embedded.licenses)
    case "spec":
        print(SpecText.full)

    case "eval", "render", "diagnose":
        var outImg: String? = nil
        var sheetImg: String? = nil
        var exports: [String] = []
        var jsonMode = (cmd == "eval")
        var nativeExchange = false
        var shutter: (String,Double,Double)?
        var steps = 8
        var cycles = false, trace = false, transparent = false, denoise = true
        var width = 1024, height = 768, spp = 4, meshRes = 72
        var overrides: [String: Double] = [:]
        var filePath: String? = nil

        var i = 1
        while i < args.count {
            let a = args[i]
            switch a {
            case "--shutter":
                i += 1
                guard i<args.count else { throw CLIError("expected --shutter t=0:1") }
                let range=args[i].split(separator:"=",maxSplits:1)
                let values=range.last?.split(separator:":") ?? []
                guard range.count==2, values.count==2, let lo=Double(values[0]),let hi=Double(values[1]),
                    lo.isFinite,hi.isFinite,(hi-lo).isFinite,hi>lo else { throw CLIError("expected --shutter t=0:1") }
                shutter=(String(range[0]),lo,hi)
            case "--steps":
                i+=1
                guard i<args.count,let n=Int(args[i]),(2...32).contains(n) else { throw CLIError("expected 2..32 exposure steps") }
                steps=n
            case "--native-exchange": nativeExchange = true
            case "--engine":
                i += 1
                guard i < args.count, ["native","trace","cycles"].contains(args[i]) else {
                    throw CLIError("expected --engine native, trace or cycles")
                }
                cycles = args[i] == "cycles"
                trace = args[i] == "trace"
            case "--transparent": transparent = true
            case "--no-denoise": denoise = false
            case "--json": jsonMode = true
            case "--out", "-o":
                i += 1; guard i < args.count else { throw CLIError("missing value after \(a)") }
                if cmd == "diagnose" { sheetImg = args[i] } else { outImg = args[i] }
            case "--sheet":
                i += 1; guard i < args.count else { throw CLIError("missing value after --sheet") }
                sheetImg = args[i]
            case "--export":
                i += 1; guard i < args.count else { throw CLIError("missing value after --export") }
                exports.append(args[i])
            case "--size":
                i += 1; guard i < args.count else { throw CLIError("missing value after --size") }
                (width, height) = parseSize(args[i])
            case "--spp":
                i += 1; guard i < args.count else { throw CLIError("missing value after --spp") }
                spp = max(1, Int(args[i]) ?? 4)
            case "--res":
                i += 1; guard i < args.count else { throw CLIError("missing value after --res") }
                meshRes = max(20, min(144, Int(args[i]) ?? 72))
            case "--set":
                i += 1; guard i < args.count else { throw CLIError("missing value after --set") }
                let (k, v) = try parseParamOverride(args[i])
                overrides[k] = v
            default:
                if !a.hasPrefix("-") || a == "-" {
                    filePath = a
                }
            }
            i += 1
        }

        guard let srcPath = filePath else { throw CLIError("missing input .s3d file (or '-' for stdin)") }
        let t0 = monotonicSeconds()
        let src = try loadSource(srcPath)
        let prog = try DSLParser.parse(src, file: srcPath)
        let (scene, solveReport) = try ParameterSolver.solveIfNeeded(program: prog, initialOverrides: overrides, meshResolution: meshRes)
        let diag = DiagnosticsEngine.analyzeScene(scene, resolution: 26, solveReport: solveReport, startTime: t0, meshResolution: meshRes)

        if !diag.ok {
            try printJSON(RenderOutputJSON(ok: false, gpu: "CPU", render_ms: nil, sheet_ms: nil,
                                          exports: [], diagnostics: diag))
            exit(2)
        }
        // A cold Metal pipeline costs more than a small parallel field evaluation.
        let needsGPU = outImg != nil || sheetImg != nil ||
            (!exports.isEmpty && (scene.visibleParts.count > 2 || meshRes > 96 ||
                scene.visibleParts.contains { SDFCompiler.compile($0.node).count > 32 }))
        let metal = needsGPU ? try MetalEngine() : nil

        var renderMs: Double? = nil
        var sheetMs: Double? = nil
        var exportStats: [ExportStat] = []

        if shutter != nil {
            guard outImg != nil,!cycles else { throw CLIError("motion blur needs native image output") }
            trace = true
        }
        let rendererName = cycles ? "Blender Cycles CPU" :
            ((trace || transparent || scene.needsTrace) && outImg != nil ? "solv3d CPU trace" : metal?.gpuName ?? "CPU")
        if transparent && cycles { throw CLIError("transparent backgrounds require native trace") }
        if (trace || transparent) && outImg == nil { throw CLIError("trace needs --out image.png") }
        if cycles {
            guard let outImg, URL(fileURLWithPath:outImg).pathExtension.lowercased() == "png",
                  (1...8192).contains(width), (1...8192).contains(height), (1...4096).contains(spp) else {
                throw CLIError("Cycles needs --out image.png, dimensions up to 8192 and 1..4096 samples")
            }
            renderMs = try Exchange.export(scene:scene, path:outImg, metal:metal,
                                           resolution:meshRes, render:[width,height,spp]).export_ms
        } else if let (key,lo,hi)=shutter, let outImg,let metal {
            guard scene.params[key] != nil,!scene.solveBlocks.contains(where:{$0.vars.contains(key)}) else {
                throw CLIError("shutter needs an independent declared parameter")
            }
            let start=monotonicSeconds()
            let image=try PathTracer.exposure(width,height,spp,transparent:transparent,denoise:denoise,steps:steps) { u in
                var state=overrides
                state[key]=lo+u*(hi-lo)
                let (pose,report)=try ParameterSolver.solveIfNeeded(program:prog,initialOverrides:state,meshResolution:meshRes)
                if !pose.ensuresClauses.isEmpty || report != nil {
                    let checks=DiagnosticsEngine.analyzeScene(pose,resolution:26,solveReport:report,startTime:start,meshResolution:meshRes)
                    guard checks.ok else { throw CLIError("failed checks during shutter at " + String(state[key]!)) }
                }
                return try PathTracer(pose,engine:metal,resolution:meshRes)
            }
            try PNGWriter.writeRGBA(image,width:width,height:height,to:outImg)
            renderMs=DiagnosticsEngine.roundTo((monotonicSeconds()-start)*1000,2)
        } else if let outImg, let metal {
            let (pix, ms) = try metal.renderBeauty(scene:scene,width:width,height:height,spp:spp,trace:trace,transparent:transparent,denoise:denoise,resolution:meshRes)
            try PNGWriter.writeRGBA(pix, width: width, height: height, to: outImg)
            renderMs = DiagnosticsEngine.roundTo(ms, 2)
        }
        if let sheetImg, let metal {
            let (pix, sw, sh, ms) = try metal.renderDiagnosticSheet(scene: scene, diagnostics: diag, panelW: 400, panelH: 300)
            try PNGWriter.writeRGBA(pix, width: sw, height: sh, to: sheetImg)
            sheetMs = DiagnosticsEngine.roundTo(ms, 2)
        }
        for expPath in exports {
            let ext = URL(fileURLWithPath: expPath).pathExtension.lowercased()
            let direct = (nativeExchange && ["step","stp","fbx"].contains(ext)) || (ext == "fbx" && scene.renderSettings.rig != nil)
            if Exchange.extensions.contains(ext) && !direct {
                exportStats.append(try Exchange.export(scene: scene, path: expPath, metal: metal, resolution: meshRes))
                continue
            }
            if ext == "xml" || ext == "urdf" {
                let tSim0 = monotonicSeconds()
                let url = URL(fileURLWithPath: expPath)
                let stem = url.deletingPathExtension().lastPathComponent
                if !scene.links.isEmpty {
                    let stats = try RobotLink.export(scene, diagnostics: diag, to: url, metal: metal, resolution: meshRes)
                    exportStats.append(stats)
                    continue
                }
                let stlName = "\(stem)_mesh.stl"
                let stlPath = url.deletingLastPathComponent().appendingPathComponent(stlName).path
                let (tris, verts, _) = try MeshExporter.exportScene(scene: scene, to: stlPath, metal: metal, resolution: meshRes)
                if ext == "xml" {
                    guard tris <= 200_000 else { throw CLIError("STL exceeds MuJoCo limit of 200000 faces, reduce --res or split into links") }
                    try SimExporter.exportMJCF(scene: scene, diagnostics: diag, to: expPath, stlRelativePath: stlName, bodyName: stem)
                } else {
                    try SimExporter.exportURDF(scene: scene, diagnostics: diag, to: expPath, stlRelativePath: stlName, robotName: stem)
                }
                let ms = (monotonicSeconds() - tSim0) * 1000.0
                exportStats.append(ExportStat(path: expPath, triangles: tris, vertices: verts, export_ms: DiagnosticsEngine.roundTo(ms, 2)))
            } else {
                let (tris, verts, ms) = try MeshExporter.exportScene(scene: scene, to: expPath, metal: metal, resolution: meshRes)
                exportStats.append(ExportStat(path: expPath, triangles: tris, vertices: verts, export_ms: DiagnosticsEngine.roundTo(ms, 2)))
            }
        }

        if jsonMode {
            let result = RenderOutputJSON(
                ok: diag.ok,
                gpu: rendererName,
                render_ms: renderMs,
                sheet_ms: sheetMs,
                exports: exportStats,
                diagnostics: diag
            )
            try printJSON(result)
        } else {
            print("solv3d ok | eval=\(diag.eval_ms)ms | contracts=\(diag.all_contracts_passed ? "PASS" : "FAIL")")
            if let s = diag.solve {
                print("  solve: \(s.solved_params) in \(s.solve_ms)ms (\(s.iterations) iters, loss=\(s.final_loss))")
            }
            for p in diag.parts {
                print("  - \(p.name): WT=\(p.watertight.map { $0 ? "ok" : "NO" } ?? "unchecked") comp=\(p.components) vol=\(p.volume_ml)ml size=\(p.size_mm)mm upright=\(p.stands_upright) margin=\(p.support_margin_mm)mm overhang=\(Int(p.overhang_ratio*100))% wall=\(p.min_wall_mm)mm")
            }
            for c in diag.contracts {
                print("  [\(c.passed ? "PASS" : "FAIL")] \(c.clause) (\(c.detail))")
            }
            for w in diag.warnings {
                print("  warning: \(w)")
            }
            if let ms = renderMs, let outImg { print("  rendered: \(outImg) (\(width)x\(height), \(ms)ms on \(rendererName))") }
            if let ms = sheetMs, let sheetImg { print("  6-view sheet: \(sheetImg) (\(ms)ms on \(metal?.gpuName ?? "GPU"))") }
            for e in exportStats { print("  exported: \(e.path) (\(e.triangles) tris, \(e.vertices) verts, \(e.export_ms)ms)") }
        }

    case "variants":
        var paramSpecs: [(String, Double, Double)] = []
        var outImg = "variants.png"
        var count = 4
        var filePath: String? = nil
        var i = 1
        while i < args.count {
            let a = args[i]
            switch a {
            case "--param":
                i += 1; guard i < args.count else { throw CLIError("missing --param k=lo:hi") }
                let eq = args[i].split(separator: "=", maxSplits: 1)
                guard eq.count == 2 else { throw CLIError("invalid --param '\(args[i])'") }
                let rng = eq[1].split(separator: ":", maxSplits: 1)
                guard rng.count == 2 else { throw CLIError("invalid range in --param '\(args[i])'") }
                paramSpecs.append((String(eq[0]), try parseUnitNumber(String(rng[0])), try parseUnitNumber(String(rng[1]))))
            case "--out", "-o":
                i += 1; guard i < args.count else { throw CLIError("missing --out") }
                outImg = args[i]
            case "--count":
                i += 1; guard i < args.count else { throw CLIError("missing --count") }
                count = max(2, min(9, Int(args[i]) ?? 4))
            default:
                if !a.hasPrefix("-") { filePath = a }
            }
            i += 1
        }
        guard let srcPath = filePath else { throw CLIError("missing input .s3d file") }
        guard paramSpecs.count <= 2 else { throw CLIError("variants supports one or two parameters") }
        guard !paramSpecs.isEmpty else { throw CLIError("specify at least one --param name=lo:hi") }

        let t0 = monotonicSeconds()
        let src = try loadSource(srcPath)
        let prog = try DSLParser.parse(src, file: srcPath)
        let evaluator = SceneEvaluator()
        let metal = try MetalEngine()

        // Build combinations: 1 param -> 1xN or 2x2; 2 params -> 2x2 or 3x3
        var combos: [[String: Double]] = []
        if paramSpecs.count == 1 {
            let (k, lo, hi) = paramSpecs[0]
            for j in 0..<count {
                let t = Double(j) / Double(max(count - 1, 1))
                combos.append([k: lo + (hi - lo) * t])
            }
        } else {
            let side = count <= 4 ? 2 : 3
            let (k1, lo1, hi1) = paramSpecs[0]
            let (k2, lo2, hi2) = paramSpecs[1]
            for r in 0..<side {
                for c in 0..<side {
                    let t1 = Double(c) / Double(max(side - 1, 1))
                    let t2 = Double(r) / Double(max(side - 1, 1))
                    combos.append([k1: lo1 + (hi1 - lo1) * t1, k2: lo2 + (hi2 - lo2) * t2])
                }
            }
        }

        let cols = combos.count <= 4 ? 2 : 3
        let rows = (combos.count + cols - 1) / cols
        let pw = 420, ph = 320
        let totalW = cols * pw, totalH = rows * ph
        var canvas = [UInt8](repeating: 20, count: totalW * totalH * 4)

        for (idx, ov) in combos.enumerated() {
            let scene = try evaluator.evaluate(program: prog, paramOverrides: ov)
            let (pix, _) = try metal.renderBeauty(scene: scene, width: pw, height: ph, spp: 2)
            let col = idx % cols, row = idx / cols
            let ox = col * pw, oy = row * ph
            for y in 0..<ph {
                let srcOff = y * pw * 4
                let dstOff = ((oy + y) * totalW + ox) * 4
                canvas.replaceSubrange(dstOff..<(dstOff + pw * 4), with: pix[srcOff..<(srcOff + pw * 4)])
            }
            let lbl = ov.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\(String(format: "%.1f", $0.value * 1000))MM" }.joined(separator: " ")
            PNGWriter.drawLabel(&canvas, width: totalW, height: totalH, text: "#\(idx+1) \(lbl)", x: ox + 8, y: oy + 8, scale: 2)
        }
        try PNGWriter.writeRGBA(canvas, width: totalW, height: totalH, to: outImg)
        let ms = DiagnosticsEngine.roundTo((monotonicSeconds() - t0) * 1000.0, 2)
        print("{\"ok\":true,\"variants\":\(combos.count),\"out\":\"\(outImg)\",\"total_ms\":\(ms),\"gpu\":\"\(metal.gpuName)\"}")

    case "orbit":
        var outMP4 = "orbit.mp4"
        var outGIF: String? = nil
        var frames = 60
        var fps = 24
        var width = 800, height = 600, spp = 2
        var elevDeg: Float = 24.0
        var zoom: Float = 1.0
        var filePath: String? = nil

        var i = 1
        while i < args.count {
            let a = args[i]
            switch a {
            case "--out", "-o":
                i += 1; guard i < args.count else { throw CLIError("missing --out") }
                outMP4 = args[i]
            case "--gif":
                i += 1; guard i < args.count else { throw CLIError("missing --gif") }
                outGIF = args[i]
            case "--frames":
                i += 1; guard i < args.count else { throw CLIError("missing --frames") }
                frames = max(8, min(360, Int(args[i]) ?? 60))
            case "--fps":
                i += 1; guard i < args.count else { throw CLIError("missing --fps") }
                fps = max(6, min(60, Int(args[i]) ?? 24))
            case "--size":
                i += 1; guard i < args.count else { throw CLIError("missing --size") }
                (width, height) = parseSize(args[i])
                width -= width % 2; height -= height % 2
            case "--spp":
                i += 1; guard i < args.count else { throw CLIError("missing --spp") }
                spp = max(1, Int(args[i]) ?? 2)
            case "--elev":
                i += 1; guard i < args.count else { throw CLIError("missing --elev") }
                elevDeg = Float(args[i]) ?? 24.0
            case "--zoom":
                i += 1; guard i < args.count else { throw CLIError("missing --zoom") }
                zoom = Float(args[i]) ?? 1.0
            default:
                if !a.hasPrefix("-") { filePath = a }
            }
            i += 1
        }
        guard let srcPath = filePath else { throw CLIError("missing input .s3d file") }
        let t0 = monotonicSeconds()
        let src = try loadSource(srcPath)
        let prog = try DSLParser.parse(src, file: srcPath)
        let (scene, _) = try ParameterSolver.solveIfNeeded(program: prog)
        guard let root = scene.combinedNode else { throw CLIError("scene has no visible parts") }
        let ops = SDFCompiler.compile(root)
        let metal = try MetalEngine()

        let bb = scene.sceneAABB
        let c = bb.center
        let r = max(simd_length(bb.halfSize), 0.05) * 3.1 * zoom
        let elR = clamp(elevDeg, -75, 75) * .pi / 180.0

        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: outMP4).deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let ffmpeg = try executable("ffmpeg")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpeg)
        proc.arguments = [
            "-y", "-loglevel", "error",
            "-f", "rawvideo", "-pix_fmt", "rgba",
            "-s", "\(width)x\(height)", "-r", "\(fps)",
            "-i", "pipe:0",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "18", "-movflags", "+faststart",
            outMP4
        ]
        let stdinPipe = Pipe()
        proc.standardInput = stdinPipe
        try proc.run()

        var gpuRenderMs = 0.0
        for f in 0..<frames {
            let azDeg = Float(f) / Float(frames) * 360.0 + 35.0
            let azR = azDeg * .pi / 180.0
            let eye = c + Vec3(cos(elR) * sin(azR), -cos(elR) * cos(azR), sin(elR)) * r
            let (pix, ms) = try metal.renderFrame(
                ops: ops, materials: scene.materials, sceneAABB: bb,
                width: width, height: height, eye: eye, target: c,
                fovDeg: scene.camera.fov, orthoScale: 0,
                mode: 0, spp: spp, studio: scene.renderSettings.studio,
                hasFloor: true, customLight: scene.lights.first
            )
            gpuRenderMs += ms
            stdinPipe.fileHandleForWriting.write(Data(pix))
        }
        stdinPipe.fileHandleForWriting.closeFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { throw CLIError("ffmpeg failed with status \(proc.terminationStatus)") }

        if let outGIF {
            let gifProc = Process()
            gifProc.executableURL = URL(fileURLWithPath: ffmpeg)
            gifProc.arguments = [
                "-y", "-nostdin", "-loglevel", "error", "-i", outMP4,
                "-filter_complex", "fps=\(min(fps, 18)),scale=560:-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=128[p];[s1][p]paletteuse=dither=bayer",
                outGIF
            ]
            try gifProc.run()
            gifProc.waitUntilExit()
        }

        let totalMs = (monotonicSeconds() - t0) * 1000.0
        let achievedFps = DiagnosticsEngine.roundTo(Double(frames) / (gpuRenderMs / 1000.0), 1)
        print("{\"ok\":true,\"frames\":\(frames),\"size\":\"\(width)x\(height)\",\"gpu_render_ms\":\(DiagnosticsEngine.roundTo(gpuRenderMs, 2)),\"total_ms\":\(DiagnosticsEngine.roundTo(totalMs, 2)),\"gpu_fps\":\(achievedFps),\"mp4\":\"\(outMP4)\",\"gif\":\"\(outGIF ?? "")\",\"gpu\":\"\(metal.gpuName)\"}")

    case "animate":
        var output = "animate.mp4"
        var outReport: String? = nil
        var paramName = "phase"
        var paramLo = 0.0
        var paramHi = 1.0
        var frames = 72
        var fps = 30
        var width = 960, height = 720, spp = 2
        var verify = false, allPairs = false, checkOnly = false
        var blur = 0.0, exposureSteps = 4
        var motions = [String]()
        var filePath: String? = nil

        var i = 1
        while i < args.count {
            let a = args[i]
            switch a {
            case "--out", "-o":
                i += 1; guard i < args.count else { throw CLIError("missing --out") }
                output = args[i]
            case "--report":
                i += 1; guard i < args.count else { throw CLIError("missing --report") }
                outReport = args[i]
            case "--param", "-p":
                i += 1; guard i < args.count else { throw CLIError("missing --param name=lo:hi") }
                let parts = args[i].split(separator: "=", maxSplits: 1)
                guard parts.count == 2 else { throw CLIError("--param expects name=lo:hi") }
                paramName = String(parts[0])
                let rng = parts[1].split(separator: ":", maxSplits: 1)
                guard rng.count == 2, let lo = Double(rng[0]), let hi = Double(rng[1]) else {
                    throw CLIError("--param range expects lo:hi numbers")
                }
                paramLo = lo; paramHi = hi
            case "--frames":
                i += 1; guard i < args.count else { throw CLIError("missing --frames") }
                frames = max(4, min(360, Int(args[i]) ?? 72))
            case "--fps":
                i += 1; guard i < args.count else { throw CLIError("missing --fps") }
                fps = max(6, min(60, Int(args[i]) ?? 30))
            case "--size":
                i += 1; guard i < args.count else { throw CLIError("missing --size") }
                (width, height) = parseSize(args[i])
                width -= width % 2; height -= height % 2
            case "--spp":
                i += 1; guard i < args.count else { throw CLIError("missing --spp") }
                spp = max(1, Int(args[i]) ?? 2)
            case "--motions":
                i += 1
                guard i < args.count else { throw CLIError("expected comma-separated motions") }
                motions = args[i].components(separatedBy: ",")
                guard (1...7).contains(motions.count), !motions.contains(""), Set(motions).count == motions.count else {
                    throw CLIError("expected distinct motion names")
                }
            case "--blur":
                i += 1
                guard i < args.count, let value = Double(args[i]), (0...1).contains(value) else {
                    throw CLIError("expected a shutter fraction from 0 to 1")
                }
                blur = value
            case "--steps":
                i += 1
                guard i < args.count, let n = Int(args[i]), (2...32).contains(n) else {
                    throw CLIError("expected 2..32 exposure steps")
                }
                exposureSteps = n
            case "--check-only":
                checkOnly = true; verify = true
            case "--all-pairs":
                allPairs = true; verify = true
            case "--verify":
                verify = true
            default:
                if !a.hasPrefix("-") || a == "-" { filePath = a }
            }
            i += 1
        }
        guard let srcPath = filePath else { throw CLIError("missing input .s3d file") }
        let t0 = monotonicSeconds()
        let src = try loadSource(srcPath)
        let prog = try DSLParser.parse(src, file: srcPath)
        let initial = try SceneEvaluator().evaluate(program: prog, paramOverrides: [paramName: paramLo])
        guard initial.params[paramName] != nil, paramHi.isFinite, paramLo.isFinite else { throw CLIError("invalid animation parameter") }
        if verify && initial.renderSettings.rig != nil {
            throw CLIError("pose verification checks rigid parts only. Export skinned clips without --verify")
        }
        if verify && initial.ensuresClauses.isEmpty && initial.solveBlocks.isEmpty && !(allPairs && initial.visibleParts.count > 1) {
            throw CLIError("verification requires contracts, solve goals, or --all-pairs with two or more parts")
        }
        if initial.solveBlocks.contains(where: { $0.vars.contains(paramName) }) {
            throw CLIError("cannot animate a parameter controlled by solve()")
        }
        let ext = URL(fileURLWithPath:output).pathExtension.lowercased()
        let writeClip = !checkOnly && ["glb","gltf","fbx"].contains(ext)
        let writeMovie = !checkOnly && !writeClip
        guard blur == 0 || writeMovie else { throw CLIError("--blur requires video output") }
        guard motions.isEmpty || writeClip else { throw CLIError("--motions requires GLB, glTF or FBX output") }
        var clip = MotionClip(name: paramName, fps: fps, motions: motions, fbx: ext == "fbx")
        let metal = checkOnly ? nil : try MetalEngine()
        let writer = writeMovie ? try FrameWriter(output,width:width,height:height,fps:fps) : nil
        let proc = Process()
        let stdinPipe = Pipe()
        if writeMovie && writer == nil {
            try FileManager.default.createDirectory(
                at: URL(fileURLWithPath: output).deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            let ffmpeg = try executable("ffmpeg")
            proc.executableURL = URL(fileURLWithPath: ffmpeg)
            proc.arguments = [
                "-y", "-loglevel", "error",
                "-f", "rawvideo", "-pix_fmt", "rgba",
                "-s", "\(width)x\(height)", "-r", "\(fps)",
                "-i", "pipe:0",
                "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "18", "-movflags", "+faststart",
                output
            ]
            proc.standardInput = stdinPipe
            try proc.run()
        }
        defer {
            if proc.isRunning {
                try? stdinPipe.fileHandleForWriting.close()
                proc.waitUntilExit()
            }
        }

        var gpuRenderMs = 0.0
        var verifyMs = 0.0
        var passedFrames = 0
        var failedFrames = 0
        var minClearanceMm = 9999.0
        var frameLogs: [[String: Any]] = []

        for f in 0..<frames {
            let u = Double(f) / Double(verify || writeClip ? frames - 1 : frames)
            let pVal = paramLo + (paramHi - paramLo) * u
            let (scene, report) = try ParameterSolver.solveIfNeeded(program: prog, initialOverrides: [paramName: pVal])
            guard scene.combinedNode != nil else { throw CLIError("frame \(f) has no visible parts") }

            if verify {
                let tv0 = monotonicSeconds()
                let diag = DiagnosticsEngine.analyzeScene(scene, resolution: 26, solveReport: report, startTime: tv0, metal: metal)
                verifyMs += (monotonicSeconds() - tv0) * 1000.0
                let overlaps = diag.relations.filter { $0.relation == "intersecting" }.map { [$0.a, $0.b] }
                let passed = diag.ok && (!allPairs || overlaps.isEmpty)
                if passed { passedFrames += 1 } else { failedFrames += 1 }
                for c in diag.contracts {
                    if c.clause.contains("no_intersection"), let act = c.actual {
                        minClearanceMm = min(minClearanceMm, act)
                    }
                }
                let failed = (diag.contracts + (report?.goals ?? [])).filter { !$0.passed }.map { $0.clause }
                var entry: [String: Any] = ["frame": f, "value": pVal, "passed": passed, "failed": failed,
                    "overlapping_pairs": overlaps, "pairs_sampled": diag.parts.count * (diag.parts.count-1)/2]
                if entry[paramName] == nil { entry[paramName] = pVal }
                frameLogs.append(entry)
            }

            if writeClip {
                try clip.sample(scene)
            } else if let metal {
                let pix: [UInt8]
                let started = monotonicSeconds()
                if blur > 0 {
                    let interval = blur / Double(verify ? frames - 1 : frames)
                    pix = try PathTracer.exposure(width, height, spp, transparent: false, denoise: true,
                                                  steps: exposureSteps) { sample in
                        let time = min(1, max(0, u + (sample - 0.5) * interval))
                        let state = [paramName: paramLo + (paramHi - paramLo) * time]
                        let (pose, _) = try ParameterSolver.solveIfNeeded(program: prog, initialOverrides: state)
                        return try PathTracer(pose, engine: metal, resolution: 72)
                    }
                } else {
                    pix = try metal.renderBeauty(scene: scene, width: width, height: height, spp: spp).0
                }
                gpuRenderMs += (monotonicSeconds() - started) * 1000
                if let writer {
                    try writer.append(pix,frame:f)
                } else {
                    try stdinPipe.fileHandleForWriting.write(contentsOf: Data(pix))
                }
            }
        }
        try writer?.finish()
        if writeMovie && writer == nil {
            try stdinPipe.fileHandleForWriting.close()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { throw CLIError("ffmpeg failed with status \(proc.terminationStatus)") }
        }

        if writeClip && failedFrames == 0 {
            try clip.write(output,engine:metal)
        }
        let totalMs = (monotonicSeconds() - t0) * 1000.0
        let achievedFps = gpuRenderMs == 0 ? 0.0 : DiagnosticsEngine.roundTo(Double(frames) / (gpuRenderMs / 1000.0), 1)
        let tracing = writeMovie && (initial.needsTrace || blur > 0)
        let summary: [String: Any] = [
            "renderer": writeMovie ? (tracing ? "solv3d CPU trace" : metal?.gpuName ?? "CPU") : "none",
            "render_ms": DiagnosticsEngine.roundTo(gpuRenderMs, 2), "render_fps": achievedFps,
            "ok": failedFrames == 0, "param": paramName, "frames": frames, "size": "\(width)x\(height)",
            "verified": verify, "all_pairs": allPairs, "passed_frames": passedFrames, "failed_frames": failedFrames,
            "all_frames_passed": verify && failedFrames == 0,
            "min_clearance_mm": minClearanceMm < 9000.0 ? DiagnosticsEngine.roundTo(minClearanceMm, 2) as Any : NSNull(),
            "gpu_render_ms": tracing ? 0 : DiagnosticsEngine.roundTo(gpuRenderMs, 2), "verify_ms": DiagnosticsEngine.roundTo(verifyMs, 2),
            "total_ms": DiagnosticsEngine.roundTo(totalMs, 2), "gpu_fps": tracing ? 0 : achievedFps, "mp4": writeMovie && writer == nil ? output as Any : NSNull(), "video": writeMovie ? output as Any : NSNull(),
            "clip": writeClip && failedFrames == 0 ? output as Any : NSNull(), "gpu": metal?.gpuName ?? "CPU"]
        if let outReport {
            try JSONSerialization.data(withJSONObject: ["summary": summary, "frames": frameLogs], options: [.sortedKeys])
                .write(to: URL(fileURLWithPath: outReport), options: .atomic)
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]), as: UTF8.self))
        if failedFrames > 0 { exit(2) }

    case "dataset":
        var outDir = "out/dataset"
        var count = 16
        var seed = 42
        var meshRes = 56
        var filePath: String? = nil
        var i = 1
        while i < args.count {
            let a = args[i]
            switch a {
            case "--out-dir", "-o":
                i += 1; guard i < args.count else { throw CLIError("missing --out-dir") }
                outDir = args[i]
            case "--count", "-n":
                i += 1; guard i < args.count else { throw CLIError("missing --count") }
                count = max(1, min(500, Int(args[i]) ?? 16))
            case "--seed":
                i += 1; guard i < args.count else { throw CLIError("missing --seed") }
                seed = Int(args[i]) ?? 42
            case "--res":
                i += 1; guard i < args.count else { throw CLIError("missing --res") }
                meshRes = max(24, min(128, Int(args[i]) ?? 56))
            default:
                if !a.hasPrefix("-") { filePath = a }
            }
            i += 1
        }
        guard let srcPath = filePath else { throw CLIError("missing template .s3d file") }
        let metal = try MetalEngine()
        let manifest = try DatasetFactory.generate(
            templatePath: srcPath,
            outDir: outDir,
            count: count,
            seed: seed,
            meshRes: meshRes,
            metal: metal
        )
        try printJSON(manifest)
        if manifest.accepted_count < count { exit(2) }

    case "serve":
        #if os(macOS) && !PORTABLE
        var port: UInt16 = 3333
        var filePath: String? = nil
        var i = 1
        while i < args.count {
            if args[i] == "--port", i + 1 < args.count {
                port = UInt16(args[i + 1]) ?? 3333; i += 2
            } else {
                filePath = args[i]; i += 1
            }
        }
        guard let srcPath = filePath else { throw CLIError("missing input .s3d file") }
        let metal = try MetalEngine()
        let server = LiveServer(filePath: srcPath, port: port, metal: metal)
        try server.run()
        #else
        throw CLIError("serve requires the macOS build")
        #endif

    case "bench":
        guard args.count >= 2 else { throw CLIError("usage: solv3d bench <file.s3d>") }
        let src = try loadSource(args[1])
        let metal = try MetalEngine()

        // Warmup GPU once
        let wProg = try DSLParser.parse(src, file: args[1])
        let (wScene, _) = try ParameterSolver.solveIfNeeded(program: wProg)
        _ = try metal.renderBeauty(scene: wScene, width: 256, height: 192, spp: 1)

        // Timed runs
        let tEval0 = monotonicSeconds()
        let prog = try DSLParser.parse(src, file: args[1])
        let (scene, solveRep) = try ParameterSolver.solveIfNeeded(program: prog)
        let evalMs = (monotonicSeconds() - tEval0) * 1000.0

        let tDiag0 = monotonicSeconds()
        let diag = DiagnosticsEngine.analyzeScene(scene, resolution: 26, solveReport: solveRep, startTime: tDiag0)
        let diagMs = (monotonicSeconds() - tDiag0) * 1000.0

        let (_, beautyMs) = try metal.renderBeauty(scene: scene, width: 1280, height: 720, spp: 4)
        let (_, _, _, sheetMs) = try metal.renderDiagnosticSheet(scene: scene, diagnostics: diag, panelW: 400, panelH: 300)
        let tmpGLB = NSTemporaryDirectory() + "solv3d_bench.glb"
        let (tris, _, glbMs) = try MeshExporter.exportScene(scene: scene, to: tmpGLB, metal: metal, resolution: 72)

        let res = BenchResult(
            gpu: metal.gpuName,
            metal_init_ms: DiagnosticsEngine.roundTo(metal.initMs, 2),
            parse_and_eval_ms: DiagnosticsEngine.roundTo(evalMs, 2),
            diagnostics_ms: DiagnosticsEngine.roundTo(diagMs, 2),
            gpu_beauty_1280x720_ms: DiagnosticsEngine.roundTo(beautyMs, 2),
            gpu_6view_sheet_1200x600_ms: DiagnosticsEngine.roundTo(sheetMs, 2),
            gpu_glb_export_ms: DiagnosticsEngine.roundTo(glbMs, 2),
            glb_triangles: tris,
            all_contracts_passed: diag.all_contracts_passed
        )
        try printJSON(res)

    default:
        printUsage()
    }
}

do {
    try runMain()
} catch {
    let message: [String: Any] = ["ok": false, "error": String(describing: error)]
    if let bytes = try? JSONSerialization.data(withJSONObject: message) {
        FileHandle.standardError.write(bytes + Data([10]))
    }
    exit(1)
}
