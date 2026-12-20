# solv3d

**GPU-native, Constraint-First 3D Modeling Engine with Auto-Optimization (`solve`), Kinematic Motion Verification (`animate --verify`), and Rattle-Style Contracts (`ensures`) for AI Agents & Physical AI.**

*Created by **Issei Kuwatani** (**inovie.inc**) · [PHYSICAL AI TOPICS (`physical-ai.media`)](https://physical-ai.media/)*

> One **941 KB** native Apple Silicon binary. **Zero external dependencies.** No Docker. No QEMU. No Blender startup overhead.
>
> **Global Launch Reel (Typewriter Build + 1.0x 4-Way Split-Screen Race + ATC Cam + MuJoCo Articulated Pick & Place)**: [`docs/media/solv3d_global_launch.mp4`](docs/media/solv3d_global_launch.mp4)
>
> **6-DOF Robot Arm Coaxial Internal Assembly + Live Kinematics (30fps Metal GPU)**: [`docs/media/robot_arm_assembly.mp4`](docs/media/robot_arm_assembly.mp4) ([`examples/robot_arm_6dof.s3d`](examples/robot_arm_6dof.s3d)) · **ATC Barrel-Cam Tool Changer (`solv3d animate --verify` · 48/48 frames collision-free)**: [`docs/media/atc_changer_motion.mp4`](docs/media/atc_changer_motion.mp4) · **Articulated MuJoCo 4.2 Gripper Pick & Place (`6.33 N` grip · `0.02°` tilt)**: [`docs/media/mujoco_gripper_grasp.mp4`](docs/media/mujoco_gripper_grasp.mp4)

![solv3d Benchmarks on Apple M4](docs/images/benchmark_chart.png)

### Same-Machine Head-to-Head on Apple M4 (`solv3d` vs Blender 5.3.1 EEVEE / Cycles / Metal GPU & 1,024-Part Scaling)

![Fair Benchmark & O(1) Scaling Chart](docs/images/fair_benchmark_and_scaling.png)
![Same-Machine Head-to-Head Benchmark](docs/images/head_to_head_chart.png)

> Run `python3 bench/run_fair_and_scaling.py` or `python3 bench/head_to_head.py` to reproduce on your own Mac.

| Turbofan Jet Engine Cutaway | Autonomous Robot Gigafactory | Robot 2-Finger Gripper |
|---|---|---|
| ![Jet Turbine](docs/media/jet_turbine_orbit.gif) | ![Gigafactory](docs/media/gigafactory_orbit.gif) | ![Gripper](docs/media/robot_gripper_orbit.gif) |

| LiDAR + Stereo Sensor Mount | 3D-Printable L-Bracket | Ceramic Mug (Auto-Solved) |
|---|---|---|
| ![Sensor Mount](docs/media/sensor_mount_orbit.gif) | ![Bracket](docs/media/bracket_orbit.gif) | ![Mug](docs/media/mug_orbit.gif) |

---

## Why `solv3d`? (Beyond Bob & Traditional CLI CAD)

Most AI 3D modeling engines optimize **single-run CPU execution time** (e.g., 600ms → 3ms). Yet in real agent loops, **99% of wall-clock time** is burned on:
1. **LLM round-trips fixing coordinate math mistakes** ("handle floating 0.5mm off cup"),
2. **Guessing parameters by trial and error** ("make volume 175ml and don't tip over"),
3. **Waiting seconds to minutes for CPU renders** that only show one angle and hide internal defects.

`solv3d` attacks all three bottlenecks directly:

| Dimension | Blender (`bpy`) | Bob (Rattle) | **`solv3d`** |
|---|---|---|---|
| **Binary / Runtime** | 616 MB + Python | 1.08 MB (Linux x86-64; Mac needs Docker + QEMU) | **941 KB native Apple Silicon ARM64 + Metal** |
| **Placement Paradigm** | Manual coordinates | Manual coordinates + near-miss warning loop | **Constraint-First** (`rest_on`, `center_on`, `attach`, `align`) |
| **Parameter Tuning** | Manual / LLM guessing | Manual / LLM guessing | **Built-in `solve(...)` optimizer** |
| **Correctness Gate** | Manual scripts | Advisory geometric lint | **Rattle-style `ensures { ... }` contracts** (watertight, stability, clearance, wall thickness, overhang) |
| **Rendering Engine** | CPU Cycles / Eevee | CPU path tracer (seconds–minutes) | **Apple Silicon Metal GPU SDF** (190–500ms 1280×720 PBR; 0ms shader recompile) |
| **Visual Inspection** | Single view | Single view | **26–88ms 6-View Diagnostic Contact Sheet** (Beauty, Front, Right, Top+COM, Cross-Section, 45° Overhang Heatmap) |
| **Design Exploration** | 1 script at a time | 1 script at a time | **Parallel `variants` grid** (4 designs in ~135ms) + **360° GPU `orbit` MP4/GIF** |
| **Mesh Export** | Mesh CSG | Mesh CSG | **GPU 3D grid + Surface Nets** → 100% watertight GLB 2.0 (PBR), STL, OBJ |

---

## Physical AI Synthetic Asset Factory (`solv3d dataset` + MuJoCo / URDF)

Generate physics-verified robotic grasping datasets (**GLB + Watertight STL + MuJoCo MJCF `.xml` + ROS2/Isaac Lab `.urdf` + voxel-integrated mass, CoM & inertia tensor + catalog PNG**) in **under 1 second**, with `ensures {}` contracts automatically rejecting unstable or thin-walled candidates before simulation:

```sh
.build/release/solv3d dataset --count 16 --seed 42 --out-dir out/dataset_mugs examples/grasp_mug_factory.s3d
.build/release/solv3d dataset --count 16 --seed 101 --out-dir out/dataset_bottles examples/grasp_bottle_factory.s3d
```

- **16 Grasp Mugs**: generated in **861 ms** (53.8 ms/asset; 8 defective candidates auto-rejected by `ensures`) → **16/16 (100%) upright drop-test pass in MuJoCo 4.2.0** (max tilt `0.064°`)
- **16 Grasp Bottles**: generated in **423 ms** (26.5 ms/asset; **37 assets/sec**) → **16/16 (100%) upright drop-test pass in MuJoCo 4.2.0** (max tilt `0.040°`)

| 16 Contract-Verified Grasp Mugs (861 ms) | 16 Contract-Verified Grasp Bottles (423 ms) |
|---|---|
| ![Dataset Mugs](docs/images/dataset_mugs_catalog.png) | ![Dataset Bottles](docs/images/dataset_bottles_catalog.png) |

---

## 6-View AI Agent Diagnostic Contact Sheet (~26–88 ms on Apple M4)

In one GPU pass, agents receive Perspective Beauty, Front/Right/Top orthographic blueprints with Center-of-Mass crosshair, an internal **Cross-Section SDF contour**, and a **45° 3D-Print Overhang Heatmap**:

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
git clone https://github.com/physical-ai-topics/solv3d.git
cd solv3d
swift build -c release

# 1. Agent learns the entire language in ~950 tokens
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

# 4. Explore parameter variants in parallel (1 turn, 1 image)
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

## MCP Server (Zero Dependencies)

Add `mcp/solv3d-mcp.py` to Claude Code, Cursor, Claude Desktop, or any MCP client:

```sh
claude mcp add -s user solv3d -- python3 /path/to/solv3d/mcp/solv3d-mcp.py
```

Exposed MCP tools: `spec`, `eval`, `diagnose`, `render`, `variants`.

## Articles, Slides & Documentation

- **English X Launch Thread (Copy-Paste Ready)**: [docs/articles/x_launch_thread_en.md](docs/articles/x_launch_thread_en.md)
- **Presentation Slides (6 × 1920×1080 PNG, PHYSICAL AI TOPICS tone)**: [`docs/slides/slide_01_hero.png`](docs/slides/slide_01_hero.png) · [`slide_02_scaling_101x.png`](docs/slides/slide_02_scaling_101x.png) · [`slide_03_fair_benchmark.png`](docs/slides/slide_03_fair_benchmark.png) · [`slide_04_agent_vision.png`](docs/slides/slide_04_agent_vision.png) · [`slide_05_physical_ai_factory.png`](docs/slides/slide_05_physical_ai_factory.png) · [`slide_06_outro.png`](docs/slides/slide_06_outro.png)
- [Main Technical Comparison & Benchmarks (JP)](docs/articles/01_solv3d_vs_bob_deep_dive.md)
- [Industry Use Case 1: Physical AI & Robotics Hardware Prototyping (JP)](docs/articles/02_industry_physical_ai_robotics.md)
- [Industry Use Case 2: Manufacturing Jigs, 3D Printing & Rapid Product Design (JP)](docs/articles/03_industry_manufacturing_3dprint_ec.md)

## Author & License

- **Author:** Issei Kuwatani (**inovie.inc**) — [physical-ai.media](https://physical-ai.media/)
- **Repository:** [github.com/physical-ai-topics/solv3d](https://github.com/physical-ai-topics/solv3d)
- **License:** MIT. See [LICENSE](LICENSE).
