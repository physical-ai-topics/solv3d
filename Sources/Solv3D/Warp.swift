import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

/// The field is evaluated by inverse mapping. Control data is in the same
/// opcode stream for CPU sampling and Metal, with no separate buffer lifetime.
public struct Warp: Sendable {
    let bounds: AABB
    let ops: [GPUOp]
    let stepScale: Float

    // Rows store a section's center, height and radial scale.
    static func guide(_ box:AABB, rows:[Vec4]) throws -> Warp {
        guard (2...128).contains(rows.count), box.size.z > 0,
              rows.allSatisfy({ $0.w > 0 && $0.w.isFinite && $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }),
              rows[0].z <= box.min.z + 1e-7, rows.last!.z >= box.max.z - 1e-7 else {
            throw DSLError("positive scales and 2..128 sections spanning the full Z range required")
        }
        let c = box.center
        var bounds = AABB.empty
        var slope:Float = 0
        var smallest:Float = 1
        var stream = [GPUOp(opcode:.pushGuide,i0:Int32(rows.count),p0:Vec4(c.x,c.y,0,0))]
        for (i,row) in rows.enumerated() {
            if i > 0 {
                let d = row-rows[i-1]
                guard d.z > 1e-8 else { throw DSLError("curve path must increase in Z") }
                let radial = abs(d.w) * hypot(box.halfSize.x,box.halfSize.y)
                slope = max(slope, (hypot(d.x,d.y)+radial)/d.z)
            }
            smallest = min(smallest,row.w)
            let span = box.halfSize*row.w
            bounds.include(Vec3(row.x-span.x,row.y-span.y,box.min.z))
            bounds.include(Vec3(row.x+span.x,row.y+span.y,box.max.z))
            stream.append(GPUOp(opcode:.warpData,p0:row))
        }
        return Warp(bounds:bounds,ops:stream,stepScale:smallest/(1+slope))
    }

    static func cage(_ box:AABB, grid:Vec3, offsets:[Vec3]) throws -> Warp {
        guard (0..<3).allSatisfy({ (2...6).contains(grid[$0]) && grid[$0].rounded()==grid[$0] && box.size[$0]>1e-8 }),
              offsets.count == Int(grid.x*grid.y*grid.z),
              offsets.allSatisfy({$0.x.isFinite && $0.y.isFinite && $0.z.isFinite}) else {
            throw DSLError("expected 2..6 control points on each axis and one displacement per point")
        }
        let step = box.size/(grid-Vec3(repeating:1))
        let nx = Int(grid.x), ny = Int(grid.y)
        let stride = [1,nx,nx*ny]
        var bounds = AABB.empty
        var derivatives = [Vec3](repeating:.zero,count:3)
        var stream = [GPUOp(opcode:.pushCage,i0:Int32(nx),i1:Int32(ny),i2:Int32(grid.z),
                            p0:Vec4(box.min,0),p1:Vec4(Vec3(repeating:1)/step,0))]
        for (i,delta) in offsets.enumerated() {
            let id = Vec3(Float(i%nx),Float(i/nx%ny),Float(i/(nx*ny)))
            bounds.include(box.min+id*step+delta)
            for k in 0..<3 where id[k]>0 {
                let d = simd_abs(delta-offsets[i-stride[k]])/step[k]
                derivatives[k] = simd_max(derivatives[k],d)
            }
            stream.append(GPUOp(opcode:.warpData,p0:Vec4(delta,0)))
        }
        // Bound the infinity norm of the displacement Jacobian on every
        // trilinear cell. A contraction gives a unique inverse everywhere.
        let bound = (derivatives[0]+derivatives[1]+derivatives[2]).max()
        guard bound <= 0.6 else { throw DSLError("lattice gradient exceeds 0.6, reduce adjacent offsets") }
        return Warp(bounds:bounds,ops:stream,stepScale:(1-bound)/sqrt(3))
    }

    static func unguide(_ p:Vec3, _ ops:[GPUOp], _ index:Int) -> Vec3 {
        let op=ops[index]
        var row = ops[index+1].p0
        for j in 2...Int(op.i0) {
            let next = ops[index+j].p0
            if p.z <= next.z {
                row += (next-row)*clamp((p.z-row.z)/(next.z-row.z),0,1)
                break
            }
            row = next
        }
        return Vec3(op.p0.x+(p.x-row.x)/row.w,op.p0.y+(p.y-row.y)/row.w,p.z)
    }

    static func uncage(_ p:Vec3, _ ops:[GPUOp], _ index:Int) -> Vec3 {
        let op = ops[index]
        let nx = Int(op.i0), ny = Int(op.i1)
        let last = Vec3(Float(nx-1),Float(ny-1),Float(op.i2-1))
        let lo = Vec3(op.p0.x,op.p0.y,op.p0.z)
        let inv = Vec3(op.p1.x,op.p1.y,op.p1.z)
        var q=p
        for _ in 0..<28 {
            let g = simd_min(last,simd_max(.zero,(q-lo)*inv))
            let cell = simd_min(g.rounded(.down),last-Vec3(repeating:1))
            let t = g-cell
            let first = index+1+Int(cell.x)+nx*(Int(cell.y)+ny*Int(cell.z))
            func row(_ offset:Int) -> Vec4 {
                let a=ops[first+offset].p0
                return a+(ops[first+offset+1].p0-a)*t.x
            }
            func plane(_ offset:Int) -> Vec4 {
                let a=row(offset)
                return a+(row(offset+nx)-a)*t.y
            }
            let a = plane(0)
            let d = a+(plane(nx*ny)-a)*t.z
            let next = p-Vec3(d.x,d.y,d.z)
            if next == q { break }
            q=next
        }
        return q
    }
}
