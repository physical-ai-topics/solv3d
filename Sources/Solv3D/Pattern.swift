import Foundation

// Reuse a separated unit cell instead of resampling a large array on one coarse grid.
struct DisjointArray {
    let prototype: PartObj
    let step: Vec3
    let count: Vec3
    var copies: Int { Int(count.x) * Int(count.y) * Int(count.z) }

    func offsets() throws -> [Vec3] {
        guard copies <= 100_000 else { throw DSLError("array exceeds 100,000 export instances") }
        var positions = [Vec3]()
        positions.reserveCapacity(copies)
        let centre = (count - Vec3(repeating: 1)) * 0.5
        for z in 0..<Int(count.z) {
            for y in 0..<Int(count.y) {
                for x in 0..<Int(count.x) {
                    positions.append((Vec3(Float(x), Float(y), Float(z)) - centre) * step)
                }
            }
        }
        return positions
    }

    func diagnostics(_ d: PartDiagnostics) -> PartDiagnostics {
        let n = Double(copies)
        let span = (count - Vec3(repeating: 1)) * step * 0.5
        let variance = (count * count - Vec3(repeating: 1)) * step * step / 12
        let inertia = (0..<3).map { i -> Double in
            let moment = variance[(i+1)%3] + variance[(i+2)%3]
            return n * (d.inertia_diag[i] + d.mass_kg * Double(moment))
        }
        return PartDiagnostics(name: d.name, watertight: d.watertight, components: copies * d.components,
            volume_m3: n*d.volume_m3, volume_ml: n*d.volume_ml, mass_kg: n*d.mass_kg,
            inertia_diag: inertia, surface_area_m2: n*d.surface_area_m2,
            bbox_min: (0..<3).map { d.bbox_min[$0] - Double(span[$0]) },
            bbox_max: (0..<3).map { d.bbox_max[$0] + Double(span[$0]) },
            size_mm: (0..<3).map { d.size_mm[$0] + 2000*Double(span[$0]) },
            center_of_mass: d.center_of_mass, stands_upright: count.z == 1 && d.stands_upright,
            support_margin_mm: d.support_margin_mm, overhang_ratio: d.overhang_ratio, min_wall_mm: d.min_wall_mm)
    }
}

extension PartObj {
    var disjointArray: DisjointArray? {
        var shape = node
        while case .material(let inner, _) = shape { shape = inner }
        guard case let .repeatLinear(unit, step, count) = shape else { return nil }
        let box = unit.conservativeAABB()
        for i in 0..<3 where count[i] > 1 {
            guard box.min[i] > -step[i]/2 && box.max[i] < step[i]/2 else { return nil }
        }
        let part = PartObj(name: name, node: unit, aabb: box, isHelper: isHelper,
                           materialIndex: materialIndex, warnings: warnings)
        return DisjointArray(prototype: part, step: step, count: count)
    }
}
