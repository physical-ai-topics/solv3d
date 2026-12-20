# solv3d — English X Launch Copy & Quote-RT Guide

> **Recommended strategy for quoting `@bndrw88`'s `bob` post (`https://x.com/bndrw88/status/2134160684900602063`):**
> Give genuine credit ("Loved `@bndrw88`'s `bob` so much I pushed the idea further..."), never say "mine is better" — let the 1.0x real-time 4-way benchmark, ATC cam mechanism, and live MuJoCo gripper pick-and-place speak for themselves. That earns retweets from both `@bndrw88`'s audience and the Robotics / Physical AI community without triggering defensive replies.

---

## Option A — Quote-RT of `@bndrw88` (Attach `docs/media/solv3d_global_launch.mp4`)

Loved `@bndrw88`'s `bob` so much I pushed the idea further for Apple Silicon Metal + Physical AI — built **solv3d** from scratch in Swift (941 KB, zero deps, MIT) at **inovie.inc** / `physical-ai.media`:

• **Internal-to-assembly live GPU CAD**: builds a full 6-DOF robot arm from internal parts (18 copper stator coils, 36-tooth brass harmonic drives, bearings, truss links) with live FK pose actuation
• **1.38s** 6-view diagnostic sheet vs Blender **EEVEE GPU (4.02s)**, **Cycles CPU (10.74s)** & **Cycles Metal GPU (243.3s cold)**
• **80.2 ms** for **1,024 parts** (`O(1)` GPU folding) vs Blender **8,119 ms** (**101.2× faster**)
• **Not just static meshes**: `solv3d animate --verify` verifies moving mechanisms (ATC barrel-cam tool changer: **48/48 frames collision-free**) + exports directly to **real MuJoCo 4.2** articulated pick-and-place (**6.33 N grip**, `0.02°` tilt)

Watch the live 6-DOF internal build → 1.0x 4-way race → ATC cam + MuJoCo grasp 👇

---

## Follow-Up Thread Replies (Post right under the Quote-RT)

### Reply 2 (Attach `docs/images/fair_benchmark_and_scaling.png`)

Full same-machine Apple M4 benchmark (`--factory-startup`, clean agent sandbox, exact same 180-part turbofan):

• `solv3d` 6-view blueprint: **1.38 s**
• `solv3d` 1280×720 PBR (2xMSAA): **1.83 s**
• Blender 5.3.1 **EEVEE GPU**: **4.02 s** (2.9× slower, single view only)
• Blender 5.3.1 **Cycles CPU**: **10.74 s** (7.8× slower, single view only)
• Blender 5.3.1 **Cycles Metal GPU**: **243.3 s** (~4 min recompiling Metal kernels!)

And scaling from 16 → 1,024 parts:
Blender blows up to **8.12s** (even without rendering). `solv3d` stays flat at **80.2 ms** via fixed GPU SDF bytecode (**0 ms shader recompile**).

### Reply 3 (Attach `docs/images/robot_gripper_sheet.png`)

Why this matters for AI agents & Physical AI:

1. **Zero coordinate math** — `center_on()`, `rest_on()`, `attach(part.side("-X"))`, `mirror("x")`.
2. **6-View Diagnostic Sheet in 1 GPU pass** — Beauty + 3 ortho blueprints with CoM crosshair + internal cross-section + 45° overhang heatmap.
3. **Motion & Sim2Real verification** — `solv3d animate --verify` checks `no_intersection()` across every frame of a moving mechanism, and exports watertight STL/GLB + URDF/MJCF ready for MuJoCo / Isaac Lab.

### Reply 4 (Repo Link — flip repo to Public before posting!)

941 KB single binary. Zero external dependencies. Built-in MCP server (`mcp/solv3d-mcp.py`). Interactive browser Metal studio (`solv3d serve`). MIT licensed.

Reproduce all Apple M4 benchmarks (including Blender 5.3.1 EEVEE & Cycles) + MuJoCo pick-and-place with 1 command:
https://github.com/physical-ai-topics/solv3d

Built by Issei Kuwatani (inovie.inc) · https://physical-ai.media/
