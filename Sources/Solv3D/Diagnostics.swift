import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

public struct PartDiagnostics: Sendable, Codable {
    public let name: String
    public let watertight: Bool?
    public let components: Int
    public let volume_m3: Double
    public let volume_ml: Double
    public let mass_kg: Double
    public let inertia_diag: [Double]
    public let surface_area_m2: Double
    public let bbox_min: [Double]
    public let bbox_max: [Double]
    public let size_mm: [Double]
    public let center_of_mass: [Double]
    public let stands_upright: Bool
    public let support_margin_mm: Double
    public let overhang_ratio: Double
    public let min_wall_mm: Double
}

public struct PairRelation: Sendable, Codable {
    public let a: String
    public let b: String
    public let relation: String      // "contact", "intersecting", "near_miss", "separated"
    public let gap_mm: Double
    public let overlap_ml: Double
}

public struct ContractCheckResult: Sendable, Codable {
    public let clause: String
    public let passed: Bool
    public let actual: Double?
    public let expected: Double?
    public let detail: String
}

public struct SolveReport: Sendable, Codable {
    public let optimized_vars: [String]
    public let solved_params: [String: Double]
    public let iterations: Int
    public let final_loss: Double
    public let goals: [ContractCheckResult]
    public let converged: Bool
    public let solve_ms: Double
}

public struct SceneDiagnosticsReport: Sendable, Codable {
    public let ok: Bool
    public let all_contracts_passed: Bool
    public let eval_ms: Double
    public let params: [String: Double]
    public let solve: SolveReport?
    public let parts: [PartDiagnostics]
    public let relations: [PairRelation]
    public let contracts: [ContractCheckResult]
    public let warnings: [String]
}

public enum DiagnosticsEngine {
    public static func analyzePart(_ part: PartObj, resolution: Int = 28, densityKgM3: Double = 1200.0, meshResolution: Int? = nil, metal: MetalEngine? = nil) -> PartDiagnostics {
        if let pattern = part.disjointArray {
            return pattern.diagnostics(analyzePart(pattern.prototype, resolution: resolution, densityKgM3: densityKgM3, meshResolution: meshResolution, metal: metal))
        }
        if let p = Prism.make(part.node, segments: 96),
           let metrics = p.properties(part, density: densityKgM3, meshResolution: meshResolution) {
            return metrics
        }
        let fieldEvaluator = DistanceField(part.node)
        let bb = part.aabb
        let pad = max(simd_length(bb.size) * 0.04, 1e-4)
        let box = bb.expanded(by: pad)
        let n = max(12, resolution)
        let step = box.size / Float(n)
        let cellVol = Double(step.x) * Double(step.y) * Double(step.z)
        let hDiag = simd_length(step) * 0.5

        var insideCount = 0
        var comSum = SIMD3<Double>(0, 0, 0)
        var insidePts: [SIMD3<Double>] = []
        insidePts.reserveCapacity(n * n * n / 4)
        var gridInside = [UInt8](repeating: 0, count: n * n * n)

        var surfaceCandidates: [(Vec3, Float)] = []
        surfaceCandidates.reserveCapacity(n * n * 4)

        var minZ: Float = Float.infinity
        var actualMin = Vec3(repeating: Float.infinity)
        var actualMax = Vec3(repeating: -Float.infinity)

        let field = CPUGrid.map(n*n*n) { idx in
            let cell = Vec3(Float(idx % n), Float(idx / n % n), Float(idx / (n*n)))
            let p = box.min + (cell + Vec3(repeating: 0.5)) * step
            return fieldEvaluator.distance(p)
        }
        for iz in 0..<n {
            let z = box.min.z + (Float(iz) + 0.5) * step.z
            for iy in 0..<n {
                let y = box.min.y + (Float(iy) + 0.5) * step.y
                for ix in 0..<n {
                    let x = box.min.x + (Float(ix) + 0.5) * step.x
                    let p = Vec3(x, y, z)
                    let d = field[(iz * n + iy) * n + ix]
                    if d <= 0 {
                        insideCount += 1
                        let dp = SIMD3<Double>(Double(x), Double(y), Double(z))
                        comSum += dp
                        insidePts.append(dp)
                        gridInside[(iz * n + iy) * n + ix] = 1
                        minZ = min(minZ, z)
                        actualMin = simd_min(actualMin, p)
                        actualMax = simd_max(actualMax, p)
                    }
                    if abs(d) <= hDiag * 0.9 {
                        surfaceCandidates.append((p,d))
                    }
                }
            }
        }

        if insideCount == 0 {
            return PartDiagnostics(
                name: part.name,
                watertight: false,
                components: 0,
                volume_m3: 0,
                volume_ml: 0,
                mass_kg: 0,
                inertia_diag: [1e-6, 1e-6, 1e-6],
                surface_area_m2: 0,
                bbox_min: [Double(bb.min.x), Double(bb.min.y), Double(bb.min.z)],
                bbox_max: [Double(bb.max.x), Double(bb.max.y), Double(bb.max.z)],
                size_mm: [Double(bb.size.x * 1000), Double(bb.size.y * 1000), Double(bb.size.z * 1000)],
                center_of_mass: [Double(bb.center.x), Double(bb.center.y), Double(bb.center.z)],
                stands_upright: false,
                support_margin_mm: -100,
                overhang_ratio: 0,
                min_wall_mm: 0
            )
        }

        let candidates = surfaceCandidates
        let surfacePoints = CPUGrid.map(candidates.count) { index in
            let (p,d) = candidates[index]
            let g = fieldEvaluator.gradient(p, eps: max(step.x * 0.25, 1e-4))
            return (p - g * d, g)
        }
        for (sp, _) in surfacePoints {
            actualMin = simd_min(actualMin, sp)
            actualMax = simd_max(actualMax, sp)
        }
        let vol = Double(insideCount) * cellVol
        let mass = max(vol * densityKgM3, 1e-5)
        let com = comSum / Double(insideCount)
        let dm = mass / Double(insideCount)
        var ixx = 0.0, iyy = 0.0, izz = 0.0
        for pt in insidePts {
            let r = pt - com
            ixx += dm * (r.y * r.y + r.z * r.z)
            iyy += dm * (r.x * r.x + r.z * r.z)
            izz += dm * (r.x * r.x + r.y * r.y)
        }
        ixx = max(ixx, 1e-7); iyy = max(iyy, 1e-7); izz = max(izz, 1e-7)

        // Connected components via BFS on inside voxels
        let components = countComponents(grid: gridInside, n: n)

        // Surface area estimate from voxel faces (Crofton / marching area approximation)
        var boundaryFaces = 0
        let areaXY = Double(step.x) * Double(step.y)
        let areaYZ = Double(step.y) * Double(step.z)
        let areaXZ = Double(step.x) * Double(step.z)
        var areaSum = 0.0
        for iz in 0..<n {
            for iy in 0..<n {
                for ix in 0..<n {
                    let idx = (iz * n + iy) * n + ix
                    if gridInside[idx] == 0 { continue }
                    if ix == 0 || gridInside[idx - 1] == 0 { areaSum += areaYZ; boundaryFaces += 1 }
                    if ix == n - 1 || gridInside[idx + 1] == 0 { areaSum += areaYZ; boundaryFaces += 1 }
                    if iy == 0 || gridInside[idx - n] == 0 { areaSum += areaXZ; boundaryFaces += 1 }
                    if iy == n - 1 || gridInside[idx + n] == 0 { areaSum += areaXZ; boundaryFaces += 1 }
                    if iz == 0 || gridInside[idx - n * n] == 0 { areaSum += areaXY; boundaryFaces += 1 }
                    if iz == n - 1 || gridInside[idx + n * n] == 0 { areaSum += areaXY; boundaryFaces += 1 }
                }
            }
        }
        // Voxel face area overestimates smooth surfaces by ~1.5x (Cauchy's theorem)
        let surfArea = areaSum * (2.0 / 3.0)

        // Stability check: collect bottom contact footprint points (within 1.8 * step.z of actualMin.z)
        let zTol = max(step.z * 1.8, 0.0025)
        var footPts: [SIMD2<Double>] = []
        var overhangCount = 0
        var nonBottomSurface = 0

        for (sp, nrm) in surfacePoints {
            if sp.z <= actualMin.z + zTol && nrm.z < -0.2 {
                footPts.append(SIMD2<Double>(Double(sp.x), Double(sp.y)))
            } else if sp.z > actualMin.z + zTol {
                nonBottomSurface += 1
                if nrm.z < -0.7071 { // steeper than 45 degrees overhang
                    overhangCount += 1
                }
            }
        }
        // Fallback: also include bottom inside voxels in footprint
        if footPts.count < 3 {
            for iy in 0..<n {
                for ix in 0..<n {
                    for iz in 0..<min(2, n) {
                        if gridInside[(iz * n + iy) * n + ix] != 0 {
                            let x = Double(box.min.x + (Float(ix) + 0.5) * step.x)
                            let y = Double(box.min.y + (Float(iy) + 0.5) * step.y)
                            footPts.append(SIMD2<Double>(x, y))
                        }
                    }
                }
            }
        }

        let comXY = SIMD2<Double>(com.x, com.y)
        let marginM = supportPolygonMargin(points: footPts, query: comXY)
        let stands = marginM >= -0.0005

        // Estimate minimum wall thickness by probing inward along -normal on subsampled surface points
        var minWall: Float = Float.infinity
        let probeStride = max(1, surfacePoints.count / 96)
        let maxProbe = simd_length(bb.size)
        for i in stride(from: 0, to: surfacePoints.count, by: probeStride) {
            let (sp, nrm) = surfacePoints[i]
            let start = sp - nrm * max(step.x * 0.35, 0.0008)
            if fieldEvaluator.distance(start) > 0 { continue }
            var t: Float = max(step.x * 0.35, 0.0008)
            for _ in 0..<18 {
                let q = sp - nrm * t
                let d = fieldEvaluator.distance(q)
                if d >= -1e-4 {
                    if t > 0.0004 { minWall = min(minWall, t) }
                    break
                }
                t += max(-d * 0.85, 0.0006)
                if t > maxProbe { break }
            }
        }
        if !minWall.isFinite { minWall = min(bb.size.x, min(bb.size.y, bb.size.z)) }

        let overhangRatio = nonBottomSurface > 0 ? Double(overhangCount) / Double(nonBottomSurface) : 0.0
        // A first-order projection at a CSG seam can overshoot a bounding
        // plane. Never let it enlarge the declared conservative envelope.
        let envelope = part.node.conservativeAABB()
        let fMin = simd_max(envelope.min, simd_min(bb.min, actualMin))
        let fMax = simd_min(envelope.max, simd_max(bb.max, actualMax))
        let sz = fMax - fMin

        return PartDiagnostics(
            name: part.name,
            watertight: meshResolution.map { res in
                // Extraction requires a nonempty mesh with exactly two opposite faces per edge.
                (try? MeshExporter.extractMesh(part: part, metal: metal, resolution: res)) != nil
            },
            components: components,
            volume_m3: roundTo(vol, 9),
            volume_ml: roundTo(vol * 1e6, 3),
            mass_kg: roundTo(mass, 5),
            inertia_diag: [roundTo(ixx, 8), roundTo(iyy, 8), roundTo(izz, 8)],
            surface_area_m2: roundTo(surfArea, 6),
            bbox_min: [roundTo(Double(fMin.x), 5), roundTo(Double(fMin.y), 5), roundTo(Double(fMin.z), 5)],
            bbox_max: [roundTo(Double(fMax.x), 5), roundTo(Double(fMax.y), 5), roundTo(Double(fMax.z), 5)],
            size_mm: [roundTo(Double(sz.x * 1000), 2), roundTo(Double(sz.y * 1000), 2), roundTo(Double(sz.z * 1000), 2)],
            center_of_mass: [roundTo(com.x, 5), roundTo(com.y, 5), roundTo(com.z, 5)],
            stands_upright: stands,
            support_margin_mm: roundTo(marginM * 1000.0, 2),
            overhang_ratio: roundTo(overhangRatio, 3),
            min_wall_mm: roundTo(Double(minWall * 1000.0), 2)
        )
    }

    public static func analyzePair(_ a: PartObj, _ b: PartObj) -> PairRelation {
        let aabbDist = a.aabb.distanceTo(b.aabb)
        if aabbDist > 0.025 {
            return PairRelation(a: a.name, b: b.name, relation: "separated", gap_mm: roundTo(Double(aabbDist * 1000), 2), overlap_ml: 0)
        }
        let opsA = SDFCompiler.compile(a.node)
        let opsB = SDFCompiler.compile(b.node)

        // Sample the intersection itself. Padding a thin overlap can skip it entirely.
        let lo = simd_max(a.aabb.min, b.aabb.min)
        let hi = simd_min(a.aabb.max, b.aabb.max)
        let sampleBox = AABB(min: simd_min(lo, hi), max: simd_max(lo, hi))
        let n = 21 // include the centre even for a sub-millimetre overlap
        let step = sampleBox.size / Float(n)
        let epsilon: Float = 1e-6 // 1 micron numerical tolerance in scene metres
        let cellVol = Double(step.x) * Double(step.y) * Double(step.z)

        var overlapCells = 0
        var minGap: Float = Float.infinity
        var maxPenetration: Float = 0

        for iz in 0..<n {
            let z = sampleBox.min.z + (Float(iz) + 0.5) * step.z
            for iy in 0..<n {
                let y = sampleBox.min.y + (Float(iy) + 0.5) * step.y
                for ix in 0..<n {
                    let x = sampleBox.min.x + (Float(ix) + 0.5) * step.x
                    let p = Vec3(x, y, z)
                    let da = SDFEvaluator.eval(opsA, p).x
                    let db = SDFEvaluator.eval(opsB, p).x
                    if da < -epsilon && db < -epsilon {
                        overlapCells += 1
                        maxPenetration = max(maxPenetration, min(-da, -db))
                    }
                    // Sampled separation at p: max(da, 0) + max(db, 0)
                    let gap = max(da, 0) + max(db, 0)
                    minGap = min(minGap, gap)
                }
            }
        }

        let overlapMl = Double(overlapCells) * cellVol * 1e6
        if overlapCells > 0 {
            return PairRelation(
                a: a.name, b: b.name,
                relation: "intersecting",
                gap_mm: roundTo(-Double(maxPenetration * 1000), 5),
                overlap_ml: roundTo(overlapMl, 4)
            )
        }
        if minGap <= epsilon * 2 {
            return PairRelation(a: a.name, b: b.name, relation: "contact", gap_mm: 0.0, overlap_ml: 0)
        }
        if minGap <= 0.008 {
            return PairRelation(a: a.name, b: b.name, relation: "near_miss", gap_mm: roundTo(Double(minGap * 1000), 5), overlap_ml: 0)
        }
        return PairRelation(a: a.name, b: b.name, relation: "separated", gap_mm: roundTo(Double(minGap * 1000), 5), overlap_ml: 0)
    }

    public static func analyzeScene(_ scene: EvaluatedScene, resolution: Int = 26, solveReport: SolveReport? = nil, startTime: Double, meshResolution: Int = 72, metal: MetalEngine? = nil) -> SceneDiagnosticsReport {
        let checked = Set(scene.ensuresClauses.filter { $0.checksMesh }.flatMap { $0.partNames })
        let vis = scene.visibleParts
        let partDiags = vis.map { p -> PartDiagnostics in
            let rho = scene.density(of: p)
            return analyzePart(p, resolution: resolution, densityKgM3: rho, meshResolution: checked.contains(p.name) ? meshResolution : nil, metal: metal)
        }
        var diagMap: [String: PartDiagnostics] = [:]
        for d in partDiags { diagMap[d.name] = d }
        let required = Set(scene.ensuresClauses.flatMap { $0.partNames })
        for p in scene.parts where p.isHelper && required.contains(p.name) {
            diagMap[p.name] = analyzePart(p, resolution: resolution, densityKgM3: scene.density(of: p), meshResolution: checked.contains(p.name) ? meshResolution : nil, metal: metal)
        }

        var relations: [PairRelation] = []
        var warnings = scene.warnings
        for i in 0..<vis.count {
            for j in (i + 1)..<vis.count {
                let rel = analyzePair(vis[i], vis[j])
                if rel.relation != "separated" {
                    relations.append(rel)
                }
                if rel.relation == "near_miss" {
                    warnings.append("parts '\(rel.a)' and '\(rel.b)' almost touch (gap \(rel.gap_mm) mm); use attach() / rest_on() or move one")
                }
            }
        }
        for d in partDiags {
            if d.components > 1 {
                warnings.append("part '\(d.name)' has \(d.components) disconnected pieces")
            }
            if d.watertight == false {
                warnings.append("part '\(d.name)' is empty or not watertight")
            }
        }

        // Evaluate Rattle-style ensures contracts
        let contracts = evaluateContracts(scene: scene, diagMap: diagMap, relations: relations)
        let allPassed = contracts.allSatisfy { $0.passed } && (solveReport?.converged ?? true)
        let elapsedMs = (monotonicSeconds() - startTime) * 1000.0

        return SceneDiagnosticsReport(
            ok: allPassed,
            all_contracts_passed: allPassed,
            eval_ms: roundTo(elapsedMs, 2),
            params: scene.params,
            solve: solveReport,
            parts: partDiags,
            relations: relations,
            contracts: contracts,
            warnings: warnings
        )
    }

    // MARK: - Contract Evaluator (used by both `ensures` and `solve`)

    public static func evaluateContracts(
        scene: EvaluatedScene,
        diagMap: [String: PartDiagnostics],
        relations: [PairRelation]
    ) -> [ContractCheckResult] {
        var results: [ContractCheckResult] = []
        for clause in scene.ensuresClauses {
            results.append(evalSingleClause(clause, scene: scene, diagMap: diagMap, relations: relations))
        }
        return results
    }

    public static func evalSingleClause(
        _ clause: ConstraintClause,
        scene: EvaluatedScene,
        diagMap: [String: PartDiagnostics],
        relations: [PairRelation]
    ) -> ContractCheckResult {
        // Predicate form (no comparison operator)
        if clause.op == nil {
            if case let .call(name, args, _) = clause.lhs {
                switch name {
                case "watertight":
                    if let pName = identName(args.first?.value), let d = diagMap[pName] {
                        return ContractCheckResult(clause: clause.text, passed: d.watertight == true && d.components >= 1, actual: d.watertight == true ? 1 : 0, expected: 1, detail: d.watertight == true ? "ok" : "part '\(pName)' is empty/non-watertight")
                    }
                case "stands_upright", "stable":
                    if let pName = identName(args.first?.value), let d = diagMap[pName] {
                        return ContractCheckResult(clause: clause.text, passed: d.stands_upright, actual: d.support_margin_mm, expected: 0, detail: "support_margin=\(d.support_margin_mm)mm")
                    }
                case "no_intersection":
                    if args.count == 2, let a = identName(args[0].value), let b = identName(args[1].value), a != b {
                        let rel = findRel(a, b, in: relations, scene: scene)
                        let pass = ["contact", "near_miss", "separated"].contains(rel.relation)
                        return ContractCheckResult(clause: clause.text, passed: pass, actual: rel.gap_mm, expected: 0, detail: "relation=\(rel.relation), gap=\(rel.gap_mm)mm")
                    }
                case "contact":
                    if args.count == 2, let a = identName(args[0].value), let b = identName(args[1].value), a != b {
                        let rel = findRel(a, b, in: relations, scene: scene)
                        let pass = rel.relation == "contact"
                        return ContractCheckResult(clause: clause.text, passed: pass, actual: rel.gap_mm, expected: 0, detail: "relation=\(rel.relation), gap=\(rel.gap_mm)mm")
                    }
                default: break
                }
            }
            return ContractCheckResult(clause: clause.text, passed: false, actual: nil, expected: nil, detail: "unknown predicate '\(clause.text)'")
        }

        guard let op = clause.op, let rhsExpr = clause.rhs else {
            return ContractCheckResult(clause: clause.text, passed: false, actual: nil, expected: nil, detail: "malformed clause")
        }
        guard let lv = evalMetricExpr(clause.lhs, scene: scene, diagMap: diagMap, relations: relations),
              let rv = evalMetricExpr(rhsExpr, scene: scene, diagMap: diagMap, relations: relations) else {
            return ContractCheckResult(clause: clause.text, passed: false, actual: nil, expected: nil, detail: "failed to evaluate metric expression")
        }

        let tol = max(abs(rv) * 0.035, 1e-6) // 3.5% numerical voxel tolerance for equality checks
        let passed: Bool
        switch op {
        case .eq: passed = abs(lv - rv) <= tol
        case .neq: passed = abs(lv - rv) > tol
        case .lt: passed = lv < rv
        case .le: passed = lv <= rv + tol * 0.2
        case .gt: passed = lv > rv
        case .ge: passed = lv >= rv - tol * 0.2
        }
        return ContractCheckResult(
            clause: clause.text,
            passed: passed,
            actual: roundTo(lv, 7),
            expected: roundTo(rv, 7),
            detail: String(format: "actual=%.6g %@ expected=%.6g", lv, op.rawValue, rv)
        )
    }

    public static func evalMetricExpr(
        _ expr: Expr,
        scene: EvaluatedScene,
        diagMap: [String: PartDiagnostics],
        relations: [PairRelation]
    ) -> Double? {
        switch expr {
        case let .number(v, _): return v
        case let .ident(name, _):
            return scene.params[name]
        case let .unary(op, e, _):
            guard let v = evalMetricExpr(e, scene: scene, diagMap: diagMap, relations: relations) else { return nil }
            return op == "-" ? -v : v
        case let .binary(op, l, r, _):
            guard let a = evalMetricExpr(l, scene: scene, diagMap: diagMap, relations: relations),
                  let b = evalMetricExpr(r, scene: scene, diagMap: diagMap, relations: relations) else { return nil }
            switch op {
            case "+": return a + b
            case "-": return a - b
            case "*": return a * b
            case "/": return abs(b) > 1e-12 ? a / b : nil
            default: return nil
            }
        case let .call(name, args, _):
            switch name {
            case "volume":
                guard let pn = identName(args.first?.value), let d = diagMap[pn] else { return nil }
                return d.volume_m3
            case "mass":
                guard let pn = identName(args.first?.value), let d = diagMap[pn] else { return nil }
                return d.mass_kg
            case "surface_area", "area":
                guard let pn = identName(args.first?.value), let d = diagMap[pn] else { return nil }
                return d.surface_area_m2
            case "height":
                guard let pn = identName(args.first?.value), let p = scene.partsByName[pn] else { return nil }
                return Double(p.aabb.size.z)
            case "width":
                guard let pn = identName(args.first?.value), let p = scene.partsByName[pn] else { return nil }
                return Double(p.aabb.size.x)
            case "depth":
                guard let pn = identName(args.first?.value), let p = scene.partsByName[pn] else { return nil }
                return Double(p.aabb.size.y)
            case "overhang":
                guard let pn = identName(args.first?.value), let d = diagMap[pn] else { return nil }
                return d.overhang_ratio
            case "min_wall":
                guard let pn = identName(args.first?.value), let d = diagMap[pn] else { return nil }
                return d.min_wall_mm / 1000.0
            case "support_margin":
                guard let pn = identName(args.first?.value), let d = diagMap[pn] else { return nil }
                return d.support_margin_mm / 1000.0
            case "components":
                guard let pn = identName(args.first?.value), let d = diagMap[pn] else { return nil }
                return Double(d.components)
            case "clearance", "gap":
                guard args.count >= 2, let a = identName(args[0].value), let b = identName(args[1].value) else { return nil }
                let rel = findRel(a, b, in: relations, scene: scene)
                return rel.relation == "unknown" ? nil : rel.gap_mm / 1000.0
            case "com_z":
                guard let pn = identName(args.first?.value), let d = diagMap[pn] else { return nil }
                return d.center_of_mass[2]
            default:
                return nil
            }
        case let .member(obj, mem, _):
            if let pn = identName(obj), let p = scene.partsByName[pn] {
                switch mem {
                case "height": return Double(p.aabb.size.z)
                case "width": return Double(p.aabb.size.x)
                case "depth": return Double(p.aabb.size.y)
                default: return nil
                }
            }
            return nil
        default:
            return nil
        }
    }

    private static func findRel(_ a: String, _ b: String, in relations: [PairRelation], scene: EvaluatedScene) -> PairRelation {
        if let found = relations.first(where: { ($0.a == a && $0.b == b) || ($0.a == b && $0.b == a) }) {
            return found
        }
        if let pa = scene.partsByName[a], let pb = scene.partsByName[b] {
            return analyzePair(pa, pb)
        }
        return PairRelation(a: a, b: b, relation: "unknown", gap_mm: 0, overlap_ml: 0)
    }

    private static func identName(_ e: Expr?) -> String? {
        if case let .ident(n, _) = e { return n }
        return nil
    }

    // MARK: - Helpers (Connected Components & 2D Convex Hull Support Margin)

    private static func countComponents(grid: [UInt8], n: Int) -> Int {
        var visited = [UInt8](repeating: 0, count: grid.count)
        var components = 0
        var queue = [Int]()
        queue.reserveCapacity(1024)
        let n2 = n * n

        for idx in 0..<grid.count {
            if grid[idx] == 0 || visited[idx] != 0 { continue }
            components += 1
            visited[idx] = 1
            queue.removeAll(keepingCapacity: true)
            queue.append(idx)
            var head = 0
            while head < queue.count {
                let cur = queue[head]; head += 1
                let iz = cur / n2
                let rem = cur % n2
                let iy = rem / n
                let ix = rem % n
                let neighbors = [
                    ix > 0 ? cur - 1 : -1,
                    ix + 1 < n ? cur + 1 : -1,
                    iy > 0 ? cur - n : -1,
                    iy + 1 < n ? cur + n : -1,
                    iz > 0 ? cur - n2 : -1,
                    iz + 1 < n ? cur + n2 : -1
                ]
                for nb in neighbors where nb >= 0 {
                    if grid[nb] != 0 && visited[nb] == 0 {
                        visited[nb] = 1
                        queue.append(nb)
                    }
                }
            }
        }
        return components
    }

    static func supportPolygonMargin(points: [SIMD2<Double>], query: SIMD2<Double>) -> Double {
        guard points.count >= 3 else { return -0.05 }
        let hull = convexHull2D(points)
        guard hull.count >= 3 else { return -0.05 }
        var minSignedDist = Double.infinity
        for i in 0..<hull.count {
            let a = hull[i]
            let b = hull[(i + 1) % hull.count]
            let e = b - a
            let len = hypot(e.x, e.y)
            if len < 1e-10 { continue }
            // CCW hull: inward normal is (-e.y, e.x) / len
            let signedDist = ((query.x - a.x) * (-e.y) + (query.y - a.y) * e.x) / len
            minSignedDist = min(minSignedDist, signedDist)
        }
        return minSignedDist.isFinite ? minSignedDist : -0.05
    }

    private static func convexHull2D(_ pts: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let sorted = pts.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        if sorted.count <= 2 { return sorted }
        func cross(_ o: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [SIMD2<Double>] = []
        for p in sorted {
            while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 {
                lower.removeLast()
            }
            lower.append(p)
        }
        var upper: [SIMD2<Double>] = []
        for p in sorted.reversed() {
            while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 {
                upper.removeLast()
            }
            upper.append(p)
        }
        lower.removeLast()
        upper.removeLast()
        return lower + upper
    }

    public static func roundTo(_ x: Double, _ places: Int) -> Double {
        let m = pow(10.0, Double(places))
        return (x * m).rounded() / m
    }
}

extension EvaluatedScene {
    func density(of part: PartObj) -> Double {
        MaterialDef.defaultDensity(for: materials[Int(part.materialIndex)].name)
    }
}
