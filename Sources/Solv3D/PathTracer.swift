import Foundation

#if canImport(simd) && !PORTABLE
    import simd
#endif

/// Reproducible per-pixel sampling. No shared random state or tile order dependence.
private struct Samples {
    var state: UInt32
    mutating func value() -> Float {
        state = state &* 747_796_405 &+ 2_891_336_453
        let w = ((state >> ((state >> 28) + 4)) ^ state) &* 277_803_737
        return Float(((w >> 22) ^ w) >> 8) / 16_777_216
    }
    mutating func disk() -> Vec2 {
        let radius = sqrt(value())
        let angle = value() * 2 * Float.pi
        return Vec2(cos(angle), sin(angle)) * radius
    }
}

private let white = Vec3(repeating: 1)
private func schlick(_ c: Float) -> Float {
    let u = 1 - clamp(c, 0, 1)
    return u * u * u * u * u
}

private struct Finish {
    let hit: TraceSurface
    let style: SurfaceStyle
    let view: Vec3
    let f0: Vec3
    let nv, ax, ay, specChance, coatChance: Float
    let bitangent: Vec3

    init(_ s: TraceSurface, _ m: MaterialDef, _ v: Vec3) {
        hit = s
        view = v
        style = m.surface
        let eta = (style.ior - 1) / (style.ior + 1)
        f0 = white * (eta * eta) * (1 - s.metal) + s.color * s.metal
        nv = max(simd_dot(s.normal, v), 0.0001)
        bitangent = simd_cross(s.normal, s.tangent)
        let spread = sqrt(1 - 0.9 * style.anisotropy)
        ax = max(0.002, s.rough * s.rough / spread)
        ay = max(0.002, s.rough * s.rough * spread)
        coatChance = 0.2 * style.coat
        specChance = (1 - coatChance) * (0.22 + 0.76 * s.metal)
    }

    private func smith(_ cosV: Float, _ cosL: Float, _ a: Float) -> Float {
        let g1 = cosL * sqrt(cosV * cosV * (1 - a * a) + a * a)
        let g2 = cosV * sqrt(cosL * cosL * (1 - a * a) + a * a)
        return 0.5 / max(g1 + g2, 1e-8)
    }

    // Returns BRDF times incident cosine and the probability density of
    // the diffuse / anisotropic GGX / clearcoat sampling mixture.
    func evaluate(_ l: Vec3) -> (Vec3, Float) {
        let nl = simd_dot(hit.normal, l)
        guard nl > 0 && simd_dot(hit.geometric, l) > 0 else { return (.zero, 0) }
        let h = unit(l + view)
        let nh = max(0, simd_dot(hit.normal, h))
        let vh = max(1e-5, simd_dot(view, h))
        let x = simd_dot(hit.tangent, h) / ax
        let y = simd_dot(bitangent, h) / ay
        let v = x * x + y * y + nh * nh
        let d = 1 / (Float.pi * ax * ay * v * v)
        let f = f0 + (white - f0) * schlick(vh)
        let spec = f * (d * smith(nv, nl, sqrt(ax * ay)))
        let wrap = style.sheen * schlick(vh)
        let diffuse = hit.color * (1 - hit.metal) / Float.pi
        var brdf = diffuse * (white - f + white * wrap) + spec
        var pdf = d * specChance
        if style.coat > 0 {
            let a = max(style.coatRoughness * style.coatRoughness, 0.002)
            let dist = (a * a - 1) * nh * nh + 1
            let coatD = a * a / (Float.pi * dist * dist)
            let factor = style.coat * (0.04 + 0.96 * schlick(vh))
            let coat = coatD * smith(nv, nl, a)
            brdf = brdf * (1 - factor) + white * (coat * factor)
            pdf += coatChance * coatD
        }
        pdf = pdf * nh / (4 * vh) + (1 - coatChance - specChance) * nl / Float.pi
        return (brdf * nl, pdf)
    }

    func bounce(_ rng: inout Samples) -> (Vec3, Vec3) {
        let sample = rng.value()
        let delta = rng.disk()
        let z = sqrt(max(0, 1 - simd_dot(delta, delta)))
        var l: Vec3
        if sample < coatChance + specChance {
            let coat = max(0.002, style.coatRoughness * style.coatRoughness)
            let x = delta.x * (sample < coatChance ? coat : ax)
            let y = delta.y * (sample < coatChance ? coat : ay)
            let h = unit(hit.tangent * x + bitangent * y + hit.normal * z)
            let vh = simd_dot(view, h)
            guard vh > 0 else { return (.zero, .zero) }
            l = h * (2 * vh) - view
        } else {
            l = hit.tangent * delta.x + bitangent * delta.y + hit.normal * z
        }
        let (weight, pdf) = evaluate(l)
        return (l, pdf > 0 ? weight / pdf : .zero)
    }

    func refract(_ rng: inout Samples) -> (Vec3, Vec3) {
        let eta = hit.outside ? 1 / style.ior : style.ior
        var n = hit.normal
        let delta = rng.disk() * hit.rough * hit.rough
        n = unit(n + hit.tangent * delta.x + bitangent * delta.y)
        let cosine = clamp(simd_dot(view, n), 0, 1)
        let discriminant = 1 - eta * eta * (1 - cosine * cosine)
        let ratio = (1 - style.ior) / (1 + style.ior)
        let f = ratio * ratio
        if discriminant <= 0 || rng.value() < f + (1 - f) * schlick(cosine) {
            return (n * (2 * cosine) - view, white)
        }
        let transmitted = n * (eta * cosine - sqrt(discriminant)) - view * eta
        return (unit(transmitted), hit.outside ? hit.color : white)
    }
}

struct PathTracer: Sendable {
    private let meshes: [ExtractedMesh]
    private let materials: [MaterialDef]
    private let maps: [[String: Picture]]
    private let tree: TriangleTree
    private let lights: [LightConfig]
    private let eye, forward, right, top: Vec3
    private let scale, epsilon, focus, aperture: Float
    private let dark: Bool
    private let weather: Weather
    private let panorama: RadianceMap?
    private let horizon: Float

    init(_ scene: EvaluatedScene, engine: MetalEngine, resolution: Int) throws {
        let camera = engine.defaultCamera(for: scene)
        eye = camera.eye
        forward = unit(camera.target - eye)
        right = unit(simd_cross(forward, Vec3(0, 0, 1)), fallback: Vec3(1, 0, 0))
        top = simd_cross(right, forward)
        scale = tan(camera.fov * Float.pi / 360)
        focus = scene.camera.focus ?? simd_length(camera.target - eye)
        aperture = scene.camera.aperture
        let air = scene.renderSettings.weather
        weather = air
        panorama = try air.map.map { try RadianceMap($0) }
        var palette = scene.materials
        var textures = [[String: Picture]](repeating: [:], count: scene.materials.count)
        var decoded: [URL: Picture] = [:]
        var bytes = 0
        var parts = [ExtractedMesh]()
        var rest = [ExtractedMesh]()
        for part in scene.visibleParts {
            let id = Int(part.materialIndex)
            let surface = scene.materials[id].surface
            for (slot, url) in surface.images {
                if decoded[url] == nil {
                    let picture = try Picture(url)
                    bytes += picture.pixels.count + picture.bytes.count
                    guard bytes <= 512 * 1024 * 1024 else { throw DSLError("trace texture budget exceeded") }
                    decoded[url] = picture
                }
                textures[id][slot] = decoded[url]
            }
            let raw = try MeshExporter.extractMesh(part: part, metal: engine, resolution: resolution)
            let mapped = try raw.mapped(surface)
            rest.append(mapped)
            parts.append(scene.renderSettings.rig?.deform(mapped) ?? mapped)
        }
        let solids = parts
        var budget = 2_000_000 - parts.reduce(0, { $0 + $1.triangleCount })
        for (index,m) in solids.enumerated() {
            guard let coat = palette[Int(m.materialIndex)].surface.fur else { continue }
            var fibres = Scatter(m.materialIndex, seed: coat.seed)
            let strands = try fibres.grow(coat, on: m, rest:rest[index], weather: air, budget: budget)
            budget -= strands.triangleCount
            if !strands.indices.isEmpty { parts.append(strands) }
        }
        if air.rain != nil || air.snow != nil {
            let solid = try TriangleTree(solids)
            for snow in [false, true] {
                guard let config = snow ? air.snow : air.rain else { continue }
                let color = snow ? Vec3(0.91, 0.96, 1) : Vec3(0.33, 0.51, 0.64)
                var flakes = Scatter(Int32(palette.count), seed: snow ? 1099 : 3513)
                parts.append(
                    flakes.fall(config, snow: snow, weather: air, box: scene.sceneAABB, eye: eye, solid: solid))
                palette.append(
                    MaterialDef(
                        name: snow ? "snow" : "rain", color: color, roughness: snow ? 0.6 : 0.14,
                        emission: snow ? 0.3 : 0.1))
                textures.append([:])
            }
        }
        materials = palette
        maps = textures
        meshes = parts
        tree = try TriangleTree(parts)
        let bounds = scene.sceneAABB
        let radius = max(1e-5, simd_length(bounds.halfSize))
        horizon = simd_length(eye - bounds.center) + radius * 3
        epsilon = max(1e-8, radius * 0.000015)
        dark = scene.renderSettings.studio == "dark"
        func lamp(_ position: Vec3, _ power: Float, _ size: Float, _ rgb: Vec3) -> LightConfig {
            LightConfig(
                pos: bounds.center + radius * position, color: rgb, power: power * radius * radius,
                radius: size * radius)
        }
        var lamps =
            scene.lights.isEmpty && air.sun == nil && air.map == nil
            ? [
                lamp(Vec3(-1.4, -1.6, 2.5), 26, 0.95, Vec3(1, 0.94, 0.84)),
                lamp(Vec3(1.4, 1.9, 1.6), 22, 0.65, Vec3(0.73, 0.88, 1)),
                lamp(Vec3(2, -1.2, 0.7), 6, 0.9, Vec3(0.89, 0.93, 1)),
            ] : scene.lights
        if let sun = air.sun { lamps.append(lamp(sun * 200, 200 * 200 * 2.3, 0.93, air.sunlight)) }
        lights = lamps
    }

    private func environment(_ d: Vec3) -> Vec3 {
        if let panorama { return panorama.sample(d, rotation: weather.rotation) * weather.intensity }
        if let sun = weather.sun { return weather.sky(d, sun) }
        let h = (d.z + 1) * 0.5
        let sky = Vec3(0.43, 0.54, 0.72) * h + Vec3(0.15, 0.14, 0.13) * (1 - h)
        let key = simd_dot(d, Vec3(-0.48, 0.65, 0.59))
        let rim = simd_dot(d, Vec3(0.58, -0.8, 0.15))
        let bright: Float = key > 0.91 ? 3.6 : (rim > 0.96 ? 2.2 : 0)
        return sky * (dark ? 0.34 : 1) + white * bright
    }

    private func radiance(_ start: Vec3, _ ray: Vec3, transparent: Bool, rng: inout Samples) -> Vec4 {
        var origin = start
        var direction = ray
        var throughput = white
        var result = Vec3.zero
        for depth in 0..<8 {
            let hit = tree.cast(origin, direction, epsilon)
            if weather.fog > 0 {
                let distance = hit.triangle < 0 ? horizon : hit.distance
                let pass = exp(-weather.fog * distance)
                result += throughput * weather.tint * (1 - pass)
                throughput *= pass
            }
            if hit.triangle < 0 {
                if depth == 0 {
                    if transparent { return .zero }
                    let level = dark ? Float(0.026) : Float(0.6)
                    let tint = dark ? Vec3(0.7, 0.84, 1) : Vec3(1, 0.985, 0.95)
                    let bg = tint * (level * (1 + direction.z * 0.7))
                    let backdrop = weather.sun != nil || panorama != nil ? environment(direction) : bg
                    return Vec4(result + throughput * backdrop, 1)
                }
                result += throughput * environment(direction)
                break
            }
            let face = tree.faces[hit.triangle]
            let mesh = meshes[face.mesh]
            let id = Int(mesh.materialIndex)
            let point = origin + direction * hit.distance
            let mat = materials[id]
            let hitSurface = TraceSurface(
                hit: hit, face: face, mesh: mesh, material: mat, maps: maps[id], direction: direction,
                point: point, wet: weather.wet
            )
            let finish = Finish(hitSurface, mat, -direction)
            result += throughput * hitSurface.color * mat.emission
            let n = hitSurface.geometric
            let transmission = mat.surface.transmission * (1 - hitSurface.metal)
            if transmission > 0 && rng.value() < transmission {
                let (next, tint) = finish.refract(&rng)
                throughput *= tint
                direction = next
            } else {
                let offset = point + n * epsilon
                var direct = Vec3.zero
                for light in lights {
                    var to = light.pos - offset
                    if light.radius > 0 {
                        let delta = rng.disk() * light.radius
                        let basis = perpendicular(unit(to))
                        to += basis * delta.x + simd_cross(unit(to), basis) * delta.y
                    }
                    let distance = simd_length(to)
                    if distance <= epsilon { continue }
                    let l = to / distance
                    let (bsdf, _) = finish.evaluate(l)
                    if bsdf.max() <= 0 { continue }
                    let shadow = tree.cast(offset, l, epsilon, limit: distance)
                    if shadow.triangle >= 0 { continue }
                    let weight = light.power / (distance * distance)
                    direct += bsdf * light.color * weight
                }
                result += throughput * direct
                let (next, weight) = finish.bounce(&rng)
                direction = next
                throughput *= weight * hitSurface.occlusion
            }
            if throughput.max() <= 0 { break }
            origin = point + n * (simd_dot(direction, n) > 0 ? epsilon : -epsilon)
            if depth >= 3 {
                let survive = clamp(throughput.max(), 0.05, 0.92)
                if rng.value() >= survive { break }
                throughput /= survive
            }
        }
        return Vec4(simd_min(result, white * 16), 1)
    }

    // Reconstruct in linear light. Stop the spatial kernel at outlines,
    // creases, depth jumps, alpha transitions and texture boundaries.
    private struct Feature: Sendable {
        var rgb: Vec3 = .zero
        var normal: Vec3 = .zero
        var depth: Float = 0
        var mesh: Int = -1
        var alpha: Float = 0
    }

    private func filter(_ input: [Feature], _ width: Int, _ height: Int, _ stride: Int) -> [Feature] {
        CPUGrid.map(input.count) { index in
            var center = input[index]
            if center.mesh < 0 || center.alpha < 0.99 { return center }
            let material = materials[Int(meshes[center.mesh].materialIndex)]
            let textured = !material.surface.images.isEmpty
            let x = index % width
            let y = index / width
            let threshold = max(epsilon * 4, center.depth * scale * Float(stride) * 6 / Float(height))
            var total = center.rgb
            var weight: Float = 1
            for dy in -2...2 {
                let j = y + dy * stride
                if j < 0 || j >= height { continue }
                for dx in -2...2 {
                    let i = x + dx * stride
                    if i < 0 || i >= width || (dx == 0 && dy == 0) { continue }
                    let other = input[j * width + i]
                    if other.mesh != center.mesh || other.alpha < 0.99
                        || abs(center.depth - other.depth) > threshold
                    {
                        continue
                    }
                    let cosine = simd_dot(other.normal, center.normal)
                    if cosine < 0.89 { continue }
                    let spatial = 1 / (1 + Float(dx * dx + dy * dy))
                    let delta = other.rgb - center.rgb
                    let distance = simd_dot(delta, delta)
                    let sensitivity: Float = textured ? 100 : (stride == 1 ? 0.5 : 18)
                    let color = 1 / (1 + sensitivity * distance)
                    let alignment = cosine * cosine
                    let w = spatial * color * alignment * alignment
                    total += other.rgb * w
                    weight += w
                }
            }
            center.rgb = total / weight
            return center
        }
    }

    private func sample(_ w: Int, _ h: Int, _ spp: Int, transparent: Bool, denoise: Bool, seed: UInt32) throws
        -> [Feature]
    {
        guard (1...8192).contains(w), (1...8192).contains(h), w * h <= 33_554_432, (1...4096).contains(spp) else {
            throw DSLError("trace supports up to 32 megapixels and 4096 samples")
        }
        var features: [Feature] = CPUGrid.map(w * h) { i in
            var rng = Samples(state: (UInt32(i) + 1) &+ seed)
            let x = Float(i % w)
            let y = Float(i / w)
            var sum = Vec4.zero
            for _ in 0..<spp {
                let u = ((x + rng.value()) * 2 - Float(w)) * scale / Float(h)
                let v = (Float(h) - (y + rng.value()) * 2) * scale / Float(h)
                var dir = forward + right * u + top * v
                var origin = eye
                if aperture > 0 {
                    let lens = rng.disk() * aperture
                    let offset = right * lens.x + top * lens.y
                    origin += offset
                    dir = dir * focus - offset
                }
                sum += radiance(origin, unit(dir), transparent: transparent, rng: &rng)
            }
            guard sum.w > 0 else { return Feature() }
            var feature = Feature(rgb: Vec3(sum.x, sum.y, sum.z) / sum.w, alpha: sum.w / Float(spp))
            if denoise {
                let u = ((x + 0.5) * 2 - Float(w)) * scale / Float(h)
                let v = (Float(h) - (y + 0.5) * 2) * scale / Float(h)
                let hit = tree.cast(eye, unit(forward + right * u + top * v), epsilon)
                if hit.triangle >= 0 {
                    let f = tree.faces[hit.triangle]
                    feature.normal = unit(simd_cross(f.ab, f.ac))
                    feature.mesh = f.mesh
                    feature.depth = hit.distance
                }
            }
            return feature
        }
        if denoise {
            features = filter(features, w, h, 1)
            if spp < 128 { features = filter(features, w, h, 2) }
        }
        return features
    }
    func render(_ w: Int, _ h: Int, _ spp: Int, transparent: Bool, denoise: Bool) throws -> [UInt8] {
        Self.pack(try sample(w, h, spp, transparent: transparent, denoise: denoise, seed: 0))
    }
    // Evaluate actual parameter states at shutter midpoints. Rebuild only one
    // BVH at a time and integrate in premultiplied linear light before tonemapping.
    static func exposure(
        _ w: Int, _ h: Int, _ spp: Int, transparent: Bool, denoise: Bool, steps: Int,
        frame: (Double) throws -> PathTracer
    ) throws -> [UInt8] {
        guard (2...32).contains(steps), (1...8192).contains(w), (1...8192).contains(h), w * h <= 16_777_216 else {
            throw DSLError("expected 2..32 shutter samples and up to 16 megapixels")
        }
        var sum = [Vec4](repeating: .zero, count: w * h)
        for i in 0..<steps {
            let image = try frame((Double(i) + 0.5) / Double(steps)).sample(
                w, h, spp, transparent: transparent,
                denoise: denoise, seed: UInt32(i) &* 2_654_435_761)
            for j in sum.indices { sum[j] += Vec4(image[j].rgb * image[j].alpha, image[j].alpha) }
        }
        return pack(sum.map { v in Feature(rgb: Vec3(v.x, v.y, v.z) / max(v.w, 1e-8), alpha: v.w / Float(steps)) })
    }
    private static func pack(_ features: [Feature]) -> [UInt8] {
        let pixels = features.map { feature in
            var pixel = SIMD4<UInt8>.zero
            pixel.w = UInt8((255 * feature.alpha).rounded())
            for k in 0..<3 {
                let t = feature.rgb[k]
                guard t.isFinite else { continue }
                let mapped = t * (2.51 * t + 0.03) / (t * (2.43 * t + 0.59) + 0.14)
                pixel[k] = UInt8((255 * pow(clamp(mapped, 0, 1), 1 / 2.2)).rounded())
            }
            return pixel
        }
        return pixels.withUnsafeBytes { Array($0) }
    }
}
