// Validate once at parse time so both interpreters can use the even-odd rule.
enum Profile {
    static func isSimple(_ points: [Vec2]) -> Bool {
        let n = points.count
        guard (3...512).contains(n), Set(points).count == n,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
        func cross(_ v: Vec2, _ w: Vec2) -> Double {
            Double(v.x)*Double(w.y) - Double(v.y)*Double(w.x)
        }
        func side(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double { cross(b-a, c-a) }
        var area = 0.0
        for i in points.indices {
            let a = points[i], b = points[(i+1)%n], c = points[(i+2)%n]
            if ((b-a)*(b-a)).sum() < 1e-14 { return false }
            if side(a,b,c) == 0 && ((b-a)*(c-b)).sum() < 0 { return false }
            area += cross(a,b)
            for j in (i+2)..<max(i+2,n) where (j+1)%n != i {
                let p = points[j], q = points[(j+1)%n]
                if max(a.x,b.x) < min(p.x,q.x) || max(p.x,q.x) < min(a.x,b.x) ||
                   max(a.y,b.y) < min(p.y,q.y) || max(p.y,q.y) < min(a.y,b.y) { continue }
                if side(a,b,p)*side(a,b,q) <= 0 && side(p,q,a)*side(p,q,b) <= 0 { return false }
            }
        }
        return abs(area) > 1e-14
    }
}
