import Foundation

/// Automatic Constraint/Objective Parameter Optimizer (`solve(v1, v2, ...) { ... }`)
/// Uses bounded Nelder-Mead simplex search over fast SDF diagnostics so the LLM specifies intent, not manual coordinates.
public enum ParameterSolver {
    public static func solveIfNeeded(
        program: Program,
        initialOverrides: [String: Double] = [:]
    ) throws -> (EvaluatedScene, SolveReport?) {
        let evaluator = SceneEvaluator()
        var scene = try evaluator.evaluate(program: program, paramOverrides: initialOverrides)
        guard !scene.solveBlocks.isEmpty else {
            return (scene, nil)
        }

        let t0 = CFAbsoluteTimeGetCurrent()
        var overrides = initialOverrides
        var totalIters = 0
        var finalLoss = 0.0
        var allVars: [String] = []

        for block in scene.solveBlocks {
            let vars = block.vars.filter { scene.params[$0] != nil }
            guard !vars.isEmpty else { continue }
            allVars.append(contentsOf: vars)

            let dim = vars.count
            let bounds: [(Double, Double)] = vars.map { scene.paramRanges[$0] ?? (0.001, 1.0) }
            let x0: [Double] = vars.map { overrides[$0] ?? scene.params[$0] ?? 0.05 }

            func clampVec(_ v: [Double]) -> [Double] {
                zip(v, bounds).map { min(max($0, $1.0), $1.1) }
            }

            func lossOf(_ xRaw: [Double]) -> Double {
                let x = clampVec(xRaw)
                var curOv = overrides
                for (i, k) in vars.enumerated() { curOv[k] = x[i] }
                guard let sc = try? evaluator.evaluate(program: program, paramOverrides: curOv) else {
                    return 1e9
                }
                // Only analyze parts referenced or visible, at fast coarse resolution (18) during optimization
                var diagMap: [String: PartDiagnostics] = [:]
                for p in sc.parts {
                    diagMap[p.name] = DiagnosticsEngine.analyzePart(p, resolution: 18)
                }
                let rels: [PairRelation] = []
                var loss = 0.0
                for clause in block.clauses {
                    loss += clausePenalty(clause, scene: sc, diagMap: diagMap, relations: rels)
                }
                // Tiny regularization to prefer smooth changes near bounds
                for (i, v) in xRaw.enumerated() {
                    if v < bounds[i].0 { loss += pow((bounds[i].0 - v) / max(bounds[i].1 - bounds[i].0, 1e-6), 2) * 100.0 }
                    if v > bounds[i].1 { loss += pow((v - bounds[i].1) / max(bounds[i].1 - bounds[i].0, 1e-6), 2) * 100.0 }
                }
                return loss
            }

            // Build initial Nelder-Mead simplex
            var simplex: [([Double], Double)] = []
            simplex.append((x0, lossOf(x0)))
            for i in 0..<dim {
                var p = x0
                let span = max(bounds[i].1 - bounds[i].0, abs(x0[i]) * 0.5 + 1e-4)
                p[i] = clampVec(p)[i] + span * 0.18
                if p[i] > bounds[i].1 { p[i] = x0[i] - span * 0.18 }
                p = clampVec(p)
                simplex.append((p, lossOf(p)))
            }

            let maxIter = min(65, 28 + dim * 16)
            for iter in 0..<maxIter {
                totalIters += 1
                simplex.sort { $0.1 < $1.1 }
                if simplex[0].1 < 1e-5 { break }

                // Centroid of all except worst
                var centroid = [Double](repeating: 0, count: dim)
                for j in 0..<dim {
                    for d in 0..<dim { centroid[d] += simplex[j].0[d] }
                }
                for d in 0..<dim { centroid[d] /= Double(dim) }

                let worst = simplex[dim]
                // Reflection
                let xr = clampVec((0..<dim).map { centroid[$0] + 1.0 * (centroid[$0] - worst.0[$0]) })
                let fr = lossOf(xr)

                if fr < simplex[0].1 {
                    // Expansion
                    let xe = clampVec((0..<dim).map { centroid[$0] + 2.0 * (xr[$0] - centroid[$0]) })
                    let fe = lossOf(xe)
                    simplex[dim] = fe < fr ? (xe, fe) : (xr, fr)
                } else if fr < simplex[dim - 1].1 {
                    simplex[dim] = (xr, fr)
                } else {
                    // Contraction
                    let xc = clampVec((0..<dim).map { centroid[$0] + 0.5 * (worst.0[$0] - centroid[$0]) })
                    let fc = lossOf(xc)
                    if fc < worst.1 {
                        simplex[dim] = (xc, fc)
                    } else {
                        // Shrink
                        let best = simplex[0].0
                        for j in 1...dim {
                            let xs = clampVec((0..<dim).map { best[$0] + 0.5 * (simplex[j].0[$0] - best[$0]) })
                            simplex[j] = (xs, lossOf(xs))
                        }
                    }
                }
                _ = iter
            }

            simplex.sort { $0.1 < $1.1 }
            let bestX = simplex[0].0
            finalLoss = simplex[0].1
            for (i, k) in vars.enumerated() {
                overrides[k] = DiagnosticsEngine.roundTo(bestX[i], 6)
            }
            scene = try evaluator.evaluate(program: program, paramOverrides: overrides)
        }

        let solveMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        var solvedMap: [String: Double] = [:]
        for v in allVars {
            if let val = scene.params[v] { solvedMap[v] = DiagnosticsEngine.roundTo(val, 6) }
        }
        let report = SolveReport(
            optimized_vars: allVars,
            solved_params: solvedMap,
            iterations: totalIters,
            final_loss: DiagnosticsEngine.roundTo(finalLoss, 6),
            converged: finalLoss < 0.02,
            solve_ms: DiagnosticsEngine.roundTo(solveMs, 2)
        )
        return (scene, report)
    }

    private static func clausePenalty(
        _ clause: ConstraintClause,
        scene: EvaluatedScene,
        diagMap: [String: PartDiagnostics],
        relations: [PairRelation]
    ) -> Double {
        if clause.op == nil {
            let res = DiagnosticsEngine.evalSingleClause(clause, scene: scene, diagMap: diagMap, relations: relations)
            if res.passed { return 0.0 }
            if let actual = res.actual, actual < 0 {
                return 10.0 + pow(-actual, 2)
            }
            return 10.0
        }
        guard let op = clause.op, let rhs = clause.rhs,
              let lv = DiagnosticsEngine.evalMetricExpr(clause.lhs, scene: scene, diagMap: diagMap, relations: relations),
              let rv = DiagnosticsEngine.evalMetricExpr(rhs, scene: scene, diagMap: diagMap, relations: relations) else {
            return 100.0
        }
        let scale = max(abs(rv), 1e-6)
        let diff = (lv - rv) / scale
        switch op {
        case .eq: return diff * diff
        case .le, .lt: return lv <= rv ? 0.0 : diff * diff * 4.0
        case .ge, .gt: return lv >= rv ? 0.0 : diff * diff * 4.0
        case .neq: return abs(diff) > 0.05 ? 0.0 : 1.0
        }
    }
}
