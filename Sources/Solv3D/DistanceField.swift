import Foundation

#if canImport(simd) && !PORTABLE
  import simd
#endif

/// Flatten simple chains of turned parts and drilled bores once, outside the
/// grid loop. Keep the general interpreter for blends and nested cutters.
struct DistanceField: Sendable {
  private struct Cylinder: Sendable {
    let origin, axis: Vec3
    let radius, halfHeight, edge: Float
    let operation: Int
  }
  private let terms: [Cylinder]
  let ops: [GPUOp]

  init(_ node: SDFNode) {
    ops = SDFCompiler.compile(node)
    var list: [Cylinder] = []
    func collect(_ n: SDFNode, _ matrix: simd_float4x4, _ op: Int) -> Bool {
      switch n {
      case .material(let c, _): return collect(c, matrix, op)
      case .transform(let c, let m, _, _): return collect(c, matrix * m, op)
      case .union(let a, let b, 0) where op == 0:
        return collect(a, matrix, 0) && collect(b, matrix, 1)
      case .subtract(let a, let b, 0) where op == 0:
        return collect(a, matrix, 0) && collect(b, matrix, 2)
      case .intersect(let a, let b, 0) where op == 0:
        return collect(a, matrix, 0) && collect(b, matrix, 3)
      case .cylinder(let r, let h, let f):
        let z = matrix.columns.2
        let t = matrix.columns.3
        let v = Vec3(z.x, z.y, z.z)
        let s = simd_length(v)
        guard s > 0 else { return false }
        list.append(
          Cylinder(
            origin: Vec3(t.x, t.y, t.z), axis: v / s,
            radius: r * s, halfHeight: h * s, edge: f * s, operation: op))
        return true
      default: return false
      }
    }
    terms = collect(node, matrix_identity_float4x4, 0) ? list : []
  }

  /// Project cylinder centers onto candidate bounding planes. A common
  /// example is a pipe with a branch that shifts the overall box center.
  func touchesPlane(_ axis: Int, _ side: Float, tolerance: Float) -> Bool {
    for c in terms.prefix(16) where c.operation != 2 {
      var point = c.origin
      point[axis] = side
      if abs(distance(point)) <= tolerance { return true }
    }
    return false
  }

  @inline(__always)
  func distance(_ p: Vec3) -> Float {
    if terms.isEmpty { return SDFEvaluator.eval(ops, p).x }
    var value = Float.infinity
    for c in terms {
      let v = p - c.origin
      let axial = simd_dot(v, c.axis)
      let r = simd_length(v - c.axis * axial) - c.radius
      let z = abs(axial) - c.halfHeight
      let distance = (r > 0 && z > 0 ? sqrt(r * r + z * z) : max(r, z)) - c.edge
      switch c.operation {
      case 2: value = max(value, -distance)
      case 3: value = max(value, distance)
      default: value = min(value, distance)
      }
    }
    return value
  }

  @inline(__always)
  func gradient(_ p: Vec3, eps: Float) -> Vec3 {
    if terms.isEmpty { return SDFEvaluator.gradient(ops, p, eps: eps) }
    let a = Vec3(eps, -eps, -eps)
    let b = Vec3(-eps, -eps, eps)
    let c = Vec3(-eps, eps, -eps)
    let d = Vec3(repeating: eps)
    let first = a * distance(p + a) + b * distance(p + b)
    let last = c * distance(p + c) + d * distance(p + d)
    let g = first + last
    let length = simd_length(g)
    return length > 1e-8 ? g / length : Vec3(0, 0, 1)
  }
}

extension DistanceField {
  // An orthogonal pipe connection has an analytic seam. The narrower
  // branch meets the run at z = sqrt(R² - y²) in the connection frame.
  // Share its samples with both skins to keep even thin walls separate.
  func pipeMesh(_ part: PartObj, resolution: Int) -> ExtractedMesh? {
    guard terms.count == 2 || terms.count == 4,
      terms[1].operation == 1, terms.allSatisfy({ $0.edge == 0 }),
      terms.dropFirst(2).allSatisfy({ $0.operation == 2 })
    else { return nil }
    let run = terms[0].radius > terms[1].radius ? terms[0] : terms[1]
    let tap = terms[0].radius > terms[1].radius ? terms[1] : terms[0]
    let x = run.axis
    let delta = tap.origin - run.origin
    let z = simd_dot(delta, tap.axis) >= 0 ? tap.axis : -tap.axis
    let y = simd_cross(z, x)
    let eps = max(run.radius * 1e-6, 1e-8)
    let center = simd_dot(delta, x)
    let height = simd_dot(delta, z) + tap.halfHeight
    guard tap.radius < run.radius, abs(simd_dot(x, z)) < 1e-6, abs(simd_dot(delta, y)) < eps,
      abs(center) + tap.radius < run.halfHeight, height > run.radius,
      abs(simd_dot(delta, z) - tap.halfHeight) < eps
    else { return nil }

    var bores: (Float, Float)?
    if terms.count == 4 {
      let a = abs(simd_dot(x, terms[2].axis)) > 0.5 ? terms[2] : terms[3]
      let b = abs(simd_dot(x, terms[2].axis)) > 0.5 ? terms[3] : terms[2]
      let offset = a.origin - run.origin
      let branch = b.origin - run.origin
      let bottom = simd_dot(branch, z) - b.halfHeight
      guard simd_length(simd_cross(a.axis, x)) < 1e-6, simd_length(simd_cross(b.axis, z)) < 1e-6,
        simd_length(simd_cross(offset, x)) < eps, simd_length(simd_cross(branch - delta, z)) < eps,
        a.halfHeight >= run.halfHeight + abs(simd_dot(offset, x)) - eps,
        simd_dot(branch, z) + b.halfHeight >= height - eps, abs(bottom) < eps,
        a.radius < run.radius, b.radius < tap.radius, b.radius < a.radius
      else { return nil }
      bores = (a.radius, b.radius)
    }

    let half = max(12, (resolution + 3) / 4 * 2)
    var positions = [Vec3]()
    var indices = [UInt32]()
    func vertex(_ axial: Float, _ side: Float, _ up: Float) -> UInt32 {
      let local = x * axial + y * side
      positions.append(run.origin + local + z * up)
      return UInt32(positions.count - 1)
    }
    func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32, _ flip: Bool) {
      if flip { indices += [a, c, b, a, d, c] } else { indices += [a, b, c, a, c, d] }
    }
    func skin(_ radius: Float, _ r: Float, inside: Bool) -> [[UInt32]] {
      let limit = asin(r / radius)
      var start = [UInt32]()
      var end = [UInt32]()
      var left = [UInt32]()
      var right = [UInt32]()
      let count = 3 * half
      for i in 0..<count {
        let theta = Float.pi * (Float(i) / Float(half) - 0.5)
        let phi =
          i <= half
          ? asin(r * sin(theta) / radius)
          : limit + (Float.pi - limit) * Float(i - half) / Float(half)
        let offset = radius * sin(phi)
        let up = radius * cos(phi)
        start.append(vertex(-run.halfHeight, offset, up))
        end.append(vertex(run.halfHeight, offset, up))
        let span: Float = (i > 0 && i < half) ? r * cos(theta) : 0
        let v = vertex(center - span, offset, up)
        left.append(v)
        right.append(span > 0 ? vertex(center + span, offset, up) : v)
      }
      for i in 0..<count {
        let j = (i + 1) % count
        quad(start[i], left[i], left[j], start[j], inside)
        quad(right[i], end[i], end[j], right[j], inside)
      }
      let seam = Array(right[0...half]) + Array(left[1..<half].reversed())
      let lip = seam.map { index -> UInt32 in
        let p = positions[Int(index)]
        positions.append(p + z * (height - simd_dot(p - run.origin, z)))
        return UInt32(positions.count - 1)
      }
      for i in seam.indices {
        let j = (i + 1) % seam.count
        quad(seam[i], seam[j], lip[j], lip[i], inside)
      }
      return [start, Array(end.reversed()), lip]
    }
    let outer = skin(run.radius, tap.radius, inside: false)
    let inner = bores.map { skin($0.0, $0.1, inside: true) }
    for (k, ring) in outer.enumerated() {
      let normal = [-x, x, z][k]
      if let hole = inner?[k] {
        for i in ring.indices {
          let j = (i + 1) % ring.count
          let a = positions[Int(ring[i])]
          let b = positions[Int(ring[j])]
          let c = positions[Int(hole[j])]
          let d = positions[Int(hole[i])]
          // Fall back if an oblique bridge across a thin annulus inverts.
          if simd_dot(simd_cross(b - a, c - a), normal) <= 0
            || simd_dot(simd_cross(c - a, d - a), normal) <= 0
          {
            return nil
          }
          quad(ring[i], ring[j], hole[j], hole[i], false)
        }
      } else {
        let pivot =
          k == 2
          ? vertex(center, 0, height) : vertex(k == 0 ? -run.halfHeight : run.halfHeight, 0, 0)
        for i in ring.indices { indices += [pivot, ring[i], ring[(i + 1) % ring.count]] }
      }
    }
    // Planar facets wherever the ring changes orientation.
    var mesh = ExtractedMesh(
      name: part.name, materialIndex: part.materialIndex, positions: positions,
      normals: Array(repeating: Vec3(0, 0, 1), count: positions.count), indices: indices)
    mesh.flatShaded = true
    return mesh.closedEdges ? mesh : nil
  }
}
