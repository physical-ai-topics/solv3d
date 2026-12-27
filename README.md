# solv3d

**GPU-native, Constraint-First 3D Modeling Engine with Auto-Optimization (`solve`), Kinematic Motion Verification (`animate --verify`), and Rattle-Style Contracts (`ensures`) for AI Agents & Physical AI.**

*Created by **Issei Kuwatani** (**inovie.inc**) · [PHYSICAL AI TOPICS (`physical-ai.media`)](https://physical-ai.media/)*

## Can this arm pick up a 500 g bottle?

Give an agent a six-axis arm and a load. It can vary pad geometry, simulate the grasp, read the failure and adjust finger closure. The selected design includes MJCF, URDF, local STL meshes, a motion command sequence and a JSON trial log.

```sh
swift build -c release
python3 -m venv .venv
.venv/bin/python -m pip install numpy mujoco==4.2.0 trimesh
.build/release/solv3d grasp --mass-g 500 --out-dir out/grasp
.venv/bin/python tools/sim/replay_grasp.py out/grasp
```

The first two attempts slipped. The third lifted a simplified rigid bottle 83.58 mm and placed it 1.17 mm from its target in MuJoCo. The original pad also passed after adjusting closure. The example models hand contacts with gravity compensation and excludes arm self-collisions.

[Watch the MuJoCo replay](docs/media/bottle_pick_replay.mp4) · [Reproduction, limitations and benchmarks](docs/validation.md) · [Robot model](examples/robot_arm_6dof.s3d) · [Search code](tools/sim/design_grasp.py)

The [original launch reel](docs/media/solv3d_global_launch.mp4) combines a staged code animation, example renders and a separate gantry simulation. Use the replay command above for this arm's measured behavior. Add `--video out/grasp/replay.mp4` with FFmpeg installed.

| Turbofan Jet Engine Cutaway | Autonomous Robot Gigafactory | Robot 2-Finger Gripper |
|---|---|---|
| ![Jet Turbine](docs/media/jet_turbine_orbit.gif) | ![Gigafactory](docs/media/gigafactory_orbit.gif) | ![Gripper](docs/media/robot_gripper_orbit.gif) |

| LiDAR + Stereo Sensor Mount | 3D-Printable L-Bracket | Ceramic Mug (Auto-Solved) |
|---|---|---|
| ![Sensor Mount](docs/media/sensor_mount_orbit.gif) | ![Bracket](docs/media/bracket_orbit.gif) | ![Mug](docs/media/mug_orbit.gif) |

---

## Agent workflow

- Sketch simple polygons with `extrude` and `revolve`, or follow a polyline with `tube`. See [profile_fitting.s3d](examples/profile_fitting.s3d).
- Declare targets with `solve` and required checks with `ensures`. A failed goal or contract returns JSON and exit status 2 before evaluation exports. Invalid inputs return status 1. Equality is approximate. Volume is material volume.
- Add `link` directives for articulated MJCF and URDF. Use `animate --check-only --all-pairs` to evaluate sampled poses without encoding video. Interference between samples can escape detection.
- Audit a mesh or a CAD solid with `inspect`. For open triangle surfaces the report includes sample edge coordinates in millimetres. These checks cannot certify printability.
- On three [mechanical examples](bench/bob/), the build at `9230ebd` took 7–31% less median time than Bob v1.3.1 on an M4 from process start through GLB export. The meshes differ. See [timings, geometry checks and limitations](docs/validation.md#cli-export-benchmark).

### Native materials and animation

The [optical sensor](examples/optical_sensor.s3d) combines embossed type, an anisotropic lid, a glass lens and a lacquered dial. The [flex handle](examples/flex_handle.s3d) uses a taper, a curved centerline and a lattice. The [lead screw](examples/lead_screw.s3d) turns once as its nut advances one pitch.

```sh
swift build -c release
.build/release/solv3d render --engine trace --size 1152x800 --spp 64 --out out/sensor.png --export out/sensor.glb examples/optical_sensor.s3d
.build/release/solv3d animate --param t=0:1 --frames 13 --fps 12 --verify --out out/screw.glb examples/lead_screw.s3d
.build/release/solv3d animate --param t=0:1 --frames 121 --fps 24 --out out/arm.glb examples/robot_arm_6dof.s3d
```

These commands run without Python, Blender or FFmpeg. Open the last file in a glTF animation viewer to inspect the five-second assembly and joint sequence. GLB clips record part transforms and a moving camera. Use MP4 when the shape itself changes. [Examples, test procedure and limits](docs/validation.md#native-surfaces-and-motion).

### Characters and weather

Start with the [walker](examples/walker.s3d), [fox](examples/field_fox.s3d), [bird](examples/wing.s3d) or [custom fin](examples/fin.s3d). These commands use the standalone CLI.

```sh
.build/release/solv3d animate --param t=0:1 --frames 25 --fps 24 --motions walk,run,idle,wave,jump --out out/moves.glb examples/walker.s3d
.build/release/solv3d animate --param t=0:1 --frames 24 --fps 24 --size 512x400 --spp 4 --blur 0.5 --steps 3 --out out/wing.gif examples/wing.s3d
.build/release/solv3d render --shutter t=0:0.05 --steps 6 --spp 4 --size 640x512 --out out/field.png examples/weather_station.s3d
.build/release/solv3d eval --native-exchange --export out/walker.fbx examples/walker.s3d
```

Change `moves.glb` to `moves.fbx` for a binary FBX with five skeleton animation stacks. The templates fit bones to neutral bounds and blend up to four joint weights per vertex. Use `rig("custom")`, `bone()` and `pose()` for other shapes. Geometry checks use the neutral pose. Skinned animation cannot pass through the rigid motion verifier. [Validation and limits](docs/validation.md#characters-and-weather).

Use `sky()` or a 2:1 Radiance panorama with `hdri("day.hdr")`. The native tracer supports wind, fur, grass, rain, snow and fog. GIF, Y4M and numbered PNG frames need no encoder. MP4 uses FFmpeg.

### Mechanical modeling and exchange

Try a [spur gear](examples/drive_gear.s3d), a [loft with a swept rib](examples/loft_adapter.s3d) or a [Bézier cable](examples/cable_route.s3d). The Swift CLI exports GLB, glTF, OBJ, STL, 3MF, PLY, OFF, AMF, X3D, WRL, URDF and MJCF directly. For faceted STEP or binary FBX add `--native-exchange`. Inspection, analytic STEP, IGES, BREP, USDA, USDZ and DAE use an optional Python environment.

```sh
swift build -c release
python3.12 -m venv .cad-venv
.cad-venv/bin/python -m pip install -r tools/requirements-cad.txt
.build/release/solv3d eval --json --export out/drive.step --export out/drive.3mf examples/drive_gear.s3d
.build/release/solv3d inspect out/drive.step --export out/drive.glb
```

Default CAD output uses Open CASCADE and checks solid count, dimensions and volume after reading the file back. Smooth blends and deformations require mesh export. [Supported operations and formats](docs/validation.md#solid-and-mesh-exchange).

With Blender installed, `--export out/arm.blend` and `--export out/arm.fbx` turn the robot's links into a rigid armature. Use `render --engine cycles --out out/arm.png --spp 32` for optional CPU path tracing. [Blender setup and joint verification](docs/validation.md#blender).

### Platforms

On macOS, run `tools/build_compact_macos.sh` for a single locally signed CLI at `out/compact/solv3d`. Use `solv3d licenses` to read bundled notices.

The Swift CLI uses Metal on supported Macs and a CPU preview on Windows and Linux. All three platforms include the CPU path tracer. [Native verification](.github/workflows/verify-platforms.yml) builds the release CLI on Windows Server 2022, Windows Server 2025 and Ubuntu 24.04, checks the MCP server, renders a PNG and verifies solid and mesh exchange. The live studio requires macOS. [Setup and test scope](docs/validation.md#platforms).

## Physical AI Synthetic Asset Factory (`solv3d dataset` + MuJoCo / URDF)

Generate rigid assets with GLB, STL, MJCF, URDF, sampled mass properties, a catalog image and a rejection log. Simulation is a separate check.

```sh
.build/release/solv3d dataset --count 16 --seed 42 --out-dir out/dataset_mugs examples/grasp_mug_factory.s3d
.build/release/solv3d dataset --count 16 --seed 101 --out-dir out/dataset_bottles examples/grasp_bottle_factory.s3d
```

The [upright drop test](tests/verify_mujoco_dataset.py) passed on 16 accepted mugs and 16 accepted bottles. This checks stability in one starting orientation.

| Example mug catalog | Example bottle catalog |
|---|---|
| ![Dataset Mugs](docs/images/dataset_mugs_catalog.png) | ![Dataset Bottles](docs/images/dataset_bottles_catalog.png) |

---

## Six-view diagnostic sheet

The Metal renderer combines six views including Perspective Beauty, Front/Right/Top orthographic blueprints with Center-of-Mass crosshair, an internal **Cross-Section SDF contour**, and a **45° 3D-Print Overhang Heatmap**:

![Robot Gripper 6-View Diagnostic Sheet](docs/images/robot_gripper_sheet.png)
![Ceramic Mug 6-View Diagnostic Sheet](docs/images/mug_sheet.png)

---

## Language Example (`.s3d`)

```text
param cup_r = 42mm in [34mm, 58mm]
param cup_h = 98mm in [72mm, 130mm]
param wall  = 6mm

table = box(360mm, 280mm, 18mm, round=3mm) | z0(-18mm) | mat("walnut")

_outer = cyl(r=cup_r, h=cup_h, round=4mm) | rest_on(table.top)
_inner = cyl(r=cup_r - wall, h=cup_h + 20mm) | z0(_outer.min.z + wall + 2mm)
_body  = _outer | cut(_inner)

_handle = torus(R=26mm, r=6.5mm)
        | rot(90, 0, 0)
        | attach(_body.side("+X"), overlap=10mm, offset=(0, 0, 2mm))
        | cut(_inner)

mug = _body
    | smooth_add(_handle, k=6mm)
    | mat("ceramic", color=(0.95, 0.92, 0.86), roughness=0.14)

solve(cup_r, cup_h) {
  volume(mug) == 175ml
  height(mug) == 104mm
  stands_upright(mug)
}

ensures {
  watertight(mug)
  stands_upright(mug)
  no_intersection(mug, table)
  min_wall(mug) >= 3.5mm
}
```

---

## Quick Start (macOS Apple Silicon)

```sh
git clone --branch verify/solv3d-cross-platform https://github.com/physical-ai-topics/solv3d.git
cd solv3d
swift build -c release
mkdir -p out

# 1. Read the modeling reference
.build/release/solv3d spec

# 2. Evaluate constraints, run solve(), verify ensures{} contracts
.build/release/solv3d eval --json examples/mug.s3d

# 3. Render PBR beauty + 6-view diagnostic sheet + watertight GLB & STL
.build/release/solv3d render \
  --out out/mug.png \
  --sheet out/mug_sheet.png \
  --export out/mug.glb \
  --export out/mug.stl \
  --size 1280x720 --spp 4 \
  examples/mug.s3d

# 4. Explore parameter variants (1 turn, 1 image)
.build/release/solv3d variants \
  --param cup_r=36mm:52mm --param cup_h=78mm:120mm \
  --out out/mug_variants.png examples/mug.s3d

# 5. Render 360-degree turntable MP4 + GIF on Metal GPU
.build/release/solv3d orbit \
  --out out/gripper.mp4 --gif out/gripper.gif \
  --frames 60 --fps 24 --size 800x600 \
  examples/robot_gripper.s3d

# 6. Interactive live Metal GPU studio in your browser
.build/release/solv3d serve --port 3333 examples/robot_gripper.s3d
```

## MCP server

Add `mcp/solv3d-mcp.py` to Claude Code, Cursor, Claude Desktop, or any MCP client:

```sh
claude mcp add -s user solv3d -- python3 /path/to/solv3d/mcp/solv3d-mcp.py
```

Exposed MCP tools include `export_clip`, `inspect`, `grasp`, `verify_motion`, `spec`, `eval`, `diagnose`, `render`, `variants`.

## Launch archive

The early comparisons and diagrams are historical. See the [current measurements](docs/validation.md) for reproducible results.

- **Original launch copy**: [docs/articles/x_launch_thread_en.md](docs/articles/x_launch_thread_en.md)
- **Presentation Slides (6 × 1920×1080 PNG, PHYSICAL AI TOPICS tone)**: [`docs/slides/slide_01_hero.png`](docs/slides/slide_01_hero.png) · [`slide_02_scaling_101x.png`](docs/slides/slide_02_scaling_101x.png) · [`slide_03_fair_benchmark.png`](docs/slides/slide_03_fair_benchmark.png) · [`slide_04_agent_vision.png`](docs/slides/slide_04_agent_vision.png) · [`slide_05_physical_ai_factory.png`](docs/slides/slide_05_physical_ai_factory.png) · [`slide_06_outro.png`](docs/slides/slide_06_outro.png)
- [Main Technical Comparison & Benchmarks (JP)](docs/articles/01_solv3d_vs_bob_deep_dive.md)
- [Industry Use Case 1: Physical AI & Robotics Hardware Prototyping (JP)](docs/articles/02_industry_physical_ai_robotics.md)
- [Industry Use Case 2: Manufacturing Jigs, 3D Printing & Rapid Product Design (JP)](docs/articles/03_industry_manufacturing_3dprint_ec.md)

## Author & License

- **Author:** Issei Kuwatani (**inovie.inc**) — [physical-ai.media](https://physical-ai.media/)
- **Repository:** [github.com/physical-ai-topics/solv3d](https://github.com/physical-ai-topics/solv3d)
- **License:** MIT. See [LICENSE](LICENSE). See [libtess2](Vendor/CTess/README.md), [xatlas and stb_image](Vendor/Surface/README.md) and [Source Sans outlines](Vendor/SourceSans/README.md) for bundled code and font credits. Run `solv3d licenses` for notices.
