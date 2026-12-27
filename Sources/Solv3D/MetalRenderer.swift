import Foundation
#if canImport(Metal) && !PORTABLE
import Metal
#if canImport(simd) && !PORTABLE
import simd
#endif

struct RenderUniforms {
    var width: UInt32
    var height: UInt32
    var opCount: UInt32
    var matCount: UInt32

    var camEye: Vec4
    var camTarget: Vec4
    var camUp: Vec4

    var sceneCenter: Vec4
    var keyLightPos: Vec4
    var keyLightCol: Vec4
    var studioCfg: Vec4
}

struct GridUniforms {
    var nx: UInt32
    var ny: UInt32
    var nz: UInt32
    var opCount: UInt32
    var boxMin: Vec4
    var boxStep: Vec4
}

public final class MetalEngine {
    public let device: MTLDevice
    public let queue: MTLCommandQueue
    private let renderPipeline: MTLComputePipelineState
    private let gridPipeline: MTLComputePipelineState
    public let gpuName: String
    public let initMs: Double

    public init() throws {
        let t0 = monotonicSeconds()
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw DSLError("Metal GPU device not available on this machine")
        }
        guard let q = dev.makeCommandQueue() else {
            throw DSLError("Failed to create Metal command queue")
        }
        self.device = dev
        self.queue = q
        self.gpuName = dev.name

        let lib = try dev.makeLibrary(source: MetalShaderSource.source, options: nil)
        guard let renderFn = lib.makeFunction(name: "render_scene"),
              let gridFn = lib.makeFunction(name: "eval_sdf_grid") else {
            throw DSLError("Failed to load Metal compute functions")
        }
        self.renderPipeline = try dev.makeComputePipelineState(function: renderFn)
        self.gridPipeline = try dev.makeComputePipelineState(function: gridFn)
        self.initMs = (monotonicSeconds() - t0) * 1000.0
    }

    public func studioPresetIndex(_ name: String) -> Float {
        switch name.lowercased() {
        case "cool", "tech": return 1
        case "dark", "night": return 2
        case "daylight", "sun", "outdoor": return 3
        default: return 0
        }
    }

    /// Render a single frame (beauty, orthoGrid, crossSection, or overhang heatmap)
    public func renderFrame(
        ops: [GPUOp],
        materials: [MaterialDef],
        sceneAABB: AABB,
        width: Int,
        height: Int,
        eye: Vec3,
        target: Vec3,
        up: Vec3 = Vec3(0, 0, 1),
        fovDeg: Float = 36.0,
        orthoScale: Float = 0.0,
        mode: Int = 0,
        spp: Int = 4,
        studio: String = "warm",
        hasFloor: Bool = true,
        customLight: LightConfig? = nil
    ) throws -> ([UInt8], Double) {
        try SDFCompiler.validateMetal(ops)
        let t0 = monotonicSeconds()
        let safeOps = ops.isEmpty ? [GPUOp(opcode: .primSphere, p0: Vec4(0.01, 0, 0, 0))] : ops
        let gpuMats = (materials.isEmpty ? [MaterialDef()] : materials).map { GPUMaterial(from: $0) }

        guard let opBuf = device.makeBuffer(bytes: safeOps, length: MemoryLayout<GPUOp>.stride * safeOps.count, options: .storageModeShared),
              let matBuf = device.makeBuffer(bytes: gpuMats, length: MemoryLayout<GPUMaterial>.stride * gpuMats.count, options: .storageModeShared),
              let outBuf = device.makeBuffer(length: width * height * 4, options: .storageModeShared) else {
            throw DSLError("Failed to allocate Metal buffers")
        }

        let center = sceneAABB.isEmpty ? Vec3.zero : sceneAABB.center
        let radius = max(simd_length(sceneAABB.halfSize), 0.05)
        let floorZ = sceneAABB.isEmpty ? 0.0 : sceneAABB.min.z

        let keyPos = customLight?.pos ?? (center + Vec3(radius * 2.4, -radius * 2.8, radius * 3.2))
        let keyCol = customLight?.color ?? Vec3(1.0, 0.96, 0.90)
        let keyPow = customLight?.power ?? 2.4

        var uniforms = RenderUniforms(
            width: UInt32(width),
            height: UInt32(height),
            opCount: UInt32(safeOps.count),
            matCount: UInt32(gpuMats.count),
            camEye: Vec4(eye.x, eye.y, eye.z, fovDeg * .pi / 180.0),
            camTarget: Vec4(target.x, target.y, target.z, orthoScale),
            camUp: Vec4(up.x, up.y, up.z, floorZ),
            sceneCenter: Vec4(center.x, center.y, center.z, radius),
            keyLightPos: Vec4(keyPos.x, keyPos.y, keyPos.z, keyPow),
            keyLightCol: Vec4(keyCol.x, keyCol.y, keyCol.z, Float(mode)),
            studioCfg: Vec4(Float(spp), studioPresetIndex(studio), center.y, hasFloor ? 1.0 : 0.0)
        )

        guard let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            throw DSLError("Failed to encode Metal command buffer")
        }
        enc.setComputePipelineState(renderPipeline)
        enc.setBuffer(opBuf, offset: 0, index: 0)
        enc.setBuffer(matBuf, offset: 0, index: 1)
        enc.setBytes(&uniforms, length: MemoryLayout<RenderUniforms>.stride, index: 2)
        enc.setBuffer(outBuf, offset: 0, index: 3)

        let tgW = min(16, renderPipeline.threadExecutionWidth)
        let tgH = max(1, min(16, renderPipeline.maxTotalThreadsPerThreadgroup / tgW))
        let threadsPerGrid = MTLSize(width: width, height: height, depth: 1)
        let threadsPerGroup = MTLSize(width: tgW, height: tgH, depth: 1)
        enc.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        let ptr = outBuf.contents().bindMemory(to: UInt8.self, capacity: width * height * 4)
        let pixels = Array(UnsafeBufferPointer(start: ptr, count: width * height * 4))
        let ms = (monotonicSeconds() - t0) * 1000.0
        return (pixels, ms)
    }

}
#else
public final class MetalEngine {
        public let gpuName = "CPU"
        public let initMs = 0.0
        public init() throws {}
        public func renderFrame(ops: [GPUOp], materials: [MaterialDef], sceneAABB: AABB,
            width: Int, height: Int, eye: Vec3, target: Vec3, up: Vec3 = Vec3(0,0,1),
            fovDeg: Float = 36, orthoScale: Float = 0, mode: Int = 0, spp: Int = 1,
            studio: String = "warm", hasFloor: Bool = true, customLight: LightConfig? = nil
        ) throws -> ([UInt8], Double) {
            let t = monotonicSeconds()
            let f = simd_normalize(target - eye)
            let right = simd_normalize(simd_cross(f, up))
            let top = simd_cross(right, f)
            let radius = max(simd_length(sceneAABB.size), 1e-4)
            let epsilon = radius / Float(max(width,height)*4)
            let light = simd_normalize(Vec3(1,-2,3))
            let scale = orthoScale > 0 ? orthoScale : tan(fovDeg * .pi/360)
            var rgba = [UInt8](repeating: 255, count: width*height*4)
            for y in 0..<height {
                for x in 0..<width {
                    let u = (Float(2*x+1-width)/Float(height))*scale
                    let v = (Float(height-2*y-1)/Float(height))*scale
                    let delta = right*u + top*v
                    var p = orthoScale > 0 ? eye+delta : eye
                    let ray = orthoScale > 0 ? f : simd_normalize(f+delta)
                    var rgb = Vec3(repeating: 0.07)
                    if mode == 2 { p = sceneAABB.center + delta }
                    for _ in 0..<128 {
                        let hit = SDFEvaluator.eval(ops,p)
                        if hit.x < epsilon {
                            let n = SDFEvaluator.gradient(ops,p,eps:epsilon)
                            let base = materials[min(max(Int(hit.y),0),materials.count-1)].color
                            rgb = base * (0.3 + 0.7*max(0,simd_dot(n,light)))
                            if mode == 2 { rgb = Vec3(0.25,0.68,0.8) }
                            if mode == 3 && n.z < -0.7071 { rgb = Vec3(1,0.1,0.02) }
                            break
                        }
                        if mode == 2 { break }
                        p += ray * hit.x
                        if simd_length(p-target) > simd_length(eye-target)+radius*2 { break }
                    }
                    for c in 0..<3 { rgba[4*(y*width+x)+c] = UInt8(255*sqrt(clamp(rgb[c],0,1))) }
                }
            }
            return (rgba,(monotonicSeconds()-t)*1000)
        }
}
#endif

extension MetalEngine {
    public func defaultCamera(for scene: EvaluatedScene) -> (eye: Vec3, target: Vec3, fov: Float) {
        let bb = scene.sceneAABB
        let center = bb.isEmpty ? Vec3.zero : bb.center
        let radius = max(simd_length(bb.halfSize), 0.05)
        let eye = scene.camera.eye ?? (center + Vec3(radius * 1.95, -radius * 2.35, radius * 1.35))
        let target = scene.camera.look ?? center
        return (eye, target, scene.camera.fov)
    }

    /// Render beauty image of an evaluated scene
    public func renderBeauty(scene: EvaluatedScene, width: Int, height: Int, spp: Int,
                             trace: Bool = false, transparent: Bool = false, denoise: Bool = true, resolution: Int = 72) throws -> ([UInt8], Double) {
        if trace || transparent || scene.needsTrace {
            let start = monotonicSeconds()
            let renderer = try PathTracer(scene,engine:self,resolution:resolution)
            let pixels = try renderer.render(width,height,spp,transparent:transparent,denoise:denoise)
            return (pixels,(monotonicSeconds()-start)*1000)
        }
        guard let root = scene.combinedNode else {
            throw DSLError("Scene has no visible parts to render")
        }
        let ops = SDFCompiler.compile(root)
        let (eye, target, fov) = defaultCamera(for: scene)
        return try renderFrame(
            ops: ops,
            materials: scene.materials,
            sceneAABB: scene.sceneAABB,
            width: width,
            height: height,
            eye: eye,
            target: target,
            fovDeg: fov,
            orthoScale: 0,
            mode: 0,
            spp: spp,
            studio: scene.renderSettings.studio,
            hasFloor: true,
            customLight: scene.lights.first
        )
    }

    /// Render the signature 6-View AI Agent Diagnostic Contact Sheet (3x2 grid) in ~15-40ms on M4 GPU!
    /// Panels:
    /// [0] PERSPECTIVE BEAUTY   [1] FRONT (-Y)          [2] RIGHT (+X)
    /// [3] TOP (+Z) + COM       [4] CROSS-SECTION (Y=0) [5] OVERHANG / PRINT
    public func renderDiagnosticSheet(
        scene: EvaluatedScene,
        diagnostics: SceneDiagnosticsReport?,
        panelW: Int = 400,
        panelH: Int = 300
    ) throws -> ([UInt8], Int, Int, Double) {
        guard let root = scene.combinedNode else {
            throw DSLError("Scene has no visible parts to diagnose")
        }
        let t0 = monotonicSeconds()
        let ops = SDFCompiler.compile(root)
        let bb = scene.sceneAABB
        let c = bb.center
        let r = max(simd_length(bb.halfSize), 0.05)
        let ortho = max(bb.size.x, max(bb.size.y, bb.size.z)) * 0.72
        let (perspEye, perspTarget, fov) = defaultCamera(for: scene)

        struct PanelSpec {
            let label: String
            let eye: Vec3
            let target: Vec3
            let up: Vec3
            let ortho: Float
            let mode: Int
            let spp: Int
        }

        let panels: [PanelSpec] = [
            PanelSpec(label: "PERSPECTIVE", eye: perspEye, target: perspTarget, up: Vec3(0,0,1), ortho: 0, mode: 0, spp: 2),
            PanelSpec(label: "FRONT -Y",    eye: c + Vec3(0, -r * 4.0, 0), target: c, up: Vec3(0,0,1), ortho: ortho, mode: 1, spp: 1),
            PanelSpec(label: "RIGHT +X",    eye: c + Vec3(r * 4.0, 0, 0),  target: c, up: Vec3(0,0,1), ortho: ortho, mode: 1, spp: 1),
            PanelSpec(label: "TOP +Z COM",  eye: c + Vec3(0, 0, r * 4.0),  target: c, up: Vec3(0,1,0), ortho: ortho, mode: 1, spp: 1),
            PanelSpec(label: "SECTION Y=C", eye: c + Vec3(0, -r * 4.0, 0), target: c, up: Vec3(0,0,1), ortho: ortho, mode: 2, spp: 1),
            PanelSpec(label: "OVERHANG 45", eye: perspEye, target: perspTarget, up: Vec3(0,0,1), ortho: 0, mode: 3, spp: 1)
        ]

        let totalW = panelW * 3
        let totalH = panelH * 2
        var canvas = [UInt8](repeating: 24, count: totalW * totalH * 4)

        for (idx, p) in panels.enumerated() {
            let (pix, _) = try renderFrame(
                ops: ops,
                materials: scene.materials,
                sceneAABB: bb,
                width: panelW,
                height: panelH,
                eye: p.eye,
                target: p.target,
                up: p.up,
                fovDeg: fov,
                orthoScale: p.ortho,
                mode: p.mode,
                spp: p.spp,
                studio: scene.renderSettings.studio,
                hasFloor: p.mode == 0,
                customLight: scene.lights.first
            )
            let col = idx % 3
            let row = idx / 3
            let ox = col * panelW
            let oy = row * panelH
            for y in 0..<panelH {
                let srcOff = y * panelW * 4
                let dstOff = ((oy + y) * totalW + ox) * 4
                canvas.replaceSubrange(dstOff..<(dstOff + panelW * 4), with: pix[srcOff..<(srcOff + panelW * 4)])
            }
            // Draw COM crosshair on TOP panel
            if idx == 3, let firstPart = diagnostics?.parts.first {
                let com = Vec3(Float(firstPart.center_of_mass[0]), Float(firstPart.center_of_mass[1]), Float(firstPart.center_of_mass[2]))
                let aspect = Float(panelW) / Float(panelH)
                let ux = (com.x - c.x) / (ortho * aspect)
                let uy = -(com.y - c.y) / ortho
                let px = ox + Int((ux * 0.5 + 0.5) * Float(panelW))
                let py = oy + Int((uy * 0.5 + 0.5) * Float(panelH))
                PNGWriter.drawCrosshair(&canvas, width: totalW, height: totalH, cx: px, cy: py, radius: 10, r: 255, g: 80, b: 60)
            }
            PNGWriter.drawLabel(&canvas, width: totalW, height: totalH, text: p.label, x: ox + 8, y: oy + 8, scale: 2)
        }

        // Draw crisp 2px dividers
        PNGWriter.drawRect(&canvas, width: totalW, height: totalH, x: panelW - 1, y: 0, w: 2, h: totalH, r: 60, g: 72, b: 92, a: 255)
        PNGWriter.drawRect(&canvas, width: totalW, height: totalH, x: panelW * 2 - 1, y: 0, w: 2, h: totalH, r: 60, g: 72, b: 92, a: 255)
        PNGWriter.drawRect(&canvas, width: totalW, height: totalH, x: 0, y: panelH - 1, w: totalW, h: 2, r: 60, g: 72, b: 92, a: 255)

        let totalMs = (monotonicSeconds() - t0) * 1000.0
        return (canvas, totalW, totalH, totalMs)
    }

    #if canImport(Metal) && !PORTABLE
    /// GPU-accelerated 3D SDF grid evaluation for Marching Cubes mesh generation (millions of points in ~2ms!)
    public func evaluateGrid(ops: [GPUOp], box: AABB, nx: Int, ny: Int, nz: Int) throws -> ([Vec2], Double) {
        try SDFCompiler.validateMetal(ops)
        let t0 = monotonicSeconds()
        let count = nx * ny * nz
        guard let opBuf = device.makeBuffer(bytes: ops, length: MemoryLayout<GPUOp>.stride * ops.count, options: .storageModeShared),
              let outBuf = device.makeBuffer(length: MemoryLayout<Vec2>.stride * count, options: .storageModeShared) else {
            throw DSLError("Failed to allocate GPU grid buffer")
        }

        let step = Vec3(
            box.size.x / Float(max(nx - 1, 1)),
            box.size.y / Float(max(ny - 1, 1)),
            box.size.z / Float(max(nz - 1, 1))
        )
        var uniforms = GridUniforms(
            nx: UInt32(nx),
            ny: UInt32(ny),
            nz: UInt32(nz),
            opCount: UInt32(ops.count),
            boxMin: Vec4(box.min.x, box.min.y, box.min.z, 0),
            boxStep: Vec4(step.x, step.y, step.z, 0)
        )

        guard let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            throw DSLError("Failed to encode GPU grid evaluation")
        }
        enc.setComputePipelineState(gridPipeline)
        enc.setBuffer(opBuf, offset: 0, index: 0)
        enc.setBytes(&uniforms, length: MemoryLayout<GridUniforms>.stride, index: 1)
        enc.setBuffer(outBuf, offset: 0, index: 2)

        let gridSize = MTLSize(width: nx, height: ny, depth: nz)
        let groupSize = MTLSize(width: 8, height: 8, depth: 4)
        enc.dispatchThreads(gridSize, threadsPerThreadgroup: groupSize)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        let ptr = outBuf.contents().bindMemory(to: Vec2.self, capacity: count)
        let arr = Array(UnsafeBufferPointer(start: ptr, count: count))
        let ms = (monotonicSeconds() - t0) * 1000.0
        return (arr, ms)
    }
    #else
    public func evaluateGrid(ops: [GPUOp], box: AABB, nx: Int, ny: Int, nz: Int) throws -> ([Vec2], Double) {
        let start = monotonicSeconds()
        let grid = CPUGrid.evaluate(ops, box: box, nx: nx, ny: ny, nz: nz)
        return (grid, (monotonicSeconds()-start)*1000)
    }
    #endif
}
