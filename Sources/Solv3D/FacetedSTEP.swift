import Foundation

#if canImport(simd) && !PORTABLE
    import simd
#endif

/// Explicit, mesh-based AP214 output. Analytic STEP still uses Open CASCADE.
struct FacetedSTEP {
    private var count = 0
    private var lines = """
        ISO-10303-21;
        HEADER;
        FILE_DESCRIPTION(('solv3d faceted solids'),'2;1');
        FILE_NAME('solv3d','2000-01-01T00:00:00',(''),(''),'solv3d','solv3d','');
        FILE_SCHEMA(('AUTOMOTIVE_DESIGN'));
        ENDSEC;
        DATA;

        """
    @discardableResult
    private mutating func add(_ body: String) -> String {
        count += 1
        let key = "#\(count)"
        lines += "\(key)=\(body);\n"
        return key
    }
    private func tuple(_ p: Vec3) -> String {
        "(\(Double(p.x)),\(Double(p.y)),\(Double(p.z)))".uppercased()
    }
    private mutating func placement(_ point: String, _ axis: Vec3, _ x: Vec3) -> String {
        let normal = add("DIRECTION('',\(tuple(axis)))")
        let ref = add("DIRECTION('',\(tuple(x)))")
        return add("AXIS2_PLACEMENT_3D('',\(point),\(normal),\(ref))")
    }

    private mutating func shells(_ mesh: ExtractedMesh) throws -> [String] {
        guard mesh.closedEdges else { throw DSLError("faceted STEP requires closed surfaces in \(mesh.name)") }
        var parents = Array(mesh.positions.indices)
        func root(_ i: Int) -> Int {
            var j = i
            while parents[j] != j {
                parents[j] = parents[parents[j]]
                j = parents[j]
            }
            return j
        }
        let ids = mesh.indices.map(Int.init)
        for i in stride(from: 0, to: ids.count, by: 3) {
            let a = root(ids[i])
            for j in 1...2 {
                let b = root(ids[i + j])
                parents[b] = a
            }
        }
        let vertices = mesh.positions.map { add("CARTESIAN_POINT('',\(tuple($0*1000)))") }
        var faces: [Int: [String]] = [:]
        var volume: [Int: Double] = [:]
        for i in stride(from: 0, to: ids.count, by: 3) {
            let a = ids[i]
            let b = ids[i + 1]
            let c = ids[i + 2]
            let k = root(a)
            let p = mesh.positions[a]
            let u = mesh.positions[b] - p
            let v = mesh.positions[c] - p
            let n = simd_cross(u, v)
            volume[k, default: 0] += Double(simd_dot(p - mesh.positions[k], n))
            let loop = add("POLY_LOOP('',(\(vertices[a]),\(vertices[b]),\(vertices[c])))")
            let bound = add("FACE_OUTER_BOUND('',\(loop),.T.)")
            let local = placement(vertices[a], simd_normalize(n), simd_normalize(u))
            let plane = add("PLANE('',\(local))")
            let face = add("FACE_SURFACE('',(\(bound)),\(plane),.T.)")
            faces[k, default: []].append(face)
        }
        return try faces.keys.sorted().map { k in
            guard volume[k, default: 0] > 0 else {
                throw DSLError("inner or reversed shells require analytic STEP")
            }
            let closed = add("CLOSED_SHELL('',(\(faces[k]!.joined(separator:","))))")
            let name = RobotLink.validName(mesh.name) ? mesh.name : "part"
            return add("FACETED_BREP('\(name)',\(closed))")
        }
    }

    mutating func encode(_ meshes: [ExtractedMesh]) throws -> Data {
        guard meshes.reduce(0, { $0 + $1.triangleCount }) <= 250_000 else {
            throw DSLError("faceted STEP exceeds 250000 triangles, lower --res or split the scene")
        }
        let app = add("APPLICATION_CONTEXT('core data for automotive mechanical design processes')")
        add("APPLICATION_PROTOCOL_DEFINITION('international standard','automotive_design',2000,\(app))")
        let ctx = add("PRODUCT_CONTEXT('',\(app),'mechanical')")
        let product = add("PRODUCT('solv3d','solv3d','',(\(ctx)))")
        let formation = add("PRODUCT_DEFINITION_FORMATION('','',\(product))")
        let design = add("PRODUCT_DEFINITION_CONTEXT('part definition',\(app),'design')")
        let def = add("PRODUCT_DEFINITION('design','',\(formation),\(design))")
        let shape = add("PRODUCT_DEFINITION_SHAPE('','',\(def))")
        add("PRODUCT_RELATED_PRODUCT_CATEGORY('part',$,(\(product)))")
        let mm = add("(LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.))")
        let rad = add("(NAMED_UNIT(*) PLANE_ANGLE_UNIT() SI_UNIT($,.RADIAN.))")
        let sr = add("(NAMED_UNIT(*) SI_UNIT($,.STERADIAN.) SOLID_ANGLE_UNIT())")
        let tol = add("UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.E-6),\(mm),'distance_accuracy_value','')")
        let units = add(
            "(GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((\(tol))) GLOBAL_UNIT_ASSIGNED_CONTEXT((\(mm),\(rad),\(sr))) REPRESENTATION_CONTEXT('','3D'))"
        )
        let origin = add("CARTESIAN_POINT('',(0.,0.,0.))")
        var items = [placement(origin, Vec3(0, 0, 1), Vec3(1, 0, 0))]
        for mesh in meshes { items += try shells(mesh) }
        let rep = add("FACETED_BREP_SHAPE_REPRESENTATION('',(\(items.joined(separator:","))),\(units))")
        add("SHAPE_DEFINITION_REPRESENTATION(\(shape),\(rep))")
        return Data((lines + "ENDSEC;\nEND-ISO-10303-21;\n").utf8)
    }
}
