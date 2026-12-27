# Reproducing the engineering checks

The measurements below come from an Apple M4 running macOS 26.2, with a release build and MuJoCo 4.2.0. Each simulation here is deterministic for a given build and environment. The results describe these fixtures.

## From an arm script to a simulated pick

[Watch the 4.2-second control replay](media/bottle_pick_replay.mp4).

```sh
swift build -c release
python3 -m venv .venv
.venv/bin/python -m pip install numpy mujoco==4.2.0 trimesh
.build/release/solv3d grasp --budget 100 --exhaustive --out-dir out/grasp
.venv/bin/python tools/sim/replay_grasp.py out/grasp --video out/grasp/replay.mp4
```

The final command can omit `--video` for a headless numeric replay. Video encoding uses FFmpeg. The CLI looks for a Python environment under `.venv`, then `.bench-venv`, then the system PATH. Set `SOLV3D_ROOT` to the checkout if you relocate the executable, and `SOLV3D_PYTHON` to select an interpreter.

[The example](../examples/robot_arm_6dof.s3d) uses six hinge joints, two slides and a fixed base. The MJCF has eight position actuators. URDF carries joint definitions with no drive controller. Each link has its own local STL geometry and estimated diagonal inertia. The test checks that driving each axis produces consistent pad positions in both imports.

[The search](../tools/sim/design_grasp.py) varies pad thickness from 3 to 5.7 mm and width from 15 to 21.3 mm on a 10 × 10 grid. The controller increases commanded closure after slipping and backs off after excessive force or metal contact. By default the first nominal pass stops the search. With `--exhaustive` the search continues to the requested budget and retains that first passing design. It does not optimize globally. Rejected meshes are temporary. The report retains all trial metrics.

The target is a free 500 g rigid body with a 68 mm diameter cylindrical body and a 24 mm diameter cylindrical neck. The model assigns 95% of the mass to the body. Both pads and the object have sliding friction 0.45. An analytic inverse kinematics controller applies position targets over 4,200 one-millisecond steps with arm gravity compensation. Object motion comes from simulated contacts and gravity. The task enables contacts for the pads, metal jaws, palm, workpiece and plane. Other arm meshes and robot self-collision are excluded. The mesh contacts use convex hulls. Deformation, liquid motion, sensor noise, real drive limits and hardware safety remain untested.

A pass requires at least 60 mm of vertical lift throughout the transfer, opposing pad contact for at least 630 of 700 transfer steps, final position error at most 8 mm, tilt at most 5°, low residual motion, no metal contact with the object, and peak summed normal force at most 25 N. Simulation warnings fail the trial. The force cap is a simulation criterion. The target ring is a replay annotation.

| Run | Result |
|---|---|
| Nominal search | 98 of 100 combinations passed with adaptive closure. This count describes one correlated grid sweep. |
| First successful design | Candidate 003, pads 3.6 × 15 × 28 mm, each slide target −3 mm |
| Transfer | 83.58 mm peak lift, 142.62 mm target displacement, 700/700 opposed contact steps |
| Placement | 1.17 mm final position error, 15.57 N peak summed normal force during the task |
| Frozen design, one change at a time | 525 g, friction 0.405 and friction 0.495 all passed. Largest final error was 4.49 mm. |

To isolate the controller effect, repeating the original 3 mm pad at −3 mm also passed, with 4.78 mm final error. Both 3 mm and 3.6 mm pads failed at −1 and −2 mm. The data support the importance of closure in this example. They do not establish a universally superior pad.

## Geometry and motion

```sh
.venv/bin/python -m unittest discover -s tests -p 'test_*.py'
.build/release/solv3d animate --param phase=0:1 --frames 48 --check-only --all-pairs --report out/motion.json examples/atc_changer.s3d
.build/release/solv3d dataset --count 16 --seed 42 --out-dir out/mugs examples/grasp_mug_factory.s3d
.build/release/solv3d dataset --count 16 --seed 101 --out-dir out/bottles examples/grasp_bottle_factory.s3d
.venv/bin/python tests/verify_mujoco_dataset.py out/mugs out/bottles
.build/release/solv3d inspect out/mugs/asset_001.stl --export out/mug.ply
```

* Interference checks sample a 21³ lattice over the overlapping bounds with a 1 μm interior tolerance. The tool changer passed 15 visible pairs at 48 poses, including both endpoints. Narrow features and events between samples may be missed.
* The mug solver returned 175.82 mL of solid material and 103.93 mm height. Equality uses a tolerance of 3.5% with a floor of 0.000001 in the metric's base units. General shapes use approximate SDF sampling. Constant-height parts can use polygon integrals and sampled wall rays. Curved contours are discretized.
* All 32 accepted rigid assets passed the upright drop test. Five mug candidates were rejected by the generator. Independent STL checks on all 32 accepted exports found zero boundary edges, multiply shared edges, repeated directed edges or degenerate triangles. A separate rebuild of the earlier 32 saved parameter sets at mesh resolution 56 improved from 28 to 32 passing the edge checks.
* A separated 32 × 32 array now exports 1,024 GLB nodes referencing one mesh. The optimization applies to non-overlapping top-level linear arrays. STL and OBJ expand the instances.

## Platforms

`swift build -c release` produces the native CLI. On macOS the release build used Apple Silicon and Metal. The [Actions workflow](../.github/workflows/verify-platforms.yml) targets x86-64 Windows Server 2022 and 2025 with Swift 6.4.3 and Ubuntu 24.04 with the runner's Swift toolchain. Each runs CLI tests, an MCP stdio session, a CPU preview, STL and GLB export and the optional Python 3.12 exchange tests. A separate local Linux AArch64 VM used the Swift 6.3.3 static musl SDK. It ran eight GLB exports, a 96 × 72 CPU preview and a six-pose tool-changer check. The live studio is macOS-only. MuJoCo and Blender integration measurements here are from the Mac.

The Swift package builds C/C++17 dependencies from the checkout. On Windows use the Visual C++ v143 headers (14.44 with Swift 6.4.3). When a newer toolset is also present, use the [workflow's PowerShell selection](../.github/workflows/verify-platforms.yml) before building. Python 3.12 is needed for the following test harness and CAD integration. Native execution still requires the platform libraries and Swift runtime used for linking. The earlier Linux AArch64 result predates the new C++ target.

```powershell
swift build -c release
$env:SOLV3D = Join-Path (swift build -c release --show-bin-path) "solv3d.exe"
py -3.12 -m venv .cad-venv
$env:SOLV3D_PYTHON = (Resolve-Path .cad-venv\Scripts\python.exe).Path
& $env:SOLV3D_PYTHON -m pip install -r tools/requirements-cad.txt
& $env:SOLV3D_PYTHON tests/test_surface.py
& $env:SOLV3D_PYTHON tests/test_engine.py
& $env:SOLV3D_PYTHON tests/test_exchange.py
& $env:SOLV3D_PYTHON tests/test_mcp.py
& $env:SOLV3D eval --json --export out/drive.step examples/drive_gear.s3d
```

## Native surfaces and motion

```sh
python3 tests/test_surface.py -v
.build/release/solv3d render --size 720x500 --spp 32 --out out/sensor.png --export out/sensor.glb examples/optical_sensor.s3d
.build/release/solv3d animate --param t=0:1 --frames 121 --fps 24 --out out/arm.glb examples/robot_arm_6dof.s3d
blender --background --factory-startup --python-exit-code 1 --python tests/verify_clip.py -- out/arm.glb
```

* The standalone test relocates the executable, sets a nonexistent Python path and renders a transparent-capable native preview plus ten mesh formats. GLB and glTF carry materials and embedded maps. OBJ includes UVs. Use the remaining mesh formats for geometry.
* `text("B08",size=14mm,h=2mm)` extrudes centered, flattened glyph outlines. The size refers to capital height. Counters survive STEP export as polygonal holes. The built-in subset covers Latin text and selected Greek and Cyrillic characters. Installed fonts such as `font="HiraginoSans-W6"` require Core Text on macOS. Limits are one line, 100 Unicode scalars and 8,192 outline points.
* The [handle](../examples/flex_handle.s3d) tapers in XY and shifts its horizontal sections along an increasing-Z path. For a lattice, list XYZ offsets in X-major order with X varying fastest, then Y and Z. Use 2 to 6 controls per axis. The inverse mapping rejects large gradients that could fold the grid.
* `unwrap()` packs charts separately for each mesh. Use `padding=3` for three pixels at the nominal 1,024-pixel atlas resolution. `unwrap("box")` projects and overlaps faces. The latter is the default for mapped materials without explicit UVs. Use local PNG/JPEG files relative to the script directory or the working directory for stdin. Keep each file below 32 MiB. Set `texture=` for sRGB color, `normal_map=` for tangent-space normals and `orm=` for occlusion, roughness and metalness in RGB. Factors multiply the maps.
* `render --engine trace` traces up to eight bounces through a triangle hierarchy. `render` automatically selects this path for advanced materials, lens blur, multiple lights, area lights and transparent backgrounds. Set `--spp 64` or higher for reflective surfaces. Use `--no-denoise` to disable edge-aware filtering. Diagnostic views use simpler shading. Glass uses approximate Fresnel sampling and opaque shadow rays. GLB represents round lights as points. Lens blur and procedural shading are render effects.
* The [screw](../examples/lead_screw.s3d) has a 12 mm major diameter and 2 mm pitch. The single-start thread has flat roots and crests. Standalone thread meshes follow the helix directly. Threaded holes use the sampled field, so check mesh resolution against the pitch. This example specifies no manufacturing tolerance class.
* GLB clips interpolate sampled position, rotation and uniform scale for each visible part and the explicit camera pose. Changing geometry, material, light or field of view causes an error. Apply animated transforms after boolean operations and sample fast turns frequently enough to keep steps below 180 degrees. The duration is `(frames - 1) / fps`. Use `--verify` to withhold a clip on failed checks. MCP accepts `clip` and `fps` in `verify_motion`. The 121-frame Blender check validates 19 meshes, camera travel and pad center spacing during opening and closing. This is a kinematic example. See the MuJoCo replay for object contact.

## Characters and weather

```sh
python3 tests/test_studio.py -v
mkdir -p out/skins
for name in walker wing field_fox; do
  .build/release/solv3d animate --param t=0:1 --frames 25 --fps 24 --out "out/skins/$name.glb" "examples/$name.s3d"
done
.build/release/solv3d eval --native-exchange --export out/skins/walker.fbx examples/walker.s3d
.build/release/solv3d animate --param t=0:1 --frames 25 --fps 24 --motions walk,run,idle,wave,jump --out out/skins/motions.glb examples/walker.s3d
.build/release/solv3d animate --param t=0:1 --frames 25 --fps 24 --motions walk,run,idle,wave,jump --out out/skins/motions.fbx examples/walker.s3d
.build/release/solv3d eval --native-exchange --res 40 --export out/skins/arm.fbx examples/robot_arm_6dof.s3d
blender --background --factory-startup --python-exit-code 1 --python tests/verify_characters.py -- out/skins
```

The Blender test samples evaluated vertices before and after posing the rig. It checks normalized weights, the right foot joint over the first half of the example walk and a 2 mm finger displacement in the FBX arm. Foot contact is a two-segment kinematic target within reach. The test measures the joint only. It cannot establish friction, balance or ground contact on an uneven surface.

* Put one `rig("human",motion="walk",phase=t,travel=0.58)` after the character. Use metres, Z up and a T-pose facing −Y. Quadrupeds and birds face +X with wings across Y. Select neutral geometry with `parts=["body","boots"]` or place scenery after the rig. Bounds and proximity to segments determine the fit. Closely spaced surfaces can share the wrong bone. Check the posed mesh in a viewer.
* Use `rig("custom")` followed by one root and up to 255 descendants, ordered parent first. The [fin](../examples/fin.s3d) uses `pose` angles in degrees. Extra bones can also extend a template. The local rotation matrix is Rx × Rz × Ry. For GLB keep the mesh, hierarchy and bone endpoints fixed. `--motions walk,run,idle` shares one skin across named tracks using the same phase and additive poses. A motion needs at least one changing channel. Preview in the native tracer. Do not mix the character rig with robot links.
* GLB/glTF supports joint, part and camera tracks. Native FBX 7.4 stores the rest mesh, colors, UVs when present, skeleton and weights. The robot uses one rigid influence per part. Character FBX automatically selects this writer. Use `animate --out moves.fbx` to add skeleton animation stacks. Bind every part to the rig and keep the camera fixed. The Blender test switches through five actions in the same armature and compares all 15 joints over 25 frames per action against GLB. FBX omits the camera, lights, texture maps and blend shapes. For Blender joint limits and editable robot constraints, use the standard .blend path.
* `--native-exchange` also writes faceted STEP for supported closed meshes. Curves are tessellated at the selected resolution. Inspect the result with the optional CAD environment. The regular STEP path retains analytic surfaces and checks its own round trip. In either case check dimensions and topology before fabrication.
* View effects only appear in native trace output. `fur` and `grass` use seeded roots on the rest surface, density per square metre, and up to 100,000 strands per part within the shared triangle budget. `wind((2,0,0),time=t)` bends the blades and drifts precipitation. Rain changes upward-facing surface roughness. Fog uses exponential attenuation. These are appearance effects without fluid simulation. `hdri` accepts a local 2:1 Radiance RGBE .hdr up to 64 MiB. Rotation is in degrees.
* `--shutter t=0:0.2 --steps 8` averages eight linear exposures before tone mapping. Use a fixed camera to show object movement. For movie output `--blur 0.5` covers half the frame interval centered on each sample, clamped to the animation range. Verification checks the scheduled frames only. `--spp` is per temporal sample. Use `.gif` for a looping 256-color preview, `.y4m` for uncompressed 4:4:4 frames, or `--out shot.png` to write `shot-0000.png` onward.
* On macOS `tools/build_compact_macos.sh` compiles for size, strips symbols and applies an ad hoc signature. It retains the embedded licenses and compiled font outlines. Run the same suite against this build by setting `SOLV3D="$PWD/out/compact/solv3d"` and `SOLV3D_ROOT="$PWD"`.

## Solid and mesh exchange

```sh
python3.12 -m venv .cad-venv
.cad-venv/bin/python -m pip install -r tools/requirements-cad.txt
.cad-venv/bin/python tests/test_exchange.py -v
.build/release/solv3d eval --json --export out/adapter.step examples/loft_adapter.s3d
.build/release/solv3d inspect out/adapter.step --export out/adapter.glb
```

The exchange helper finds `.cad-venv` first. `SOLV3D_PYTHON` overrides interpreter selection for both simulation and exchange. In a combined environment also install `mujoco==4.2.0` and run `python -m unittest discover -s tests`. Tests that require OCP skip if it is missing.

* STEP/STP, IGES/IGS and BREP support analytic solid export and readback via Open CASCADE. Primitive solids, placements, hard booleans, mirror, separated copies, extrusions, revolutions and ruled lofts retain solid topology. Polygonal outlines and sampled paths remain approximations. Spur gears use sampled involute flanks with simplified roots. These examples make no gear standard or tolerance claims.
* The writer checks validity, solid count, dimensions within 0.001 mm and volume within 0.001% or 0.0000001 mL of the pre-serialization CAD solid. This checks the file round trip. It does not bound error against the source SDF. Export statistics for solid files report zero mesh vertices and triangles. Use `inspect` for solid metrics. Intersecting separate scene parts retain separate volumes.
* Keep radial seeds inside their +X sector and repeated parts inside their cells. Shells, smooth booleans, general SDF offsets, threads, twist, bend, taper, curve and lattice require a mesh. Imported triangle files cannot be turned back into analytic solids. CAD import supports inspection and conversion, without editable construction history.
* `inspect` reads self-contained GLB, glTF, 3MF, STL, OBJ, PLY and OFF, applies node transforms and converts glTF Y-up to Z-up. Unitless files default to metres. Use `--scale 0.001` for millimetres. It also writes geometry to USDA, USDZ, DAE, AMF, X3D and WRL. Conversion can flatten instances and discard materials. The inspection limit is two million expanded triangles.
* Vertex connectivity uses exactly matching positions. Edge checks record up to eight samples per defect type in mm. Genus is the sum over components assuming closed orientable manifold surfaces. Self-intersections and singularities at shared vertices can pass these tests.
* The `sweep` function translates a fixed XY profile along an increasing-Z path. `loft` interpolates corresponding vertices at increasing heights. Match the start vertex, winding and sample count. For unrestricted round paths use `tube(points=resample(path,count=32),r=2mm)`. A Bézier or Catmull–Rom spline is sampled before resampling by arc length.

## Blender

Blender is optional. Set `SOLV3D_BLENDER` to the executable path if Blender is outside PATH and the standard macOS application directory. The following checks used Blender 5.3.1.

```sh
export SOLV3D_BLENDER=/Applications/Blender.app/Contents/MacOS/Blender
.build/release/solv3d eval --json --res 40 --export out/arm.blend --export out/arm.fbx examples/robot_arm_6dof.s3d
"$SOLV3D_BLENDER" --background --factory-startup --disable-autoexec --python-exit-code 1 --python tests/verify_blender.py -- out/arm.blend out/arm.fbx
.build/release/solv3d render --engine cycles --out out/arm.png --spp 12 --size 760x520 --res 40 examples/robot_arm_6dof.s3d
```

The test reopens each file, finds nine bones and 19 mesh objects, translates the left finger by 2 mm and verifies that the opposite pad stays put. Shoulder rotation must move the pad while the base remains fixed. Links use rigid weights with local +Y as the joint axis. The Blend file includes pose controls and limit constraints. FBX consumers may discard those constraints. These files contain a rest pose without baked animation. Use MJCF or URDF for physics. Cycles renders a triangulated scene with glTF base materials, a camera and area lights. Procedural Metal shading is omitted. The Cycles timing includes conversion and Blender startup.

## CLI export benchmark

```sh
.venv/bin/python bench/bob/compare.py --bob /path/to/bob-macos-arm64 --runs 81 --baseline /path/to/earlier-solv3d
```

The [runner](../bench/bob/compare.py) checks the official [Bob v1.3.1](https://github.com/Bndrwe/bob/releases/tag/v1.3.1) macOS ARM64 binary hash. The three [.pipe fixtures](https://github.com/Bndrwe/bob/tree/e12b6816b0ad36e447f79085de490c4e2308f094/bench) include their [MIT notice](../bench/bob/BOB_LICENSE). Matching scripts use the same dimensions and operations. Each fresh process evaluates, emits JSON, writes a GLB and exits. The runner rotates engine order, warms up three times and measures 81 runs per model and engine. [Raw measurements](../bench/bob/m4-surfaces.json) include quartiles, geometry checks and binary hashes from a clean checkout at `9230ebd`. The [prior run](../bench/bob/m4-prisms.json) used `ca83fa8`. The optional earlier binary matches the solv3d hash in the [previous run](../bench/bob/m4.json).

| Median ms | Earlier solv3d | Current build | Bob | Triangles, current / Bob |
|---|---:|---:|---:|---:|
| Gear blank | 12.56 | 5.43 | 6.90 | 528 / 448 |
| Pipe tee | 11.96 | 6.00 | 8.63 | 1,728 / 1,772 |
| Pegboard | 8.31 | 5.64 | 6.07 | 1,412 / 964 |

Median elapsed time fell by 21.4%, 30.5% and 7.1% relative to Bob in this run. Both engines produced one connected surface per fixture with genus 1, 2 and 14 respectively. All six meshes had zero boundary edges, multiply shared edges or repeated directed edges. Absolute differences in mesh volume relative to Bob were below 0.19%. This agreement does not quantify deviation from an analytic reference.

These models exercise the constant-section and orthogonal cylinder paths. They are a small sample, with different triangulations, normal encodings and GLB sizes. Results do not establish general performance for arbitrary geometry, rendering or agent planning. Hosted-runner timings from `platform_smoke.py` cover solv3d alone and are sensitive to host load. Historical launch charts include different workloads and should not be used for speed claims.
