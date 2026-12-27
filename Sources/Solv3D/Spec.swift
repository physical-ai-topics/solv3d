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
    - `text("B08",size=14mm,h=2mm,tracking=0)` # centered raised outlines. Size is cap height.
      Built-in Latin subset. On macOS add `font="HiraginoSans-W6"` for installed Japanese glyphs.
    - `extrude([(0,0),(8mm,0),(0,5mm)], h=4mm)`  # simple XY polygon, centered on Z
    - `revolve([(0,0),(5mm,0),(4mm,6mm),(0,6mm)])`  # (radius,Z) around Z
    - `tube(points=[(0,0,0),(0,0,4mm),(4mm,0,4mm)], r=1mm)`
    - `thread(d=12mm,pitch=2mm,h=30mm,depth=1.15mm,hand="right")` # single-start helix, mesh only
      Major diameter d, radial depth (default 0.6*pitch), up to 64 turns, "left" or "right".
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

    - `taper(top=0.8,bottom=1)` scales XY about the center, linearly along Z.
    - `curve(path=points)` moves section centers to absolute XY along an increasing Z path spanning the part.
    - `lattice(grid=(2,2,2),offsets=[...])` takes one XYZ displacement per control, X fastest, then Y and Z.
      Use 2..6 controls per axis and moderate offsets. Steep changes fail validation.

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
    - Colors accept sRGB triples or "#RRGGBB" strings.
    - Presets: ceramic, walnut, oak, steel, aluminum, titanium, brass, gold, copper,
      rubber, plastic, matte, carbon, marble, emissive, anodized_orange, anodized_blue, dark_metal,
      glass, water, lacquer, velvet
    - `unwrap()` packs UV charts per part. `unwrap("box")` projects each face onto a box.
    - `mat("lacquer",clearcoat=0.8,coat_roughness=0.1,anisotropy=0.2,sheen=0.1)`
    - `mat("glass",transmission=0.95,ior=1.52)` # factors in 0..1, IOR in 1..3
    - `mat(texture="color.png",normal_map="normal.png",orm="orm.png",tile=1)`
      Local PNG/JPEG under the source directory (working directory for stdin). ORM packs occlusion,
      roughness, metallic in RGB. Textures default to box UVs. Use GLB/glTF for embedded maps.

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
    - `light(at=[(0,1,1),(1,0,1)],power=3,radius=0.2)` # area samples per source, up to 128 lights
    - `camera((0,-1,1),look=(0,0,0),focus=1.41,aperture=2mm)` # lens radius and focal distance
    - `studio("warm" | "cool" | "dark" | "daylight")`

    - `rig("human",motion="walk",phase=t,travel=0.58)` after neutral parts. Optional parts=["suit","boots"].
      Human T-pose faces -Y. Bird (wings across Y) and quadruped face +X. Feet near Z=0.
      Motions: rest, idle, walk, run, jump, human wave or bird flap. Phase is cycles, travel is metres.
      Add `pose("head",rotation=(0,0,20))` for local XYZ degrees. One rig per scene, incompatible with link.
      Render or export animated GLB/glTF. Checks only see neutral geometry. Omit --verify for skins.
      Use `--motions walk,run,idle` to bundle named actions into one GLB or FBX sharing a skin.
      For animated FBX, bind all parts to a single rig and keep camera fixed. Only bones are animated.
      For custom rigs declare `rig("custom")`, then `bone("root",head=(0,0,0),tip=(0,0,1))`.
      Children specify parent="root". Use pose() for each local rotation. Append bones to templates too.
    - `| fur(length=15mm,width=0.6mm,density=20000,curl=0.35,seed=2)` or `| grass(length=40mm)`.
      Density in strands per square metre. Placement uses the rest surface. Grass grows on upward faces.
    - `sky(sun=(-1,-1,1),haze=2)` or `hdri("sky.hdr",rotation=30,strength=1)` (local 2:1 Radiance RGBE).
    - `wind((2,0,0),time=t)`, `rain(count=1500,size=0.6mm,speed=7,wet=0.8)`, `snow(count=800)`,
      `fog(density=0.2,color=(0.2,0.3,0.4))`. Weather and strands are native trace effects only.
    - `render --shutter t=0:0.2 --steps 8 --out blur.png model.s3d` integrates independent parameter states.
      For video use `animate --param t=0:1 --blur 0.5 --steps 4 --out movie.mp4 model.s3d` (FFmpeg).
      Use .gif, .y4m or .png (numbered sequence) to write frames without FFmpeg.
    - `eval --native-exchange --export part.step --export part.fbx model.s3d` uses faceted STEP and
      binary FBX with rest skeleton/weights. Omit this flag for analytic STEP with Open CASCADE.
    - `link("base", parts=["stand"])` then `link("arm", parent="base", parts=["bar"], joint="hinge", axis=(0,0,1), limits=(-90,90))`
    Origin/axis are world-space at joint zero. A slide uses metres, a hinge uses degrees.
    CLI exit 1 indicates an error, 2 indicates failed checks. Volume measures solid material.
    `watertight` checks directed edge pairs on extracted meshes. Interference checks use samples.
    `animate --check-only --all-pairs --param t=0:1 --frames 48 --report checks.json model.s3d` includes both endpoints.
    `animate --out assembly.glb --param t=0:1 --frames 121 --fps 24 scene.s3d` exports transforms
    and the camera. Keep the shape of each part and materials fixed. Add `--verify` to gate output.
    `grasp --mass-g 500 --budget 10` runs the bundled MuJoCo bottle task. `inspect model.glb` audits a mesh.

    `render --engine trace --out model.png --spp 64 model.s3d` runs the built-in CPU path tracer.
    Use `--transparent` for cutouts or `--no-denoise` to retain raw sampling noise.
    Native exports include GLB, glTF, STL, OBJ, OFF, PLY, 3MF, AMF, X3D, WRL, URDF and MJCF.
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
