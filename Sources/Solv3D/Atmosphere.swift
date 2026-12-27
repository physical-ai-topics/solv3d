import Foundation
import Surface

#if canImport(simd) && !PORTABLE
    import simd
#endif

struct Weather: Sendable {
    struct Precipitation: Sendable {
        let count: Int
        let size, speed: Float
    }
    var map: URL?
    var intensity: Float = 1
    var rotation: Float = 0
    var sun: Vec3?
    var haze: Float = 2
    var fog: Float = 0
    var tint = Vec3(0.57, 0.67, 0.78)
    var wind = Vec3.zero
    var time: Float = 0
    var rain, snow: Precipitation?
    var wet: Float = 0
    var active: Bool { map != nil || sun != nil || fog > 0 || rain != nil || snow != nil }
}

/// Equirectangular RGBE in linear space. Latitude is clamped at the
/// poles and longitude wraps, including both taps of the seam filter.
struct RadianceMap: Sendable {
    let pixels: [Float]
    let width, height: Int
    init(_ url: URL) throws {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let n = info.fileSize, (1...67_108_864).contains(n) else {
            throw DSLError("expected a Radiance HDR file up to 64 MiB")
        }
        let bytes = try Data(contentsOf: url)
        var w: Int32 = 0
        var h: Int32 = 0
        guard bytes.count <= 67_108_864,
            let data = bytes.withUnsafeBytes({ raw in
                surface_hdr(raw.bindMemory(to: UInt8.self).baseAddress, Int32(raw.count), &w, &h)
            })
        else { throw DSLError("invalid or oversized Radiance HDR panorama") }
        defer { surface_free(data) }
        width = Int(w)
        height = Int(h)
        guard w == 2 * h else { throw DSLError("expected a 2:1 equirectangular HDR panorama") }
        pixels = Array(UnsafeBufferPointer(start: data, count: width * height * 3))
    }
    func sample(_ dir: Vec3, rotation: Float) -> Vec3 {
        let u = (atan2(dir.y, dir.x) - rotation) / (2 * .pi) + 0.5
        let x = (u - floor(u)) * Float(width) - 0.5
        let y = acos(clamp(dir.z, -1, 1)) / .pi * Float(height) - 0.5
        let i = Int(floor(x))
        let j = Int(floor(y))
        func at(_ a: Int, _ b: Int) -> Vec3 {
            let k = (min(height - 1, max(0, b)) * width + (a + width) % width) * 3
            return Vec3(pixels[k], pixels[k + 1], pixels[k + 2])
        }
        let f = x - Float(i)
        return mix(mix(at(i, j), at(i + 1, j), f), mix(at(i, j + 1), at(i + 1, j + 1), f), y - Float(j))
    }
}

extension Weather {
    var sunlight: Vec3 {
        let z = sun?.z ?? 1
        let mass = 1 / max(0.07, z)
        return Vec3(exp(-0.022 * mass), exp(-0.06 * mass), exp(-0.14 * mass)) * intensity
    }
    // Single scattering approximation with Rayleigh and forward Mie lobes.
    func sky(_ d: Vec3, _ sun: Vec3) -> Vec3 {
        let mu = clamp(simd_dot(d, sun), -1, 1)
        let rayleigh = 0.75 * (1 + mu * mu)
        let g: Float = 0.76
        let mie = (1 - g * g) / pow(1 + g * g - 2 * g * mu, 1.5)
        let depth = 1 / max(0.06, d.z + 0.08)
        let aerosol = haze * 0.015
        var color = Vec3.zero
        let light = sunlight
        for k in 0...2 {
            let b = Vec3(0.065, 0.14, 0.31)[k]
            let optical = b + aerosol
            color[k] = light[k] * (1 - exp(-depth * optical)) * (b * rayleigh + aerosol * mie) / optical
        }
        if mu > 0.999989 { color += light * 60 }
        return mix(light * 0.13, color, clamp(1 + d.z * 8, 0, 1))
    }
}

struct Strands: Codable, Sendable, Equatable {
    let length, density, width, curl: Float
    let grass: Bool
    let seed: UInt32
}

/// Render-only triangles enter the same BVH as the substrate, so they
/// receive shadows and appear in reflections without affecting CAD checks.
struct Scatter {
    private var state: UInt32
    private var mesh: ExtractedMesh
    init(_ material: Int32, seed: UInt32) {
        state = seed
        mesh = ExtractedMesh(name: "fibres", materialIndex: material, positions: [], normals: [], indices: [])
    }
    private mutating func random() -> Float {
        state = state &* 1_664_525 &+ 1_013_904_223
        return Float(state >> 8) / 16_777_216
    }
    private mutating func strip(_ a: Vec3, _ b: Vec3, _ side: Vec3, _ normal: Vec3, _ taper: Float) {
        let index = UInt32(mesh.positions.count)
        mesh.positions += [a - side, a + side, b + side * taper, b - side * taper]
        mesh.normals += [normal, normal, normal, normal]
        mesh.indices += [index, index + 1, index + 2, index, index + 2, index + 3]
    }
    // Density in strands per square metre. Choose roots uniformly by
    // triangle area, with stochastic rounding for fractional counts.
    mutating func grow(
        _ fur: Strands, on source: ExtractedMesh, rest: ExtractedMesh, weather: Weather, budget: Int
    ) throws
        -> ExtractedMesh
    {
        let wind = weather.wind
        var total = 0
        for k in stride(from: 0, to: source.indices.count, by: 3) {
            let i = Int(source.indices[k])
            let j = Int(source.indices[k + 1])
            let m = Int(source.indices[k + 2])
            let a = source.positions[i]
            let ab = source.positions[j] - a
            let ac = source.positions[m] - a
            let cross = simd_cross(ab, ac)
            let n = unit(cross)
            // Choose roots in bind space to avoid flicker as triangles stretch.
            let ref = rest.positions[i]
            let area = simd_cross(rest.positions[j] - ref, rest.positions[m] - ref)
            if fur.grass && unit(area).z < 0.65 { continue }
            let expected = simd_length(area) * 0.5 * fur.density
            guard expected.isFinite, expected <= 100000 else { throw DSLError("strand density too high") }
            let count = Int(expected + random())
            total += count
            guard total <= 100000 && total * 8 <= budget else {
                throw DSLError(
                    "reduce fur density, maximum 100000 strands per part within the trace triangle budget")
            }
            for _ in 0..<count {
                let u = sqrt(random())
                let v = random() * u
                let root = a + ab * (u - v) + ac * v
                var axis = n
                if !source.flatShaded {
                    let avg = source.normals[i] * (1 - u) + source.normals[j] * (u - v) + source.normals[m] * v
                    axis = unit(avg, fallback: n)
                    if simd_dot(axis, n) < 0 { axis = -axis }
                }
                let x = perpendicular(axis)
                let y = simd_cross(axis, x)
                let angle = random() * 2 * Float.pi
                let side = x * cos(angle) + y * sin(angle)
                let tangent = simd_cross(axis, side)
                let len = fur.length * (0.72 + random() * 0.5)
                let spread = side * ((random() - 0.5) * 0.6)
                let gust = 0.6 + 0.35 * sin(3 * weather.time + 4 * root.x + 6 * root.y)
                let drift = wind * gust * 0.18 + spread + Vec3(0, 0, -0.12)
                var last = root
                for step in 1...4 {
                    let t = Float(step) / 4
                    let curl = side * (cos(t * 6.28) - 1) + tangent * sin(t * 6.28)
                    let delta = axis * t + drift * (t * t) + curl * (fur.curl * 0.14)
                    let p = root + delta * len
                    let w = fur.width * (1 - (t - 0.25) * 0.96) * 0.5
                    strip(last, p, side * w, axis, (1 - t * 0.96) / (1 - (t - 0.25) * 0.96))
                    last = p
                }
            }
        }
        return mesh
    }

    mutating func fall(
        _ config: Weather.Precipitation, snow: Bool, weather: Weather, box: AABB,
        eye: Vec3, solid: TriangleTree
    ) -> ExtractedMesh {
        let span = max(box.size.max(), 0.001)
        let start = box.center - Vec3(repeating: span * 0.85)
        let fall = weather.wind - Vec3(0, 0, config.speed)
        let period = 1.7 * span
        for _ in 0..<config.count {
            let shift = fall * (weather.time / period)
            var offset = Vec3(random(), random(), random()) + shift
            offset -= offset.rounded(.down)
            let p = start + offset * period
            if p.z < box.min.z { continue }
            if solid.cast(p, unit(-fall), 0.000001).triangle >= 0 { continue }
            let n = unit(eye - p)
            let axis = snow ? perpendicular(n) : unit(fall)
            let side = unit(simd_cross(axis, n))
            let r = config.size * (0.6 + random() * 0.8)
            let length = snow ? r : r * 14
            strip(p - axis * length, p + axis * length, side * r, n, 1)
        }
        return mesh
    }
}
