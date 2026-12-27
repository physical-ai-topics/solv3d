import Foundation

#if canImport(simd) && !PORTABLE
  import simd
#endif

enum Sketch {
  static func polar(_ r: Double, _ angle: Double) -> Vec2 {
    Vec2(Float(r * cos(angle)), Float(r * sin(angle)))
  }

  // Standard full-depth spur gear with sampled involute flanks. A short
  // radial segment joins each flank to the root when the base is larger.
  static func spur(teeth: Int, module m: Double, pressure: Double) throws -> [Vec2] {
    guard (8...96).contains(teeth), m > 0, m.isFinite, (14...25).contains(pressure) else {
      throw DSLError("gear needs 8..96 teeth, positive module and pressure angle 14..25 degrees")
    }
    let n = Double(teeth)
    let pitch = m * n / 2
    let angle = pressure * .pi / 180
    let base = pitch * cos(angle)
    let tip = pitch + m
    let root = pitch - 1.25 * m
    let first = max(base, root)
    let half = Double.pi / (2 * n) + tan(angle) - angle
    let step = 2 * Double.pi / n
    var samples = [(Double, Double)]()
    for j in 0...5 {
      let r = first + (tip - first) * Double(j) / 5
      let theta = acos(min(1, base / r))
      let offset = half - (tan(theta) - theta)
      guard offset > 0, offset < step / 2 else { throw DSLError("gear profile would overlap") }
      samples.append((r, offset))
    }
    var pts: [Vec2] = []
    for i in 0..<teeth {
      let a = Double(i) * step
      pts.append(polar(root, a - step / 2))
      if first > root { pts.append(polar(root, a - half)) }
      for (r, t) in samples { pts.append(polar(r, a - t)) }
      pts.append(polar(tip, a))
      for (r, t) in samples.reversed() { pts.append(polar(r, a + t)) }
      if first > root { pts.append(polar(root, a + half)) }
    }
    return pts
  }

  static func roundedRect(width: Float, depth: Float, radius: Float) throws -> [Vec2] {
    let x = width / 2
    let y = depth / 2
    guard x > 0, y > 0, radius >= 0, radius < min(x, y) else {
      throw DSLError("rect2d needs positive dimensions and radius below half the shorter edge")
    }
    if radius == 0 { return [Vec2(x, y), Vec2(-x, y), Vec2(-x, -y), Vec2(x, -y)] }
    var pts: [Vec2] = []
    for i in 0..<4 {
      let c = Vec2(i == 0 || i == 3 ? x - radius : radius - x, i < 2 ? y - radius : radius - y)
      for j in 0...8 { pts.append(c + polar(Double(radius), Double(i * 8 + j) * .pi / 16)) }
    }
    return pts
  }

  // Place samples at equal arc length on the original polyline. Preserve
  // both endpoints and skip consecutive duplicate source points.
  static func resample(_ path: [Vec3], count: Int) throws -> [Vec3] {
    var lengths: [Float] = [0]
    for i in 1..<path.count {
      lengths.append(lengths[i - 1] + simd_length(path[i] - path[i - 1]))
    }
    guard let total = lengths.last, total.isFinite, total > 0 else {
      throw DSLError("resample requires nonzero finite path length")
    }
    var output = [path[0]]
    var index = 1
    for i in 1..<(count - 1) {
      let target = total * (Float(i) / Float(count - 1))
      while index < path.count - 1 && lengths[index] <= target { index += 1 }
      let span = lengths[index] - lengths[index - 1]
      let t = span > 0 ? (target - lengths[index - 1]) / span : 1
      output.append(path[index - 1] + (path[index] - path[index - 1]) * t)
    }
    output.append(path[path.count - 1])
    return output
  }

  static func curve(_ controls: [Vec3], segments: Int, bezier: Bool) -> [Vec3] {
    let end = controls.count - 1
    return (0...segments).map { j -> Vec3 in
      let t = Float(j) / Float(segments)
      if bezier {
        var q = controls
        for k in 1...end {
          for i in 0...(end - k) { q[i] += (q[i + 1] - q[i]) * t }
        }
        return q[0]
      }
      let u = t * Float(end)
      let i = min(Int(u), end - 1)
      let v = u - Float(i)
      let a = controls[i]
      let b = controls[i + 1]
      let m = (b - controls[max(i - 1, 0)]) * 0.5
      let n = (controls[min(i + 2, end)] - a) * 0.5
      let linear = a + (b - a) * (v * v * (3 - 2 * v))
      let tangent = m * (1 - v) - n * v
      return linear + tangent * (v * (1 - v))
    }
  }
}
