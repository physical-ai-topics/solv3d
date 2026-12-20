import Foundation
import simd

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
      solv3d spec                                          Print compact language spec (~950 tokens)
      solv3d eval [--json] [--export out.glb|stl|obj|xml|urdf] [--res 72] [--set k=v] <file.s3d | ->
      solv3d diagnose --out sheet.png [--json] [--set k=v] <file.s3d | ->
      solv3d render --out img.png [--size 1280x720] [--spp 4] [--sheet s.png] [--export out.glb|xml|urdf] <file.s3d | ->
      solv3d variants --param k=lo:hi [--param k2=lo:hi] --out grid.png [--count 4] <file.s3d>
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

func runMain() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let cmd = args.first else {
        printUsage()
        return
    }

    switch cmd {
    case "spec":
        print(SpecText.full)

    case "eval", "render", "diagnose":
        var outImg: String? = nil
        var sheetImg: String? = nil
        var exports: [String] = []
        var jsonMode = (cmd == "eval")
        var width = 1024, height = 768, spp = 4, meshRes = 72
        var overrides: [String: Double] = [:]
        var filePath: String? = nil

        var i = 1
        while i < args.count {
            let a = args[i]
            switch a {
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
        let t0 = CFAbsoluteTimeGetCurrent()
        let src = try loadSource(srcPath)
        let prog = try DSLParser.parse(src)
        let (scene, solveReport) = try ParameterSolver.solveIfNeeded(program: prog, initialOverrides: overrides)
        let diag = DiagnosticsEngine.analyzeScene(scene, resolution: 26, solveReport: solveReport, startTime: t0)

        let needsGPU = (outImg != nil || sheetImg != nil || !exports.isEmpty)
        let metal = needsGPU ? try MetalEngine() : nil

        var renderMs: Double? = nil
        var sheetMs: Double? = nil
        var exportStats: [ExportStat] = []

        if let outImg, let metal {
            let (pix, ms) = try metal.renderBeauty(scene: scene, width: width, height: height, spp: spp)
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
            if ext == "xml" || ext == "urdf" {
                let tSim0 = CFAbsoluteTimeGetCurrent()
                let url = URL(fileURLWithPath: expPath)
                let stem = url.deletingPathExtension().lastPathComponent
                let stlName = "\(stem)_mesh.stl"
                let stlPath = url.deletingLastPathComponent().appendingPathComponent(stlName).path
                let (tris, verts, _) = try MeshExporter.exportScene(scene: scene, to: stlPath, metal: metal, resolution: meshRes)
                if ext == "xml" {
                    try SimExporter.exportMJCF(scene: scene, diagnostics: diag, to: expPath, stlRelativePath: stlName, bodyName: stem)
                } else {
                    try SimExporter.exportURDF(scene: scene, diagnostics: diag, to: expPath, stlRelativePath: stlName, robotName: stem)
                }
                let ms = (CFAbsoluteTimeGetCurrent() - tSim0) * 1000.0
                exportStats.append(ExportStat(path: expPath, triangles: tris, vertices: verts, export_ms: DiagnosticsEngine.roundTo(ms, 2)))
            } else {
                let (tris, verts, ms) = try MeshExporter.exportScene(scene: scene, to: expPath, metal: metal, resolution: meshRes)
                exportStats.append(ExportStat(path: expPath, triangles: tris, vertices: verts, export_ms: DiagnosticsEngine.roundTo(ms, 2)))
            }
        }

        if jsonMode {
            let result = RenderOutputJSON(
                ok: diag.ok,
                gpu: metal?.gpuName ?? "CPU",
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
                print("  - \(p.name): WT=\(p.watertight ? "ok" : "NO") comp=\(p.components) vol=\(p.volume_ml)ml size=\(p.size_mm)mm upright=\(p.stands_upright) margin=\(p.support_margin_mm)mm overhang=\(Int(p.overhang_ratio*100))% wall=\(p.min_wall_mm)mm")
            }
            for c in diag.contracts {
                print("  [\(c.passed ? "PASS" : "FAIL")] \(c.clause) (\(c.detail))")
            }
            for w in diag.warnings {
                print("  warning: \(w)")
            }
            if let ms = renderMs, let outImg { print("  rendered: \(outImg) (\(width)x\(height), \(ms)ms on \(metal?.gpuName ?? "GPU"))") }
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
        guard !paramSpecs.isEmpty else { throw CLIError("specify at least one --param name=lo:hi") }

        let t0 = CFAbsoluteTimeGetCurrent()
        let src = try loadSource(srcPath)
        let prog = try DSLParser.parse(src)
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
        let ms = DiagnosticsEngine.roundTo((CFAbsoluteTimeGetCurrent() - t0) * 1000.0, 2)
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
        let t0 = CFAbsoluteTimeGetCurrent()
        let src = try loadSource(srcPath)
        let prog = try DSLParser.parse(src)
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

        let ffmpeg = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/ffmpeg")
            ? "/opt/homebrew/bin/ffmpeg" : "/usr/local/bin/ffmpeg"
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

        let totalMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let achievedFps = DiagnosticsEngine.roundTo(Double(frames) / (gpuRenderMs / 1000.0), 1)
        print("{\"ok\":true,\"frames\":\(frames),\"size\":\"\(width)x\(height)\",\"gpu_render_ms\":\(DiagnosticsEngine.roundTo(gpuRenderMs, 2)),\"total_ms\":\(DiagnosticsEngine.roundTo(totalMs, 2)),\"gpu_fps\":\(achievedFps),\"mp4\":\"\(outMP4)\",\"gif\":\"\(outGIF ?? "")\",\"gpu\":\"\(metal.gpuName)\"}")

    case "animate":
        var outMP4 = "animate.mp4"
        var outReport: String? = nil
        var paramName = "phase"
        var paramLo = 0.0
        var paramHi = 1.0
        var frames = 72
        var fps = 30
        var width = 960, height = 720, spp = 2
        var verify = false
        var filePath: String? = nil

        var i = 1
        while i < args.count {
            let a = args[i]
            switch a {
            case "--out", "-o":
                i += 1; guard i < args.count else { throw CLIError("missing --out") }
                outMP4 = args[i]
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
            case "--verify":
                verify = true
            default:
                if !a.hasPrefix("-") { filePath = a }
            }
            i += 1
        }
        guard let srcPath = filePath else { throw CLIError("missing input .s3d file") }
        let t0 = CFAbsoluteTimeGetCurrent()
        let src = try loadSource(srcPath)
        let prog = try DSLParser.parse(src)
        let evaluator = SceneEvaluator()
        let metal = try MetalEngine()

        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: outMP4).deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let ffmpeg = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/ffmpeg")
            ? "/opt/homebrew/bin/ffmpeg" : "/usr/local/bin/ffmpeg"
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
        var verifyMs = 0.0
        var passedFrames = 0
        var failedFrames = 0
        var minClearanceMm = 9999.0
        var frameLogs: [String] = []

        for f in 0..<frames {
            let u = Double(f) / Double(frames)
            let pVal = paramLo + (paramHi - paramLo) * u
            let scene = try evaluator.evaluate(program: prog, paramOverrides: [paramName: pVal])
            guard scene.combinedNode != nil else { throw CLIError("frame \(f) has no visible parts") }

            if verify {
                let tv0 = CFAbsoluteTimeGetCurrent()
                let diag = DiagnosticsEngine.analyzeScene(scene, resolution: 20, solveReport: nil, startTime: tv0)
                verifyMs += (CFAbsoluteTimeGetCurrent() - tv0) * 1000.0
                if diag.all_contracts_passed { passedFrames += 1 } else { failedFrames += 1 }
                for c in diag.contracts {
                    if c.clause.contains("no_intersection"), let act = c.actual {
                        minClearanceMm = min(minClearanceMm, act)
                    }
                }
                let okStr = diag.all_contracts_passed ? "true" : "false"
                frameLogs.append("{\"frame\":\(f),\"\(paramName)\":\(DiagnosticsEngine.roundTo(pVal, 4)),\"passed\":\(okStr)}")
            }

            let (pix, ms) = try metal.renderBeauty(scene: scene, width: width, height: height, spp: spp)
            gpuRenderMs += ms
            stdinPipe.fileHandleForWriting.write(Data(pix))
        }
        stdinPipe.fileHandleForWriting.closeFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { throw CLIError("ffmpeg failed with status \(proc.terminationStatus)") }

        let totalMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let achievedFps = DiagnosticsEngine.roundTo(Double(frames) / (gpuRenderMs / 1000.0), 1)
        let minClrJson = minClearanceMm < 9000.0 ? "\(DiagnosticsEngine.roundTo(minClearanceMm, 2))" : "null"
        let summary = "{\"ok\":true,\"param\":\"\(paramName)\",\"frames\":\(frames),\"size\":\"\(width)x\(height)\",\"verified\":\(verify ? "true" : "false"),\"passed_frames\":\(passedFrames),\"failed_frames\":\(failedFrames),\"all_frames_passed\":\(failedFrames == 0 ? "true" : "false"),\"min_clearance_mm\":\(minClrJson),\"gpu_render_ms\":\(DiagnosticsEngine.roundTo(gpuRenderMs, 2)),\"verify_ms\":\(DiagnosticsEngine.roundTo(verifyMs, 2)),\"total_ms\":\(DiagnosticsEngine.roundTo(totalMs, 2)),\"gpu_fps\":\(achievedFps),\"mp4\":\"\(outMP4)\",\"gpu\":\"\(metal.gpuName)\"}"
        if let outReport {
            let repJSON = "{\"summary\":\(summary),\"frames\":[\(frameLogs.joined(separator: ","))]}\n"
            try repJSON.write(toFile: outReport, atomically: true, encoding: .utf8)
        }
        print(summary)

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

    case "serve":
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

    case "bench":
        guard args.count >= 2 else { throw CLIError("usage: solv3d bench <file.s3d>") }
        let src = try loadSource(args[1])
        let metal = try MetalEngine()

        // Warmup GPU once
        let wProg = try DSLParser.parse(src)
        let (wScene, _) = try ParameterSolver.solveIfNeeded(program: wProg)
        _ = try metal.renderBeauty(scene: wScene, width: 256, height: 192, spp: 1)

        // Timed runs
        let tEval0 = CFAbsoluteTimeGetCurrent()
        let prog = try DSLParser.parse(src)
        let (scene, solveRep) = try ParameterSolver.solveIfNeeded(program: prog)
        let evalMs = (CFAbsoluteTimeGetCurrent() - tEval0) * 1000.0

        let tDiag0 = CFAbsoluteTimeGetCurrent()
        let diag = DiagnosticsEngine.analyzeScene(scene, resolution: 26, solveReport: solveRep, startTime: tDiag0)
        let diagMs = (CFAbsoluteTimeGetCurrent() - tDiag0) * 1000.0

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
    let msg = "\(error)".replacingOccurrences(of: "\"", with: "\\\"")
    fputs("{\"ok\":false,\"error\":\"\(msg)\"}\n", stderr)
    exit(1)
}
