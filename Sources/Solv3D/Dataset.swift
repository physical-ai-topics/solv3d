import Foundation
import CoreFoundation
#if canImport(simd) && !PORTABLE
import simd
#endif

public struct DatasetAssetEntry: Codable {
    public let id: String
    public let seed_index: Int
    public let params: [String: Double]
    public let mass_kg: Double
    public let volume_ml: Double
    public let size_mm: [Double]
    public let center_of_mass: [Double]
    public let inertia_diag: [Double]
    public let stands_upright: Bool
    public let support_margin_mm: Double
    public let min_wall_mm: Double
    public let overhang_ratio: Double
    public let contracts_passed: Bool
    public let triangles: Int
    public let files: [String: String]
}

public struct DatasetManifest: Codable {
    public let generator: String
    public let gpu: String
    public let template: String
    public let requested_count: Int
    public let accepted_count: Int
    public let rejected_count: Int
    public let rejection_reasons: [String: Int]
    public let total_ms: Double
    public let ms_per_asset: Double
    public let catalog_image: String
    public let assets: [DatasetAssetEntry]
}

/// Physical AI Synthetic Asset Factory (`solv3d dataset`)
/// Generates contract-verified, physics-ready 3D grasp objects (GLB + Watertight STL + MuJoCo MJCF + URDF + Catalog PNG).
public enum DatasetFactory {
    private static let primes = [2, 3, 5, 7, 11, 13, 17, 19, 23, 29]

    private static func halton(_ index: Int, base: Int) -> Double {
        var f = 1.0
        var r = 0.0
        var i = index
        while i > 0 {
            f /= Double(base)
            r += f * Double(i % base)
            i /= base
        }
        return r
    }

    public static func generate(
        templatePath: String,
        outDir: String,
        count: Int,
        seed: Int,
        meshRes: Int,
        metal: MetalEngine
    ) throws -> DatasetManifest {
        let t0 = CFAbsoluteTimeGetCurrent()
        let src = try String(contentsOfFile: templatePath, encoding: .utf8)
        let prog = try DSLParser.parse(src)
        let evaluator = SceneEvaluator()
        let baseScene = try evaluator.evaluate(program: prog)
        guard baseScene.links.isEmpty else { throw DSLError("dataset accepts rigid objects only") }
        let paramNames = baseScene.paramRanges.keys.sorted()

        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        var accepted: [DatasetAssetEntry] = []
        var acceptedScenes: [(EvaluatedScene, DatasetAssetEntry)] = []
        var rejectedCount = 0
        var rejectionReasons: [String: Int] = [:]

        let maxAttempts = max(count * 5, count + 20)
        var attempt = 0

        while accepted.count < count && attempt < maxAttempts {
            let sampleIdx = seed * 31 + attempt + 1
            attempt += 1

            var overrides: [String: Double] = [:]
            for (pi, name) in paramNames.enumerated() {
                if let (lo, hi) = baseScene.paramRanges[name], hi > lo {
                    let u = halton(sampleIdx, base: primes[pi % primes.count])
                    // Slight margin away from extreme endpoints for diversity
                    let val = lo + (hi - lo) * u
                    overrides[name] = DiagnosticsEngine.roundTo(val, 6)
                }
            }

            let evalStart = CFAbsoluteTimeGetCurrent()
            guard let (scene, report) = try? ParameterSolver.solveIfNeeded(program: prog, initialOverrides: overrides, meshResolution: meshRes),
                  !scene.visibleParts.isEmpty else {
                rejectedCount += 1
                rejectionReasons["eval_error", default: 0] += 1
                continue
            }

            let diag = DiagnosticsEngine.analyzeScene(scene, resolution: 26, solveReport: report, startTime: evalStart, meshResolution: meshRes, metal: metal)
            if !diag.all_contracts_passed {
                rejectedCount += 1
                for c in diag.contracts + (report?.goals ?? []) where !c.passed {
                    rejectionReasons[c.clause, default: 0] += 1
                }
                continue
            }

            let idx = accepted.count + 1
            let assetId = String(format: "asset_%03d", idx)
            let glbName = "\(assetId).glb"
            let stlName = "\(assetId).stl"
            let xmlName = "\(assetId).xml"
            let urdfName = "\(assetId).urdf"

            let glbPath = (outDir as NSString).appendingPathComponent(glbName)
            let stlPath = (outDir as NSString).appendingPathComponent(stlName)
            let xmlPath = (outDir as NSString).appendingPathComponent(xmlName)
            let urdfPath = (outDir as NSString).appendingPathComponent(urdfName)

            let tris: Int
            do {
                tris = try MeshExporter.exportScene(scene: scene, to: glbPath, metal: metal, resolution: meshRes).0
                _ = try MeshExporter.exportScene(scene: scene, to: stlPath, metal: metal, resolution: meshRes)
                guard tris <= 200_000 else { throw DSLError("MuJoCo STL exceeds face limit") }
            } catch let error as DSLError {
                for path in [glbPath, stlPath] { try? FileManager.default.removeItem(atPath: path) }
                rejectedCount += 1
                rejectionReasons[error.description, default: 0] += 1
                continue
            }
            try SimExporter.exportMJCF(scene: scene, diagnostics: diag, to: xmlPath, stlRelativePath: stlName, bodyName: assetId)
            try SimExporter.exportURDF(scene: scene, diagnostics: diag, to: urdfPath, stlRelativePath: stlName, robotName: assetId)

            let primary = diag.parts.first!
            let totalMass = diag.parts.reduce(0.0) { $0 + $1.mass_kg }
            let entry = DatasetAssetEntry(
                id: assetId,
                seed_index: sampleIdx,
                params: scene.params,
                mass_kg: DiagnosticsEngine.roundTo(totalMass, 5),
                volume_ml: primary.volume_ml,
                size_mm: primary.size_mm,
                center_of_mass: primary.center_of_mass,
                inertia_diag: primary.inertia_diag,
                stands_upright: primary.stands_upright,
                support_margin_mm: primary.support_margin_mm,
                min_wall_mm: primary.min_wall_mm,
                overhang_ratio: primary.overhang_ratio,
                contracts_passed: diag.all_contracts_passed,
                triangles: tris,
                files: [
                    "glb": glbName,
                    "stl": stlName,
                    "mjcf": xmlName,
                    "urdf": urdfName
                ]
            )
            accepted.append(entry)
            acceptedScenes.append((scene, entry))
        }

        // Render unified dataset catalog contact sheet on Metal GPU
        let catalogPath = (outDir as NSString).appendingPathComponent("catalog.png")
        let cols = accepted.count <= 4 ? 2 : (accepted.count <= 9 ? 3 : 4)
        let rows = max(1, (accepted.count + cols - 1) / cols)
        let pw = 320, ph = 260
        let totalW = cols * pw, totalH = rows * ph
        var canvas = [UInt8](repeating: 18, count: totalW * totalH * 4)

        for (i, (scene, entry)) in acceptedScenes.enumerated() {
            let (pix, _) = try metal.renderBeauty(scene: scene, width: pw, height: ph, spp: 2)
            let col = i % cols, row = i / cols
            let ox = col * pw, oy = row * ph
            for y in 0..<ph {
                let srcOff = y * pw * 4
                let dstOff = ((oy + y) * totalW + ox) * 4
                canvas.replaceSubrange(dstOff..<(dstOff + pw * 4), with: pix[srcOff..<(srcOff + pw * 4)])
            }
            let massG = Int((entry.mass_kg * 1000.0).rounded())
            let hMm = Int(entry.size_mm[2].rounded())
            PNGWriter.drawLabel(&canvas, width: totalW, height: totalH, text: "#\(String(format: "%02d", i+1)) \(massG)G H:\(hMm)MM PASS", x: ox + 6, y: oy + 6, scale: 2)
        }
        // Subtle grid dividers
        for c in 1..<cols {
            PNGWriter.drawRect(&canvas, width: totalW, height: totalH, x: c * pw - 1, y: 0, w: 2, h: totalH, r: 52, g: 64, b: 84, a: 255)
        }
        for r in 1..<rows {
            PNGWriter.drawRect(&canvas, width: totalW, height: totalH, x: 0, y: r * ph - 1, w: totalW, h: 2, r: 52, g: 64, b: 84, a: 255)
        }
        try PNGWriter.writeRGBA(canvas, width: totalW, height: totalH, to: catalogPath)

        let totalMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let manifest = DatasetManifest(
            generator: "solv3d dataset v0.2",
            gpu: metal.gpuName,
            template: templatePath,
            requested_count: count,
            accepted_count: accepted.count,
            rejected_count: rejectedCount,
            rejection_reasons: rejectionReasons,
            total_ms: DiagnosticsEngine.roundTo(totalMs, 2),
            ms_per_asset: DiagnosticsEngine.roundTo(totalMs / Double(max(accepted.count, 1)), 2),
            catalog_image: "catalog.png",
            assets: accepted
        )

        let manifestPath = (outDir as NSString).appendingPathComponent("dataset_manifest.json")
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(manifest).write(to: URL(fileURLWithPath: manifestPath))
        return manifest
    }
}
