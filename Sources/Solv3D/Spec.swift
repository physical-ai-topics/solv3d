import Foundation

public enum SpecText {
    /// Modeling reference for AI agents (`solv3d spec`)
    public static let full = """
    # solv3d Language Spec (Constraint-First GPU SDF + Contracts for AI Agents)

    Units: meters (Z-up, degrees). Suffixes: `mm`, `cm`, `m`, `ml`, `cm3`, `L`, `deg`.
    Names starting with `_` are helper parts (not exported/rendered).

    ## 1. Primitives (centered at origin; use `z0=` or constraints to place)
    - `box(x, y, z, round=0, z0=, at=)`
    - `cyl(r, h, round=0, z0=, at=)`
    - `cone(r0, r1, h, z0=)`
    - `sphere(r, at=)`
    - `torus(R, r)`                   # XY ring, Z axis
    - `capsule((x0,y0,z0), (x1,y1,z1), r)`
    - `extrude([(0,0),(8mm,0),(0,5mm)], h=4mm)`  # simple XY polygon, centered on Z
    - `revolve([(0,0),(5mm,0),(4mm,6mm),(0,6mm)])`  # (radius,Z) around Z
    - `tube(points=[(0,0,0),(0,0,4mm),(4mm,0,4mm)], r=1mm)`
    - `gear(teeth=20,module=2mm,h=8mm,bore=12mm,pressure=20)`  # bore diameter, sampled involute
    - `rect2d(44mm,32mm,round=5mm)` and `circle2d(9mm,segments=36)` return XY point lists
    - `loft(profiles=[foot,neck],z=[0,32mm])`  # same vertex counts, matching vertex order, increasing Z
    - `sweep(rect2d(4mm,6mm),path=[(0,0,0),(5mm,0,20mm)])`  # parallel XY sections, increasing Z
    - `bezier([(0,0,0),(0,0,10mm),(8mm,0,12mm)],segments=12)` and `spline(points)` return paths for tube
    - `resample(path,count=24)`  # evenly spaced by polyline length, includes endpoints
    - `hex(r, h)`                     # hexagonal prism (bolts/nuts)

    ## 2. Pipeline Operators (`shape | op(...)`, multiline allowed)
    Transforms & Modifiers:
    - `at(x, y, z)` / `move(x, y, z)` / `z0(z)` / `rot(rx, ry, rz)` / `scale(s)`
    - `fillet(r)` / `round(r)`        # SDF offset
    - `shell(t)`                      # hollow shell of thickness t
    - `mirror("x"|"y"|"z"|"xy")`      # symmetry copy
    - `radial(n)`                     # n-fold radial copy around Z
    - `array(step=(x,y,z), count=(nx,ny,nz))`
    - `twist(deg_per_m)` / `bend(deg_per_m)`

    Booleans (`at=[(x,y,z), ...]` or use `cut([tool1,tool2])` and `add([part1,part2])`):
    - `add(other, at=)` / `smooth_add(other, k=5mm, at=)`
    - `cut(other, at=)` / `smooth_cut(other, k=4mm, at=)`
    - `intersect(other)` / `smooth_intersect(other, k=4mm)`

    Constraint-First Placement (DO NOT hand-compute coordinates!):
    - `rest_on(target)` / `rest_on(target.top, offset=0)`
    - `under(target, offset=0)`
    - `center_on(target)`             # align XY + sit on top
    - `align(target, axis="xy"|"x"|"y"|"z"|"xyz")`
    - `attach(target.side("+X"|"-X"|"+Y"|"-Y"|"+Z"|"-Z"), overlap=0, offset=(0,0,0))`

    Anchors on any shape: `.top`, `.bottom`, `.center`, `.min`, `.max`, `.size`, `.height`, `.width`, `.depth`, `.side("+X")`

    Materials:
    - `mat("preset", color=(r,g,b), metallic=0..1, roughness=0.04..1, emission=0..10, pattern=)`
    - Colors accept sRGB triples or "#RRGGBB" strings.\n    - Presets: ceramic, walnut, oak, steel, aluminum, titanium, brass, gold, copper,
      rubber, plastic, matte, carbon, marble, emissive, anodized_orange, anodized_blue, dark_metal

    ## 3. Parameters, Auto-Optimization (`solve`), and Rattle-Style Contracts (`ensures`)
    ```
    param r = 42mm in [30mm, 65mm]
    param h = 95mm in [60mm, 140mm]
    solve(r, h) {
      volume(mug) == 115ml
      stands_upright(mug)
    }
    ensures {
      watertight(mug)
      stands_upright(mug)
      no_intersection(mug, table)
      overhang(mug) <= 0.35
      min_wall(mug) >= 2mm
    }
    ```
    Metrics: `volume(p)`, `surface_area(p)`, `height(p)`, `width(p)`, `depth(p)`,
             `overhang(p)`, `min_wall(p)`, `support_margin(p)`, `components(p)`, `clearance(a, b)`, `com_z(p)`
    Predicates: `watertight(p)`, `stands_upright(p)`, `no_intersection(a, b)`, `contact(a, b)`

    ## 4. Scene Directives & CLI Loop
    - `camera((x,y,z), look=(x,y,z), fov=36)` (auto-framed if omitted)
    - `light(at=(x,y,z), color=(r,g,b), power=2.5)`
    - `studio("warm" | "cool" | "dark" | "daylight")`

    - `link("base", parts=["stand"])` then `link("arm", parent="base", parts=["bar"], joint="hinge", axis=(0,0,1), limits=(-90,90))`
    Origin/axis are world-space at joint zero. A slide uses metres, a hinge uses degrees.
    CLI exit 1 indicates an error, 2 indicates failed checks. Volume measures solid material.
    `watertight` checks directed edge pairs on extracted meshes. Interference checks use samples.
    `animate --check-only --all-pairs --param t=0:1 --frames 48 --report checks.json model.s3d` includes both endpoints.
    `grasp --mass-g 500 --budget 10` runs the bundled MuJoCo bottle task. `inspect model.glb` audits a mesh.

    Optional exchange tools support `eval --json --export part.step model.s3d` and `inspect part.step --export part.glb`.
    Use hard booleans for STEP/IGES/BREP. For blends or deformation, export a mesh (GLB/STL/OBJ).

    With Blender installed, export rigid armatures via `--export arm.blend` or `--export arm.fbx`.
    `render --engine cycles --out model.png --spp 32 model.s3d` uses Blender CPU path tracing.

    Agent workflow:
    1. `solv3d eval --json model.s3d`           # ms-speed constraints + solve + contracts + physics JSON
    2. `solv3d diagnose --out sheet.png model.s3d` # 6-view sheet (Beauty/Front/Right/Top+COM/Section/Overhang)
    3. `solv3d variants --param r=32mm:55mm --out grid.png model.s3d` # batch design exploration
    4. `solv3d orbit --out spin.mp4 --gif spin.gif model.s3d`         # 360-deg GPU turntable video
    5. `solv3d render --out final.png --export model.glb --export model.stl model.s3d`
    """
}
