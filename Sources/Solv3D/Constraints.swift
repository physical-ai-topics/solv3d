import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

// MARK: - Anchor & Part Values

public struct Anchor: Sendable {
    public let point: Vec3
    public let normal: Vec3
    public let sourcePart: String
    public let sourceAABB: AABB
}

public struct PartObj: Sendable {
    public let name: String
    public let node: SDFNode
    public let aabb: AABB
    public let isHelper: Bool
    public let materialIndex: Int32
    public let warnings: [String]
}

public struct CameraConfig: Equatable, Sendable {
    public var eye: Vec3?
    public var look: Vec3?
    public var fov: Float = 36.0
    var focus: Float?
    var aperture: Float = 0
}

public struct LightConfig: Equatable, Sendable {
    public var pos: Vec3
    public var color: Vec3
    public var power: Float
    var radius: Float = 0
}

public struct RenderSettings: Sendable {
    var weather = Weather()
    var rig: AutoRig?
    public var width: Int = 1024
    public var height: Int = 768
    public var spp: Int = 4
    public var studio: String = "warm"
}

public struct EvaluatedScene: Sendable {
    let links: [RobotLink]
    public let parts: [PartObj]
    public let partsByName: [String: PartObj]
    public let materials: [MaterialDef]
    public let params: [String: Double]
    public let paramRanges: [String: (Double, Double)]
    public let camera: CameraConfig
    public let lights: [LightConfig]
    public let renderSettings: RenderSettings
    public let warnings: [String]
    public let solveBlocks: [SolveBlock]
    public let ensuresClauses: [ConstraintClause]

    var needsTrace: Bool {
        renderSettings.rig != nil || renderSettings.weather.active || camera.aperture > 0 || lights.count > 1 || lights.contains { $0.radius > 0 } ||
        visibleParts.contains { materials[Int($0.materialIndex)].surface.advanced }
    }

    public var visibleParts: [PartObj] {
        parts.filter { !$0.isHelper }
    }

    public var combinedNode: SDFNode? {
        let vis = visibleParts
        guard var acc = vis.first?.node else { return nil }
        for p in vis.dropFirst() {
            acc = .union(acc, p.node, k: 0)
        }
        return acc
    }

    public var sceneAABB: AABB {
        var b = AABB.empty
        for p in visibleParts {
            b = b.union(p.aabb)
        }
        return b
    }
}

enum RuntimeValue {
    case number(Double)
    case string(String)
    case bool(Bool)
    case vec3(Vec3)
    case list([RuntimeValue])
    case shape(SDFNode, AABB, Int32)
    case anchor(Anchor)
}

// MARK: - Scene Evaluator & Constraint Resolver

public final class SceneEvaluator {
    private var env: [String: RuntimeValue] = [:]
    private var links: [RobotLink] = []
    private var parts: [PartObj] = []
    private var partsByName: [String: PartObj] = [:]
    private var materials: [MaterialDef] = [MaterialDef()]
    private var params: [String: Double] = [:]
    private var paramRanges: [String: (Double, Double)] = [:]
    private var assetRoot: URL?
    private var camera = CameraConfig()
    private var lights: [LightConfig] = []
    private var renderSettings = RenderSettings()
    private var warnings: [String] = []
    private var solveBlocks: [SolveBlock] = []
    private var ensuresClauses: [ConstraintClause] = []

    public init() {}

    public func evaluate(program: Program, paramOverrides: [String: Double] = [:]) throws -> EvaluatedScene {
        assetRoot = program.assetRoot
        env.removeAll()
        links.removeAll()
        parts.removeAll()
        partsByName.removeAll()
        materials = [MaterialDef()]
        params.removeAll()
        paramRanges.removeAll()
        camera = CameraConfig()
        lights.removeAll()
        renderSettings = RenderSettings()
        warnings.removeAll()
        solveBlocks.removeAll()
        ensuresClauses.removeAll()

        env["pi"] = .number(Double.pi)

        for stmt in program.statements {
            switch stmt {
            case let .param(decl):
                let defVal = try expectNumber(try evalExpr(decl.defaultExpr), loc: decl.loc)
                let val = paramOverrides[decl.name] ?? defVal
                params[decl.name] = val
                env[decl.name] = .number(val)
                if let minE = decl.minExpr, let maxE = decl.maxExpr {
                    let lo = try expectNumber(try evalExpr(minE), loc: decl.loc)
                    let hi = try expectNumber(try evalExpr(maxE), loc: decl.loc)
                    guard lo <= hi else { throw DSLError("invalid parameter bounds", loc: decl.loc) }
                    paramRanges[decl.name] = (lo, hi)
                } else {
                    paramRanges[decl.name] = (min(val * 0.4, val * 1.8), max(val * 0.4, val * 1.8) + 1e-4)
                }

            case let .assign(name, expr, _):
                let val = try evalExpr(expr)
                env[name] = val
                if case let .shape(node, aabb, matIdx) = val {
                    if renderSettings.rig?.parts.contains(name)==true { throw DSLError("define rig after part assignments") }
                    let isHelper = name.hasPrefix("_")
                    let p = PartObj(name: name, node: node, aabb: aabb, isHelper: isHelper, materialIndex: matIdx, warnings: [])
                    // Replace if already assigned
                    if let idx = parts.firstIndex(where: { $0.name == name }) {
                        parts[idx] = p
                    } else {
                        parts.append(p)
                    }
                    partsByName[name] = p
                }

            case let .directive(name, args, loc):
                try handleDirective(name, args: args, loc: loc)

            case let .solve(block):
                solveBlocks.append(block)

            case let .ensures(clauses, _):
                ensuresClauses.append(contentsOf: clauses)
            }
        }

        for key in paramOverrides.keys.sorted() where params[key] == nil {
            throw DSLError("unknown parameter '\(key)'")
        }
        for block in solveBlocks {
            guard !block.vars.isEmpty, !block.clauses.isEmpty,
                  Set(block.vars).count == block.vars.count else {
                throw DSLError("solve needs distinct parameters and at least one goal", loc: block.loc)
            }
            for key in block.vars where params[key] == nil {
                throw DSLError("unknown solve parameter '\(key)'", loc: block.loc)
            }
        }
        for clause in ensuresClauses + solveBlocks.flatMap(\.clauses) {
            for name in clause.partNames where partsByName[name] == nil {
                throw DSLError("unknown part '\(name)' in \(clause.text)", loc: clause.loc,
                               hint: "available parts: " + parts.map(\.name).joined(separator: ", "))
            }
        }
        if renderSettings.rig?.bones.isEmpty == true { throw DSLError("custom rig needs a root bone") }
        if !links.isEmpty {
            guard renderSettings.rig == nil else { throw DSLError("choose either link or rig for the scene") }
            let assigned = links.flatMap { $0.parts }
            guard Set(assigned).count == assigned.count,
                  Set(assigned) == Set(parts.filter { !$0.isHelper }.map { $0.name }) else {
                throw DSLError("every visible part must belong to exactly one link")
            }
        }
        return EvaluatedScene(
            links: links,
            parts: parts,
            partsByName: partsByName,
            materials: materials,
            params: params,
            paramRanges: paramRanges,
            camera: camera,
            lights: lights,
            renderSettings: renderSettings,
            warnings: warnings,
            solveBlocks: solveBlocks,
            ensuresClauses: ensuresClauses
        )
    }

    private func handleDirective(_ name: String, args: [CallArg], loc: SourceLoc) throws {
        switch name {
        case "link":
            let vals = try evalArgs(args)
            guard case let .string(id)? = vals.pos(0), RobotLink.validName(id),
                  !links.contains(where: { $0.id == id }),
                  case let .list(items)? = vals.named("parts"), !items.isEmpty else {
                throw DSLError("link needs a unique identifier and parts=[\"name\", ...]", loc: loc)
            }
            let names = try items.map { item -> String in
                guard case let .string(key) = item, partsByName[key]?.isHelper == false else {
                    throw DSLError("link references an unknown or hidden part", loc: loc)
                }
                return key
            }
            let origin = try expectVec3(vals.named("origin") ?? .vec3(.zero), loc: loc)
            let parent: String?
            if links.isEmpty {
                guard vals.named("parent") == nil, vals.named("joint") == nil else {
                    throw DSLError("first link is a fixed root", loc: loc)
                }
                parent = nil
            } else {
                guard case let .string(key)? = vals.named("parent"), links.contains(where: { $0.id == key }) else {
                    throw DSLError("declare the parent link first", loc: loc)
                }
                parent = key
            }
            guard case let .string(kind) = vals.named("joint") ?? .string("fixed"),
                  ["fixed","hinge","slide"].contains(kind) else {
                throw DSLError("expected hinge, slide or fixed joint", loc: loc)
            }
            var axis = Vec3(0,0,1)
            var lower = 0.0, upper = 0.0
            if kind != "fixed" {
                axis = try expectVec3(vals.named("axis"), loc: loc)
                guard simd_length(axis) > 1e-6, case let .list(range)? = vals.named("limits"), range.count == 2 else {
                    throw DSLError("moving link needs a nonzero axis and limits=(min,max)", loc: loc)
                }
                axis = simd_normalize(axis)
                let factor = kind == "hinge" ? Double.pi/180 : 1.0
                lower = try expectNumber(range[0], loc: loc) * factor
                upper = try expectNumber(range[1], loc: loc) * factor
                guard lower <= 0, upper >= 0, lower < upper else {
                    throw DSLError("joint limits must include the reference position zero", loc: loc)
                }
            }
            links.append(RobotLink(id: id, parent: parent, parts: names, origin: origin, axis: axis,
                                   kind: kind, lower: lower, upper: upper))
        case "camera":
            let vals = try evalArgs(args)
            if let eyeV = vals.pos(0) ?? vals.named("at") ?? vals.named("pos") {
                camera.eye = try expectVec3(eyeV, loc: loc)
            }
            if let lookV = vals.pos(1) ?? vals.named("look") ?? vals.named("target") {
                camera.look = try expectVec3(lookV, loc: loc)
            }
            if let fovV = vals.named("fov") ?? vals.pos(2) {
                camera.fov = Float(try expectNumber(fovV, loc: loc))
            }
            if let arg=vals.named("focus") { camera.focus = Float(try expectNumber(arg,loc:loc)) }
            if let arg=vals.named("aperture") { camera.aperture = Float(try expectNumber(arg,loc:loc)) }
            guard camera.fov>0 && camera.fov<179 && camera.aperture>=0 && (camera.focus ?? 1)>0 else {
                throw DSLError("expected fov in (0,179), positive focus and nonnegative aperture",loc:loc)
            }
        case "light":
            let vals = try evalArgs(args)
            let position=vals.named("at") ?? vals.pos(0) ?? .vec3(Vec3(0.6,-0.6,1))
            let locations:[RuntimeValue]
            if case let .list(items)=position { locations=items } else { locations=[position] }
            let col=try expectVec3(vals.named("color") ?? .vec3(Vec3(1,0.96,0.9)),loc:loc)
            let power = Float(try expectNumber(vals.named("power") ?? .number(1.5),loc:loc))
            let radius = Float(try expectNumber(vals.named("radius") ?? .number(0),loc:loc))
            guard radius>=0, power>=0, col.min()>=0, !locations.isEmpty, lights.count+locations.count<=128 else {
                throw DSLError("expected 1..128 lights, nonnegative radius, color and power",loc:loc)
            }
            for point in locations {
                lights.append(LightConfig(pos:try expectVec3(point,loc:loc),color:col,power:power,radius:radius))
            }
        case "rig":
            let a=try evalArgs(args)
            guard renderSettings.rig==nil, case let .string(kind)? = a.pos(0) ?? a.named("kind"),
                  case let .string(motion) = a.named("motion") ?? .string("rest") else {
                throw DSLError("use one rig with a named template and motion",loc:loc)
            }
            var selected=parts.filter { !$0.isHelper }
            if let value=a.named("parts") {
                guard case let .list(items)=value else { throw DSLError("expected part names",loc:loc) }
                selected=try items.map {
                    guard case let .string(key)=$0,let p=partsByName[key],!p.isHelper else {
                        throw DSLError("unknown rig part",loc:loc)
                    }
                    return p
                }
            }
            guard !selected.isEmpty else { throw DSLError("place rig after its parts",loc:loc) }
            let box=selected.reduce(AABB.empty) { $0.union($1.aabb) }
            let phase=Float(try expectNumber(a.named("phase") ?? .number(0),loc:loc))
            let travel=Float(try expectNumber(a.named("travel") ?? .number(0),loc:loc))
            renderSettings.rig=try AutoRig(kind:kind,parts:Set(selected.map(\.name)),bounds:box,motion:motion,phase:phase,travel:travel)
            warnings.append("rig poses affect trace, skinned GLB/glTF and animated FBX. Geometry checks use the neutral shape.")
        case "bone":
            let a = try evalArgs(args)
            guard var rig = renderSettings.rig, case let .string(id)? = a.pos(0) else {
                throw DSLError("declare rig before bone", loc: loc)
            }
            var parent: String?
            if let item = a.named("parent") {
                guard case let .string(key) = item else { throw DSLError("expected parent bone name",loc:loc) }
                parent = key
            }
            try rig.addBone(id, parent: parent, head: expectVec3(a.named("head"),loc:loc),
                            tip: expectVec3(a.named("tip"),loc:loc))
            renderSettings.rig = rig
        case "pose":
            let a=try evalArgs(args)
            guard var rig=renderSettings.rig, case let .string(id)?=a.pos(0),
                  let i=rig.bones.firstIndex(where:{$0.name==id}) else {
                throw DSLError("pose needs a joint in the current rig",loc:loc)
            }
            let rotation=try expectVec3(a.named("rotation") ?? a.pos(1),loc:loc)
            guard simd_length(rotation)<100000 else { throw DSLError("invalid pose rotation",loc:loc) }
            rig.angles[i] += rotation
            renderSettings.rig=rig
        case "wind", "rain", "snow", "fog", "sky", "hdri":
            let a = try evalArgs(args)
            var w = renderSettings.weather
            func number(_ key: String,_ d: Float,_ range: ClosedRange<Float>,_ positional: Int? = nil) throws -> Float {
                let v = a.named(key) ?? positional.flatMap { a.pos($0) }
                guard let v else { return d }
                let f = Float(try expectNumber(v,loc:loc))
                guard range.contains(f) else { throw DSLError("invalid " + name + " " + key,loc:loc) }
                return f
            }
            func vector(_ key: String,_ d:Vec3,_ pos:Int? = nil) throws -> Vec3 {
                let value=a.named(key) ?? pos.flatMap { a.pos($0) }
                guard let value else { return d }
                let v=try expectVec3(value,loc:loc)
                guard simd_length(v)<=1000 else { throw DSLError("invalid " + key,loc:loc) }
                return v
            }
            w.time = try number("time",w.time,-100000...100000)
            switch name {
            case "wind": w.wind = try vector("velocity",.zero,0)
            case "fog":
                w.fog = try number("density",0.35,0...10000,0)
                w.tint = try vector("color",w.tint)
                guard w.tint.min()>=0 else { throw DSLError("negative fog color",loc:loc) }
            case "hdri":
                guard case let .string(path)? = a.pos(0) ?? a.named("path"), !path.isEmpty,
                      !path.hasPrefix("/"), !path.contains("\\"), !path.split(separator:"/").contains("..") else {
                    throw DSLError("expected a local HDR panorama",loc:loc)
                }
                let root=(assetRoot ?? URL(fileURLWithPath:FileManager.default.currentDirectoryPath)).standardizedFileURL.resolvingSymlinksInPath()
                let url=root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
                guard url.pathComponents.starts(with:root.pathComponents), url.pathExtension.lowercased()=="hdr",
                    FileManager.default.isReadableFile(atPath:url.path), w.sun==nil else { throw DSLError("use one sky or a local .hdr file",loc:loc) }
                w.map=url
                w.intensity=try number("strength",1,0...100)
                w.rotation=try number("rotation",0,-3600...3600) * .pi / 180
            case "sky":
                let sun=try vector("sun",Vec3(-1,1,1),0)
                guard w.map==nil, sun.z>0 else { throw DSLError("use a single sky with sun above horizon",loc:loc) }
                w.sun=unit(sun)
                w.intensity=try number("strength",1,0...100)
                w.haze=try number("haze",2,0...20)
            default:
                let rain = name=="rain"
                guard let count=Int(exactly:try number("count",1000,0...50000,0)) else { throw DSLError("expected integer count",loc:loc) }
                let size = try number("size",rain ? 0.00055 : 0.003,0.000001...1)
                let speed = try number("speed",rain ? 7 : 1,0.01...100)
                let particles=Weather.Precipitation(count:count,size:size,speed:speed)
                if rain {
                    w.rain=particles
                    w.wet=try number("wet",0.8,0...1)
                } else { w.snow=particles }
            }
            renderSettings.weather=w
        case "studio":
            let vals = try evalArgs(args)
            if let s = vals.pos(0) ?? vals.named("preset"), case let .string(preset) = s {
                renderSettings.studio = preset
            }
        case "render":
            let vals = try evalArgs(args)
            if let sz = vals.named("size") {
                if case let .list(arr) = sz, arr.count >= 2 {
                    renderSettings.width = Int(try expectNumber(arr[0], loc: loc))
                    renderSettings.height = Int(try expectNumber(arr[1], loc: loc))
                } else if case let .vec3(v) = sz {
                    renderSettings.width = Int(v.x)
                    renderSettings.height = Int(v.y)
                }
            }
            if let spp = vals.named("spp") {
                renderSettings.spp = max(1, Int(try expectNumber(spp, loc: loc)))
            }
        default:
            warnings.append("line \(loc.line): unknown directive '\(name)'")
        }
    }

    private struct EvalArgs {
        let positional: [RuntimeValue]
        let namedMap: [String: RuntimeValue]
        func pos(_ i: Int) -> RuntimeValue? { i < positional.count ? positional[i] : nil }
        func named(_ k: String) -> RuntimeValue? { namedMap[k] }
    }

    private func evalArgs(_ args: [CallArg]) throws -> EvalArgs {
        var pos: [RuntimeValue] = []
        var map: [String: RuntimeValue] = [:]
        for a in args {
            let v = try evalExpr(a.value)
            if let n = a.name { map[n] = v } else { pos.append(v) }
        }
        return EvalArgs(positional: pos, namedMap: map)
    }

    private func evalExpr(_ expr: Expr) throws -> RuntimeValue {
        switch expr {
        case let .number(v, _): return .number(v)
        case let .string(s, _): return .string(s)
        case let .bool(b, _): return .bool(b)
        case let .ident(name, loc):
            guard let v = env[name] else {
                throw DSLError("undefined identifier '\(name)'", loc: loc, hint: "define '\(name)' before using it")
            }
            return v
        case let .tuple(items, loc):
            let vals = try items.map { try evalExpr($0) }
            if vals.count == 3,
               case let .number(x) = vals[0],
               case let .number(y) = vals[1],
               case let .number(z) = vals[2] {
                return .vec3(Vec3(Float(x), Float(y), Float(z)))
            }
            if vals.count == 2,
               case .number = vals[0],
               case .number = vals[1] {
                return .list(vals)
            }
            if vals.isEmpty { throw DSLError("empty tuple", loc: loc) }
            return .list(vals)
        case let .list(items, _):
            return .list(try items.map { try evalExpr($0) })
        case let .unary(op, e, loc):
            let v = try evalExpr(e)
            switch v {
            case let .number(n): return .number(op == "-" ? -n : n)
            case let .vec3(vec): return .vec3(op == "-" ? -vec : vec)
            default: throw DSLError("cannot apply unary '\(op)' to value", loc: loc)
            }
        case let .binary(op, l, r, loc):
            let lv = try evalExpr(l), rv = try evalExpr(r)
            if case let .number(a) = lv, case let .number(b) = rv {
                switch op {
                case "+": return .number(a + b)
                case "-": return .number(a - b)
                case "*": return .number(a * b)
                case "/":
                    if abs(b) < 1e-12 { throw DSLError("division by zero", loc: loc) }
                    return .number(a / b)
                default: break
                }
            }
            if case let .vec3(a) = lv, case let .vec3(b) = rv {
                switch op {
                case "+": return .vec3(a + b)
                case "-": return .vec3(a - b)
                default: break
                }
            }
            if case let .vec3(a) = lv, case let .number(b) = rv {
                if op == "*" { return .vec3(a * Float(b)) }
                if op == "/" { return .vec3(a / Float(b)) }
            }
            throw DSLError("invalid operands for '\(op)'", loc: loc)

        case let .call(name, args, loc):
            return try evalCall(name, args: args, loc: loc)

        case let .member(objExpr, member, loc):
            let obj = try evalExpr(objExpr)
            return try evalMember(obj, member: member, loc: loc)

        case let .methodCall(objExpr, method, args, loc):
            let obj = try evalExpr(objExpr)
            return try evalMethodCall(obj, method: method, args: args, loc: loc)

        case let .pipe(lhsExpr, opName, args, loc):
            let lhs = try evalExpr(lhsExpr)
            guard case let .shape(node, aabb, matIdx) = lhs else {
                throw DSLError("'| \(opName)' requires a 3D shape on the left", loc: loc)
            }
            return try applyPipeOp(node: node, aabb: aabb, matIdx: matIdx, op: opName, args: args, loc: loc)
        }
    }

    private func evalCall(_ name: String, args: [CallArg], loc: SourceLoc) throws -> RuntimeValue {
        let a = try evalArgs(args)
        switch name {
        // Math helpers
        case "sin": return .number(sin(try expectNumber(a.pos(0), loc: loc) * .pi / 180.0))
        case "cos": return .number(cos(try expectNumber(a.pos(0), loc: loc) * .pi / 180.0))
        case "sqrt": return .number(sqrt(max(0, try expectNumber(a.pos(0), loc: loc))))
        case "abs": return .number(abs(try expectNumber(a.pos(0), loc: loc)))
        case "min": return .number(min(try expectNumber(a.pos(0), loc: loc), try expectNumber(a.pos(1), loc: loc)))
        case "max": return .number(max(try expectNumber(a.pos(0), loc: loc), try expectNumber(a.pos(1), loc: loc)))
        case "clamp":
            let v = try expectNumber(a.pos(0), loc: loc)
            let lo = try expectNumber(a.pos(1), loc: loc)
            let hi = try expectNumber(a.pos(2), loc: loc)
            return .number(min(max(v, lo), hi))
        case "smoothstep":
            let e0 = try expectNumber(a.pos(0), loc: loc)
            let e1 = try expectNumber(a.pos(1), loc: loc)
            let x = try expectNumber(a.pos(2), loc: loc)
            let t = min(max((x - e0) / max(1e-9, e1 - e0), 0.0), 1.0)
            return .number(t * t * (3.0 - 2.0 * t))

        // 3D Primitives
        case "box":
            let sx = Float(try expectNumber(a.named("x") ?? a.named("w") ?? a.pos(0), loc: loc))
            let sy = Float(try expectNumber(a.named("y") ?? a.named("d") ?? a.pos(1) ?? a.pos(0), loc: loc))
            let sz = Float(try expectNumber(a.named("z") ?? a.named("h") ?? a.pos(2) ?? a.pos(0), loc: loc))
            let rd = Float(try a.named("round").map { try expectNumber($0, loc: loc) } ?? 0)
            let half = simd_max(Vec3(sx, sy, sz) * 0.5 - Vec3(repeating: rd), Vec3(repeating: 1e-5))
            var node: SDFNode = .box(halfSize: half, round: rd)
            var bb = node.conservativeAABB()
            if let z0v = a.named("z0") {
                let z0 = Float(try expectNumber(z0v, loc: loc))
                let dz = z0 - bb.min.z
                (node, bb) = translateNode(node, bb, Vec3(0, 0, dz))
            }
            if let atv = a.named("at") {
                let p = try expectVec3(atv, loc: loc)
                (node, bb) = translateNode(node, bb, p)
            }
            return .shape(node, bb, 0)

        case "sphere":
            let r = Float(try expectNumber(a.named("r") ?? a.pos(0), loc: loc))
            var node: SDFNode = .sphere(radius: max(r, 1e-5))
            var bb = node.conservativeAABB()
            if let atv = a.named("at") {
                (node, bb) = translateNode(node, bb, try expectVec3(atv, loc: loc))
            }
            return .shape(node, bb, 0)

        case "cyl", "cylinder":
            let r = Float(try expectNumber(a.named("r") ?? a.pos(0), loc: loc))
            let h = Float(try expectNumber(a.named("h") ?? a.pos(1), loc: loc))
            let rd = Float(try a.named("round").map { try expectNumber($0, loc: loc) } ?? 0)
            var node: SDFNode = .cylinder(radius: max(r - rd, 1e-5), halfHeight: max(h * 0.5 - rd, 1e-5), round: rd)
            var bb = node.conservativeAABB()
            if let z0v = a.named("z0") {
                let z0 = Float(try expectNumber(z0v, loc: loc))
                (node, bb) = translateNode(node, bb, Vec3(0, 0, z0 - bb.min.z))
            }
            if let atv = a.named("at") {
                (node, bb) = translateNode(node, bb, try expectVec3(atv, loc: loc))
            }
            return .shape(node, bb, 0)

        case "cone":
            let r0 = Float(try expectNumber(a.named("r0") ?? a.pos(0), loc: loc))
            let r1 = Float(try expectNumber(a.named("r1") ?? a.pos(1), loc: loc))
            let h = Float(try expectNumber(a.named("h") ?? a.pos(2), loc: loc))
            var node: SDFNode = .cone(r0: max(r0, 1e-5), r1: max(r1, 0), halfHeight: max(h * 0.5, 1e-5))
            var bb = node.conservativeAABB()
            if let z0v = a.named("z0") {
                let z0 = Float(try expectNumber(z0v, loc: loc))
                (node, bb) = translateNode(node, bb, Vec3(0, 0, z0 - bb.min.z))
            }
            return .shape(node, bb, 0)

        case "torus":
            let R = Float(try expectNumber(a.named("R") ?? a.named("major") ?? a.pos(0), loc: loc))
            let r = Float(try expectNumber(a.named("r") ?? a.named("minor") ?? a.pos(1), loc: loc))
            let node: SDFNode = .torus(majorR: max(R, 1e-5), minorR: max(r, 1e-5))
            return .shape(node, node.conservativeAABB(), 0)

        case "text", "text3d":
            guard case let .string(text)? = a.pos(0) ?? a.named("text") else {
                throw DSLError("expected a text string",loc:loc)
            }
            let size = Float(try expectNumber(a.named("size") ?? a.pos(1), loc:loc))
            let h = Float(try expectNumber(a.named("h") ?? a.named("depth") ?? a.pos(2), loc:loc))
            let tracking = Float(try expectNumber(a.named("tracking") ?? .number(0),loc:loc))
            var font: String?
            if let arg = a.named("font") {
                guard case let .string(name) = arg else { throw DSLError("font must be a string",loc:loc) }
                font = name
            }
            let solid = try Lettering.solid(text,size:size,height:h,tracking:tracking,font:font)
            return .shape(solid,solid.conservativeAABB(),0)

        case "circle2d":
            let radius = try expectNumber(a.named("r") ?? a.pos(0), loc: loc)
            let samples = try expectNumber(a.named("segments") ?? .number(48), loc: loc)
            guard let n = Int(exactly: samples), (3...512).contains(n), radius > 0 else {
                throw DSLError("expected positive radius and 3..512 segments", loc: loc)
            }
            return sketchValue((0..<n).map { Sketch.polar(radius,2*Double.pi*Double($0)/Double(n)) })
        case "rect2d":
            let w = Float(try expectNumber(a.named("w") ?? a.pos(0), loc: loc))
            let d = Float(try expectNumber(a.named("d") ?? a.pos(1), loc: loc))
            let r = Float(try expectNumber(a.named("round") ?? .number(0), loc: loc))
            return try sketchValue(Sketch.roundedRect(width:w, depth:d, radius:r))
        case "thread":
            let diameter = Float(try expectNumber(a.named("d") ?? a.pos(0),loc:loc))
            let pitch = Float(try expectNumber(a.named("pitch") ?? a.pos(1),loc:loc))
            let height = Float(try expectNumber(a.named("h") ?? a.pos(2),loc:loc))
            let depth = Float(try expectNumber(a.named("depth") ?? .number(Double(pitch)*0.6),loc:loc))
            guard case let .string(hand) = a.named("hand") ?? .string("right"),
                  ["right","left"].contains(hand), diameter.isFinite, pitch.isFinite,
                  pitch >= 1e-6, height > 0, height/pitch <= 64.00001, depth > 0, depth < diameter/2 else {
                throw DSLError("expected thread(d,pitch,h,depth,hand) with positive pitch, height up to 64 turns, depth below radius, left or right hand",loc:loc)
            }
            let node = SDFNode.thread(ScrewThread(radius:diameter/2,halfHeight:height/2,
                pitch:pitch,depth:depth,hand:hand=="right" ? 1 : -1))
            return .shape(node,node.conservativeAABB(),0)
        case "gear":
            let raw = try expectNumber(a.named("teeth") ?? a.pos(0),loc:loc)
            let module = try expectNumber(a.named("module") ?? a.pos(1),loc:loc)
            let h = Float(try expectNumber(a.named("h") ?? a.pos(2),loc:loc))
            let pressure = try expectNumber(a.named("pressure") ?? .number(20),loc:loc)
            let bore = try expectNumber(a.named("bore") ?? .number(0),loc:loc)
            guard let teeth = Int(exactly:raw), h > 0, bore >= 0, bore < (raw-2.5)*module else {
                throw DSLError("expected integer teeth, positive h and bore diameter below the root diameter", loc:loc)
            }
            let outline = try Sketch.spur(teeth:teeth,module:module,pressure:pressure)
            var gear = SDFNode.profile(outline,halfHeight:h/2,revolve:false)
            if bore > 0 {
                gear = .subtract(gear,.cylinder(radius: Float(bore/2),halfHeight:h,round:0),k:0)
            }
            return .shape(gear,gear.conservativeAABB(),0)
        case "resample":
            let raw = try expectNumber(a.named("count") ?? a.pos(1), loc: loc)
            guard let count = Int(exactly: raw), (2...512).contains(count),
                  case let .list(items)? = a.named("points") ?? a.pos(0), (2...512).contains(items.count) else {
                throw DSLError("resample requires a path and count in 2..512", loc: loc)
            }
            let points = try items.map { try expectVec3($0, loc: loc) }
            let samples = try Sketch.resample(points, count: count)
            return .list(samples.map { .vec3($0) })

        case "bezier", "spline":
            let samples = try expectNumber(a.named("segments") ?? .number(24),loc:loc)
            guard case let .list(items)? = a.named("points") ?? a.pos(0), (2...32).contains(items.count),
                  let n = Int(exactly:samples), (2...256).contains(n) else {
                throw DSLError("expected 2..32 control points and 2..256 segments",loc:loc)
            }
            let controls = try items.map { try expectVec3($0,loc:loc) }
            return .list(Sketch.curve(controls,segments:n,bezier:name == "bezier").map { .vec3($0) })
        case "loft", "sweep":
            var sections: [[Vec2]] = [], heights: [Float] = []
            if name == "loft" {
                guard case let .list(profiles)? = a.named("profiles") ?? a.pos(0),
                      case let .list(z)? = a.named("z") ?? a.pos(1), z.count == profiles.count else {
                    throw DSLError("loft requires profiles and matching z heights",loc:loc)
                }
                heights = try z.map { Float(try expectNumber($0,loc:loc)) }
                sections = try profiles.map { try sketchPoints($0,loc) }
            } else {
                let points = try sketchPoints(a.named("profile") ?? a.pos(0),loc)
                guard case let .list(path)? = a.named("path") ?? a.pos(1),path.count <= 128 else {
                    throw DSLError("sweep requires a 3D path",loc:loc)
                }
                for item in path {
                    let v = try expectVec3(item,loc:loc)
                    heights.append(v.z)
                    sections.append(points.map { $0 + Vec2(v.x,v.y) })
                }
            }
            guard (2...128).contains(sections.count), sections.count * sections[0].count <= 4096,
                  zip(heights,heights.dropFirst()).allSatisfy({ $1 > $0 && $0.isFinite && $1.isFinite }),
                  sections.allSatisfy({ $0.count == sections[0].count }) else {
                throw DSLError("expected matching polygons, 2..128 increasing heights and at most 4096 total vertices",loc:loc)
            }
            if name == "loft" {
                for (a,b) in zip(sections,sections.dropFirst()) {
                    for t: Float in [0.25,0.5,0.75] {
                        let between = zip(a,b).map { $0 + ($1-$0)*t }
                        guard Profile.isSimple(between) else { throw DSLError("loft collapses between sections",loc:loc) }
                    }
                }
            }
            let node = SDFNode.loft(sections,heights)
            return .shape(node,node.conservativeAABB(),0)
        case "extrude", "revolve":
            let points = try sketchPoints(a.named("profile") ?? a.pos(0),loc)
            let lathe = name == "revolve"
            let hh = lathe ? 0 : Float(try expectNumber(a.named("h") ?? a.pos(1), loc: loc)) / 2
            guard (lathe || (hh.isFinite && hh > 0)),
                  !lathe || points.allSatisfy({ $0.x >= 0 }) else {
                throw DSLError("expected a simple 3..512 point polygon, positive extrusion height or nonnegative radii", loc: loc)
            }
            let node = SDFNode.profile(points, halfHeight: hh, revolve: lathe)
            return .shape(node, node.conservativeAABB(), 0)

        case "capsule", "tube":
            if let path = a.named("points") {
                guard case let .list(items) = path, (2...512).contains(items.count) else {
                    throw DSLError("tube points expects 2..512 points", loc: loc)
                }
                let points = try items.map { try expectVec3($0, loc: loc) }
                let r = Float(try expectNumber(a.named("r"), loc: loc))
                var tube: SDFNode?
                for (pa,pb) in zip(points,points.dropFirst()) {
                    guard r.isFinite, r > 0, simd_length(pa-pb).isFinite, simd_length(pa-pb) > 1e-7 else {
                        throw DSLError("expected positive radius and distinct path vertices", loc: loc)
                    }
                    let segment = SDFNode.capsule(a: pa, b: pb, radius: r)
                    tube = tube.map { .union($0, segment, k: 0) } ?? segment
                }
                return .shape(tube!, tube!.conservativeAABB(), 0)
            }
            let p0 = try expectVec3(a.named("from") ?? a.named("a") ?? a.pos(0), loc: loc)
            let p1 = try expectVec3(a.named("to") ?? a.named("b") ?? a.pos(1), loc: loc)
            let r = Float(try expectNumber(a.named("r") ?? a.pos(2), loc: loc))
            let node: SDFNode = .capsule(a: p0, b: p1, radius: max(r, 1e-5))
            return .shape(node, node.conservativeAABB(), 0)

        case "hex":
            let r = Float(try expectNumber(a.named("r") ?? a.pos(0), loc: loc))
            let h = Float(try expectNumber(a.named("h") ?? a.pos(1), loc: loc))
            let node: SDFNode = .hexPrism(radius: max(r, 1e-5), halfHeight: max(h * 0.5, 1e-5))
            return .shape(node, node.conservativeAABB(), 0)

        default:
            throw DSLError("unknown function '\(name)'", loc: loc, hint: "available shapes: box, cyl, cone, sphere, torus, capsule, hex, tube, extrude, revolve, loft, sweep, gear")
        }
    }

    private func evalMember(_ obj: RuntimeValue, member: String, loc: SourceLoc) throws -> RuntimeValue {
        switch obj {
        case let .shape(_, aabb, _):
            switch member {
            case "top":
                return .anchor(Anchor(point: Vec3(aabb.center.x, aabb.center.y, aabb.max.z), normal: Vec3(0, 0, 1), sourcePart: "", sourceAABB: aabb))
            case "bottom":
                return .anchor(Anchor(point: Vec3(aabb.center.x, aabb.center.y, aabb.min.z), normal: Vec3(0, 0, -1), sourcePart: "", sourceAABB: aabb))
            case "center":
                return .vec3(aabb.center)
            case "min":
                return .vec3(aabb.min)
            case "max":
                return .vec3(aabb.max)
            case "size":
                return .vec3(aabb.size)
            case "height":
                return .number(Double(aabb.size.z))
            case "width":
                return .number(Double(aabb.size.x))
            case "depth":
                return .number(Double(aabb.size.y))
            default:
                throw DSLError("unknown shape member '.\(member)'", loc: loc, hint: "use .top, .bottom, .center, .min, .max, .size, .side(\"+X\")")
            }
        case let .vec3(v):
            switch member {
            case "x": return .number(Double(v.x))
            case "y": return .number(Double(v.y))
            case "z": return .number(Double(v.z))
            default: throw DSLError("unknown vector member '.\(member)'", loc: loc)
            }
        case let .anchor(anc):
            switch member {
            case "x": return .number(Double(anc.point.x))
            case "y": return .number(Double(anc.point.y))
            case "z": return .number(Double(anc.point.z))
            case "point": return .vec3(anc.point)
            default: throw DSLError("unknown anchor member '.\(member)'", loc: loc)
            }
        default:
            throw DSLError("cannot access '.\(member)' on this value", loc: loc)
        }
    }

    private func evalMethodCall(_ obj: RuntimeValue, method: String, args: [CallArg], loc: SourceLoc) throws -> RuntimeValue {
        guard case let .shape(_, aabb, _) = obj else {
            throw DSLError("method '.\(method)()' requires a shape", loc: loc)
        }
        let a = try evalArgs(args)
        if method == "side" {
            guard let sv = a.pos(0), case let .string(dirStr) = sv else {
                throw DSLError(".side() expects direction string like \"+X\", \"-X\", \"+Y\", \"-Y\", \"+Z\", \"-Z\"", loc: loc)
            }
            let c = aabb.center
            switch dirStr.uppercased() {
            case "+X", "X", "RIGHT":
                return .anchor(Anchor(point: Vec3(aabb.max.x, c.y, c.z), normal: Vec3(1, 0, 0), sourcePart: "", sourceAABB: aabb))
            case "-X", "LEFT":
                return .anchor(Anchor(point: Vec3(aabb.min.x, c.y, c.z), normal: Vec3(-1, 0, 0), sourcePart: "", sourceAABB: aabb))
            case "+Y", "Y", "BACK":
                return .anchor(Anchor(point: Vec3(c.x, aabb.max.y, c.z), normal: Vec3(0, 1, 0), sourcePart: "", sourceAABB: aabb))
            case "-Y", "FRONT":
                return .anchor(Anchor(point: Vec3(c.x, aabb.min.y, c.z), normal: Vec3(0, -1, 0), sourcePart: "", sourceAABB: aabb))
            case "+Z", "Z", "TOP":
                return .anchor(Anchor(point: Vec3(c.x, c.y, aabb.max.z), normal: Vec3(0, 0, 1), sourcePart: "", sourceAABB: aabb))
            case "-Z", "BOTTOM":
                return .anchor(Anchor(point: Vec3(c.x, c.y, aabb.min.z), normal: Vec3(0, 0, -1), sourcePart: "", sourceAABB: aabb))
            default:
                throw DSLError("invalid side '\(dirStr)'", loc: loc, hint: "use +X, -X, +Y, -Y, +Z, -Z")
            }
        }
        throw DSLError("unknown shape method '.\(method)()'", loc: loc)
    }

    // MARK: - Pipeline Operators (Transforms, Booleans, Constraints, Materials)

    private func applyPipeOp(
        node: SDFNode,
        aabb: AABB,
        matIdx: Int32,
        op: String,
        args: [CallArg],
        loc: SourceLoc
    ) throws -> RuntimeValue {
        let a = try evalArgs(args)
        switch op {
        case "at", "move", "translate":
            let offset: Vec3
            if let v0 = a.pos(0), case let .vec3(vec) = v0 {
                offset = vec
            } else {
                let x = Float(try a.pos(0).map { try expectNumber($0, loc: loc) } ?? 0)
                let y = Float(try a.pos(1).map { try expectNumber($0, loc: loc) } ?? 0)
                let z = Float(try a.pos(2).map { try expectNumber($0, loc: loc) } ?? 0)
                offset = Vec3(x, y, z)
            }
            let (n, bb) = translateNode(node, aabb, offset)
            return .shape(n, bb, matIdx)

        case "z0":
            let targetZ = Float(try expectNumber(a.pos(0), loc: loc))
            let (n, bb) = translateNode(node, aabb, Vec3(0, 0, targetZ - aabb.min.z))
            return .shape(n, bb, matIdx)

        case "rot", "rotate":
            let rx = Float(try a.pos(0).map { try expectNumber($0, loc: loc) } ?? 0)
            let ry = Float(try a.pos(1).map { try expectNumber($0, loc: loc) } ?? 0)
            let rz = Float(try a.pos(2).map { try expectNumber($0, loc: loc) } ?? 0)
            let m = Mat4Util.rotationXYZ(Vec3(rx, ry, rz))
            let inv = Mat4Util.rotX(-rx) * Mat4Util.rotY(-ry) * Mat4Util.rotZ(-rz)
            let n: SDFNode = .transform(node, matrix: m, invMatrix: inv, uniformScale: 1.0)
            let rightAngles = [rx, ry, rz].allSatisfy { $0.truncatingRemainder(dividingBy: 90) == 0 }
            return .shape(n, rightAngles ? aabb.transformed(by: m) : n.exactAABB(), matIdx)

        case "scale":
            let s = Float(try expectNumber(a.pos(0), loc: loc))
            let safeS = max(abs(s), 1e-4)
            let m = Mat4Util.scale(Vec3(repeating: safeS))
            let inv = Mat4Util.scale(Vec3(repeating: 1.0 / safeS))
            let n: SDFNode = .transform(node, matrix: m, invMatrix: inv, uniformScale: safeS)
            return .shape(n, aabb.transformed(by: m), matIdx)

        case "fillet", "round":
            let r = Float(try expectNumber(a.pos(0), loc: loc))
            let n: SDFNode = .round(node, radius: r)
            return .shape(n, aabb.expanded(by: r), matIdx)

        case "shell":
            let t = Float(try expectNumber(a.pos(0), loc: loc))
            let n: SDFNode = .shell(node, thickness: max(t, 1e-4))
            return .shape(n, aabb.expanded(by: t * 0.5), matIdx)

        case "mirror":
            var mask: Int32 = 1
            if let s = a.pos(0), case let .string(str) = s {
                mask = 0
                let up = str.uppercased()
                if up.contains("X") { mask |= 1 }
                if up.contains("Y") { mask |= 2 }
                if up.contains("Z") { mask |= 4 }
            }
            let n: SDFNode = .mirror(node, axisMask: mask)
            return .shape(n, n.exactAABB(), matIdx)

        case "radial":
            let rawCount = try expectNumber(a.pos(0), loc: loc)
            guard let count = Int32(exactly: rawCount), count > 0 else {
                throw DSLError("radial count must be a positive integer", loc: loc)
            }
            let n: SDFNode = .radial(node, count: count)
            if case let .radial(child, _) = n, let prism = Prism.make(child, segments: 72),
               count <= 512, count > 1, prism.loops.allSatisfy({ $0.allSatisfy { abs(atan2($0.y,$0.x)) < Float.pi / Float(count) } }) {
                var bounds = AABB.empty
                for k in 0..<Int(count) {
                    bounds = bounds.union(aabb.transformed(by: Mat4Util.rotZ(Float(k)*360/Float(count))))
                }
                return .shape(n, bounds, matIdx)
            }
            return .shape(n, n.exactAABB(), matIdx)

        case "taper", "curve", "lattice":
            let warp: Warp
            if op == "lattice" {
                let grid = try expectVec3(a.named("grid") ?? .vec3(Vec3(repeating:2)), loc:loc)
                guard case let .list(items)? = a.named("offsets") ?? a.pos(0) else {
                    throw DSLError("lattice needs a list of control offsets",loc:loc)
                }
                warp = try Warp.cage(aabb,grid:grid,offsets:items.map { try expectVec3($0,loc:loc) })
            } else if op == "taper" {
                let bottom = Float(try expectNumber(a.named("bottom") ?? .number(1),loc:loc))
                let top = Float(try expectNumber(a.named("top") ?? a.pos(0),loc:loc))
                let c = aabb.center
                warp = try Warp.guide(aabb,rows:[Vec4(c.x,c.y,aabb.min.z,bottom),Vec4(c.x,c.y,aabb.max.z,top)])
            } else {
                guard case let .list(items)? = a.named("path") ?? a.pos(0) else {
                    throw DSLError("curve needs a path through the shape's full height",loc:loc)
                }
                warp = try Warp.guide(aabb,rows:items.map { Vec4(try expectVec3($0,loc:loc),1) })
            }
            let n: SDFNode = .warp(node,warp)
            // Keep the analytic cage envelope. Projected SDF extrema can
            // overshoot after step scaling and break a following curve.
            return .shape(n,warp.bounds,matIdx)

        case "twist":
            let degPerM = Float(try expectNumber(a.pos(0), loc: loc))
            let n: SDFNode = .twist(node, amount: degPerM * .pi / 180.0)
            return .shape(n, n.exactAABB(), matIdx)

        case "bend":
            let degPerM = Float(try expectNumber(a.pos(0), loc: loc))
            let n: SDFNode = .bend(node, amount: degPerM * .pi / 180.0)
            return .shape(n, n.exactAABB(), matIdx)

        case "array":
            let step = try expectVec3(a.named("step") ?? a.pos(0), loc: loc)
            let count = try expectVec3(a.named("count") ?? a.pos(1), loc: loc)
            for i in 0..<3 {
                guard count[i] >= 1, count[i] <= 1_000_000, count[i].rounded() == count[i],
                      count[i] == 1 || step[i] > 0 else {
                    throw DSLError("array requires positive integer counts and positive spacing on repeated axes", loc: loc)
                }
            }
            let n: SDFNode = .repeatLinear(node, step: step, count: count)
            return .shape(n, n.conservativeAABB(), matIdx)

        // MARK: - Booleans (with optional `at=[...]` batch placement!)
        case "add", "union", "smooth_add":
            let k = Float(try a.named("k").map { try expectNumber($0, loc: loc) } ?? (op == "smooth_add" ? 0.005 : 0.0))
            let instances = try booleanParts(a.pos(0), at: a.named("at"), loc: loc)
            var curN = node
            var curBB = aabb
            for (instN, instBB) in instances {
                curN = .union(curN, instN, k: k)
                curBB = curBB.union(instBB).expanded(by: k * 0.25)
            }
            return .shape(curN, curBB, matIdx)

        case "cut", "sub", "smooth_cut":
            let k = Float(try a.named("k").map { try expectNumber($0, loc: loc) } ?? (op == "smooth_cut" ? 0.004 : 0.0))
            let instances = try booleanParts(a.pos(0), at: a.named("at"), loc: loc)
            var curN = node
            for (instN, instBB) in instances {
                if !aabb.overlaps(instBB.expanded(by: k + 1e-4)) {
                    warnings.append("line \(loc.line): cut() tool does not overlap target shape (missed cut)")
                }
                curN = .subtract(curN, instN, k: k)
            }
            return .shape(curN, curN.exactAABB(), matIdx)

        case "intersect", "smooth_intersect":
            let k = Float(try a.named("k").map { try expectNumber($0, loc: loc) } ?? (op == "smooth_intersect" ? 0.004 : 0.0))
            guard let targetVal = a.pos(0), case let .shape(other, _, _) = targetVal else {
                throw DSLError("'\(op)' requires a shape argument", loc: loc)
            }
            let n: SDFNode = .intersect(node, other, k: k)
            return .shape(n, n.exactAABB(), matIdx)

        // MARK: - Constraint-First Placement Operators!
        case "rest_on":
            let targetZ: Float
            if let v = a.pos(0) {
                switch v {
                case let .shape(_, tbb, _): targetZ = tbb.max.z
                case let .anchor(anc): targetZ = anc.point.z
                case let .number(z): targetZ = Float(z)
                default: throw DSLError("rest_on() expects a shape, anchor (e.g. table.top), or number", loc: loc)
                }
            } else {
                targetZ = 0
            }
            let offset = Float(try a.named("offset").map { try expectNumber($0, loc: loc) } ?? 0)
            let dz = (targetZ + offset) - aabb.min.z
            let (n, bb) = translateNode(node, aabb, Vec3(0, 0, dz))
            return .shape(n, bb, matIdx)

        case "under":
            guard let v = a.pos(0) else { throw DSLError("under() expects a shape or anchor", loc: loc) }
            let targetZ: Float
            switch v {
            case let .shape(_, tbb, _): targetZ = tbb.min.z
            case let .anchor(anc): targetZ = anc.point.z
            case let .number(z): targetZ = Float(z)
            default: throw DSLError("under() expects a shape or anchor", loc: loc)
            }
            let offset = Float(try a.named("offset").map { try expectNumber($0, loc: loc) } ?? 0)
            let dz = (targetZ - offset) - aabb.max.z
            let (n, bb) = translateNode(node, aabb, Vec3(0, 0, dz))
            return .shape(n, bb, matIdx)

        case "center_on":
            guard let v = a.pos(0) else { throw DSLError("center_on() expects a shape or anchor", loc: loc) }
            let tCenter: Vec3
            let tTop: Float
            switch v {
            case let .shape(_, tbb, _):
                tCenter = tbb.center; tTop = tbb.max.z
            case let .anchor(anc):
                tCenter = anc.point; tTop = anc.point.z
            default:
                throw DSLError("center_on() expects a shape or anchor", loc: loc)
            }
            let delta = Vec3(tCenter.x - aabb.center.x, tCenter.y - aabb.center.y, tTop - aabb.min.z)
            let (n, bb) = translateNode(node, aabb, delta)
            return .shape(n, bb, matIdx)

        case "align":
            guard let v = a.pos(0) else { throw DSLError("align() expects a target shape or anchor", loc: loc) }
            let tc: Vec3
            switch v {
            case let .shape(_, tbb, _): tc = tbb.center
            case let .anchor(anc): tc = anc.point
            case let .vec3(p): tc = p
            default: throw DSLError("align() expects a shape, anchor, or point", loc: loc)
            }
            var axisStr = "xy"
            if let ax = a.named("axis") ?? a.pos(1), case let .string(s) = ax { axisStr = s.lowercased() }
            var delta = Vec3.zero
            if axisStr.contains("x") { delta.x = tc.x - aabb.center.x }
            if axisStr.contains("y") { delta.y = tc.y - aabb.center.y }
            if axisStr.contains("z") { delta.z = tc.z - aabb.center.z }
            let (n, bb) = translateNode(node, aabb, delta)
            return .shape(n, bb, matIdx)

        case "attach":
            guard let v = a.pos(0), case let .anchor(anc) = v else {
                throw DSLError("attach() requires an anchor like body.side(\"+X\") or body.top", loc: loc)
            }
            let overlap = Float(try a.named("overlap").map { try expectNumber($0, loc: loc) } ?? 0.0)
            let extraOffset = try a.named("offset").map { try expectVec3($0, loc: loc) } ?? .zero
            // Align my center along tangent axes, and snap my opposite face onto anchor.point shifted inward by overlap
            let myHalf = aabb.halfSize
            let targetCenter = anc.point + anc.normal * (abs(simd_dot(anc.normal, myHalf)) - overlap) + extraOffset
            let delta = targetCenter - aabb.center
            let (n, bb) = translateNode(node, aabb, delta)
            return .shape(n, bb, matIdx)

        // MARK: - Materials
        case "fur","grass":
            func positive(_ key:String, _ fallback:Double, _ limits: ClosedRange<Float>) throws -> Float {
                let v=Float(try expectNumber(a.named(key) ?? .number(fallback),loc:loc))
                guard limits.contains(v) else { throw DSLError("invalid fibre " + key,loc:loc) }
                return v
            }
            let grass=op=="grass"
            let length=try positive("length",grass ? 0.04 : 0.015,0.000001...10)
            let density=try positive("density",20000,0.01...1e10)
            let width=try positive("width",Double(length)*(grass ? 0.055:0.035),0.0000001...length)
            let curl=try positive("curl",grass ? 0:0.35,0...3)
            guard let seed=UInt32(exactly:try expectNumber(a.named("seed") ?? .number(1),loc:loc)) else { throw DSLError("invalid strand seed",loc:loc) }
            var m=materials[Int(matIdx)]
            m.surface.fur=Strands(length:length,density:density,width:width,curl:curl,grass:grass,seed:seed)
            let index=Int32(materials.count)
            materials.append(m)
            return .shape(.material(node,matIndex:index),aabb,index)
        case "unwrap", "uv":
            var m = materials[Int(matIdx)]
            guard case let .string(mode) = a.named("mode") ?? a.pos(0) ?? .string("atlas"),
                  ["atlas","box"].contains(mode),
                  let padding = UInt32(exactly: try expectNumber(a.named("padding") ?? .number(3),loc:loc)),
                  padding <= 32 else { throw DSLError("unwrap mode must be atlas or box with padding 0..32",loc:loc) }
            m.surface.mapping = mode
            m.surface.padding = padding
            let index = Int32(materials.count)
            materials.append(m)
            return .shape(.material(node,matIndex:index),aabb,index)

        case "mat", "material":
            var m = MaterialDef()
            if let p0 = a.pos(0), case let .string(presetName) = p0 {
                if let preset = MaterialDef.preset(presetName) {
                    m = preset
                } else {
                    m.name = presetName
                    warnings.append("line \(loc.line): unknown material preset '\(presetName)', using default")
                }
            }
            let previous = materials[Int(matIdx)].surface
            m.surface.fur = previous.fur
            m.surface.mapping = previous.mapping
            m.surface.padding = previous.padding
            func factor(_ key:String, _ fallback: Float, _ range: ClosedRange<Float> = 0...1) throws -> Float {
                guard let arg = a.named(key) else { return fallback }
                let value = Float(try expectNumber(arg,loc:loc))
                guard range.contains(value) else { throw DSLError("\(key) outside \(range)",loc:loc) }
                return value
            }
            m.surface.coat = try factor("clearcoat",m.surface.coat)
            m.surface.coatRoughness = try factor("coat_roughness",m.surface.coatRoughness)
            m.surface.ior = try factor("ior",m.surface.ior,1...3)
            m.surface.transmission = try factor("transmission",m.surface.transmission)
            m.surface.sheen = try factor("sheen",m.surface.sheen)
            m.surface.anisotropy = try factor("anisotropy",m.surface.anisotropy)
            m.surface.repeatUV = try factor("tile",1,0.001...1000)
            for slot in ["texture","normal_map","orm"] {
                guard let arg = a.named(slot) else { continue }
                guard case let .string(path) = arg else { throw DSLError("expected a local image path",loc:loc) }
                try m.surface.image(path,slot:slot,relativeTo:assetRoot ?? URL(fileURLWithPath:FileManager.default.currentDirectoryPath))
                if slot == "texture" { m.color = Vec3(repeating:1) }
                if slot == "orm" { m.roughness = 1; m.metallic = 1 }
            }
            if let c = a.named("color") {
                if case let .string(hex) = c {
                    guard hex.hasPrefix("#"), hex.utf8.count == 7, hex.dropFirst().allSatisfy({ $0.isHexDigit }),
                          let bits = UInt32(hex.dropFirst(), radix: 16) else {
                        throw DSLError("expected an sRGB color in #RRGGBB format", loc: loc)
                    }
                    let rgb = Vec3(Float(bits >> 16), Float((bits >> 8) & 255), Float(bits & 255))
                    m.color = MaterialDef.srgbToLinear(rgb / 255)
                } else {
                    m.color = MaterialDef.srgbToLinear(try expectVec3(c, loc: loc))
                }
            }
            if let met = a.named("metallic") { m.metallic = clamp(Float(try expectNumber(met, loc: loc)), 0, 1) }
            if let rgh = a.named("roughness") { m.roughness = clamp(Float(try expectNumber(rgh, loc: loc)), 0.04, 1) }
            if let em = a.named("emission") { m.emission = max(0, Float(try expectNumber(em, loc: loc))) }
            if let sc = a.named("scale") { m.patternScale = max(0.1, Float(try expectNumber(sc, loc: loc))) }
            if let pat = a.named("pattern"), case let .string(ps) = pat {
                switch ps.lowercased() {
                case "wood": m.pattern = 1
                case "checker", "carbon": m.pattern = 2
                case "brushed": m.pattern = 3
                case "marble": m.pattern = 4
                case "windows", "city": m.pattern = 5
                case "factory", "grid": m.pattern = 6
                default: m.pattern = 0
                }
            }
            let idx = Int32(materials.count)
            materials.append(m)
            return .shape(.material(node, matIndex: idx), aabb, idx)

        default:
            throw DSLError("unknown pipeline operator '\(op)'", loc: loc, hint: "check `solv3d spec` for supported operators")
        }
    }

    private func booleanParts(_ value: RuntimeValue?, at: RuntimeValue?, loc: SourceLoc) throws -> [(SDFNode, AABB)] {
        if case let .shape(child, bounds, _)? = value {
            return try expandInstances(child, bounds, atArg: at, loc: loc)
        }
        guard case let .list(items)? = value, (1...512).contains(items.count), at == nil else {
            throw DSLError("expected a shape with optional at= or a list of placed shapes", loc: loc)
        }
        return try items.map { item in
            guard case let .shape(child, bounds, _) = item else {
                throw DSLError("expected a list of shapes", loc: loc)
            }
            return (child, bounds)
        }
    }

    private func expandInstances(_ node: SDFNode, _ bb: AABB, atArg: RuntimeValue?, loc: SourceLoc) throws -> [(SDFNode, AABB)] {
        guard let atArg else { return [(node, bb)] }
        if case let .vec3(p) = atArg {
            return [translateNode(node, bb, p)]
        }
        if case let .list(items) = atArg {
            return try items.map { item in
                let p = try expectVec3(item, loc: loc)
                return translateNode(node, bb, p)
            }
        }
        throw DSLError("'at=' expects a point (x,y,z) or list of points", loc: loc)
    }

    private func translateNode(_ node: SDFNode, _ aabb: AABB, _ delta: Vec3) -> (SDFNode, AABB) {
        if simd_length(delta) < 1e-7 { return (node, aabb) }
        let m = Mat4Util.translation(delta)
        let inv = Mat4Util.translation(-delta)
        let n: SDFNode = .transform(node, matrix: m, invMatrix: inv, uniformScale: 1.0)
        return (n, AABB(min: aabb.min + delta, max: aabb.max + delta))
    }

    private func sketchValue(_ points: [Vec2]) -> RuntimeValue {
        .list(points.map { .list([.number(Double($0.x)), .number(Double($0.y))]) })
    }

    private func sketchPoints(_ value: RuntimeValue?, _ loc: SourceLoc) throws -> [Vec2] {
        guard case let .list(items)? = value else { throw DSLError("expected a profile of (x,y) pairs",loc:loc) }
        var points = try items.map { item -> Vec2 in
            guard case let .list(pair) = item, pair.count == 2 else { throw DSLError("expected a 2D point",loc:loc) }
            return try Vec2(Float(expectNumber(pair[0],loc:loc)),Float(expectNumber(pair[1],loc:loc)))
        }
        if points.first == points.last && !points.isEmpty { points.removeLast() }
        guard Profile.isSimple(points) else { throw DSLError("expected a simple polygon of 3..512 vertices",loc:loc) }
        return points
    }

    private func expectNumber(_ val: RuntimeValue?, loc: SourceLoc) throws -> Double {
        guard let val else { throw DSLError("missing required numeric argument", loc: loc) }
        if case let .number(n) = val { return n }
        throw DSLError("expected number", loc: loc)
    }

    private func expectVec3(_ val: RuntimeValue?, loc: SourceLoc) throws -> Vec3 {
        guard let val else { throw DSLError("missing required 3D vector argument", loc: loc) }
        if case let .vec3(v) = val { return v }
        if case let .list(arr) = val, arr.count == 3,
           case let .number(x) = arr[0], case let .number(y) = arr[1], case let .number(z) = arr[2] {
            return Vec3(Float(x), Float(y), Float(z))
        }
        throw DSLError("expected 3D vector (x, y, z)", loc: loc)
    }
}
