# solv3d — English X Launch Thread (Copy-Paste Ready)

> Attach `docs/media/solv3d_global_launch.mp4` to Post 1.
> Attach `docs/images/fair_benchmark_and_scaling.png` to Post 2.
> Attach `docs/images/robot_gripper_sheet.png` (or `docs/images/dataset_mugs_catalog.png`) to Post 3.

---

### Post 1 (Main Hook + Video: `docs/media/solv3d_global_launch.mp4`)

Inspired by @bndrw88's `bob` and Anthropic's Rattle, I built **solv3d** from scratch:

A **926 KB**, zero-dependency, GPU-native 3D modeling engine in Swift + Apple Silicon Metal — built specifically for AI agents & Physical AI.

Same-machine benchmarks on Apple M4 (cold start, 100% reproducible):
• **1.38s** 6-view diagnostic sheet / **1.83s** 1280×720 PBR vs Blender 5.3.1 **EEVEE GPU (4.02s)**, **Cycles CPU (10.74s)**, and **Cycles Metal GPU (243.3s cold kernel compile)**
• **80.2 ms** for **1,024 parts** (`O(1)` GPU spatial folding) vs Blender **8,119 ms** (**101.2× faster**)
• **32 contract-verified URDF + MuJoCo MJCF assets in 1.28s** → **16/16 (100%) upright drop pass** in real MuJoCo 4.2 (`0.051°` max tilt)

Watch the typewriter build + 1.0x real-time 4-way split-screen race below 🧵👇

---

### Post 2 (Fair Benchmark & Why Agents Hit a Wall + Image: `docs/images/fair_benchmark_and_scaling.png`)

Why not just drive Blender (`bpy`) or CPU CSG from an LLM?

We tested all 4 on the exact same 180-part turbofan jet engine on Apple M4 (`--factory-startup`, clean agent sandbox):
• `solv3d` 6-view blueprint: **1.38 s**
• `solv3d` 1280×720 PBR (2xMSAA): **1.83 s**
• Blender 5.3.1 **EEVEE GPU**: **4.02 s** (2.9× slower, single view only)
• Blender 5.3.1 **Cycles CPU**: **10.74 s** (7.8× slower, single view only)
• Blender 5.3.1 **Cycles Metal GPU**: **243.3 s** (~4 min recompiling Metal kernels!)

And when an agent scales an array from 16 → 1,024 parts:
Blender blows up to **8.12s** (even without rendering). `solv3d` stays flat at **80.2 ms** because space is folded directly in fixed GPU bytecode (**0 ms shader recompile**).

---

### Post 3 (Constraint-First + `solve()` + Rattle-Style `ensures{}` + Image: `docs/images/robot_gripper_sheet.png`)

Most AI 3D loops waste 95% of wall-clock time fixing coordinate math mistakes ("handle floating 0.5mm off the body") and waiting for single-angle renders that hide internal bugs.

`solv3d` attacks the agent loop itself:
1. **Constraint-first DSL** — `rest_on()`, `center_on()`, `attach(part.side("-X"))`, `mirror("x")`. Zero manual XYZ math.
2. **Built-in `solve()` optimizer** — declare `volume(mug) == 175ml`, it converges geometry automatically.
3. **Rattle-style `ensures {}` contracts** — enforces `watertight`, `stands_upright`, `min_wall`, `no_intersection` *before* export.
4. **6-View Diagnostic Sheet in 1 GPU pass** — Beauty + 3 ortho blueprints with CoM crosshair + internal cross-section + 45° overhang heatmap.

---

### Post 4 (Physical AI Synthetic Asset Factory + Open Source Repo)

Where this gets wild is **Physical AI & Sim2Real**.

With one command (`solv3d dataset`), an agent generates watertight **GLB + STL + MuJoCo MJCF + ROS2/Isaac Lab URDF** with exact voxel-integrated mass, CoM, and inertia tensors at **37 assets/sec**.

`ensures {}` automatically rejected 8 unstable/thin-walled candidates *before* they ever touched the simulator — so all 32 exported mugs & bottles passed real **MuJoCo 4.2** drop tests **100% upright**.

Zero dependencies. Built-in MCP server. Interactive Metal GPU browser studio (`solv3d serve`). MIT licensed.

Repo + 1-command Apple M4 benchmark script:
https://github.com/IsseiKuwatani/solv3d

---

## Short Single-Tweet Option (If You Prefer 1 Punchy Post)

I built **solv3d**: a 926 KB, zero-dependency, Apple Silicon Metal 3D engine for AI agents & Physical AI (inspired by @bndrw88's `bob` & Anthropic's Rattle).

1.0x real-time 4-way benchmark on Apple M4:
• **1.38s** 6-view sheet vs Blender **EEVEE GPU (4.02s)**, **Cycles CPU (10.74s)**, **Cycles Metal GPU (243.3s cold)**
• **80.2ms** for **1,024 parts** (`O(1)`) vs Blender **8,119ms** (**101.2× faster**)
• **32 MuJoCo/URDF assets in 1.28s** → **16/16 upright drop pass** (`0.051°` tilt)

Constraint-first DSL + `solve()` + `ensures{}` contracts + built-in MCP server. MIT OSS:
https://github.com/IsseiKuwatani/solv3d
