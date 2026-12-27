> Archived draft. The launch reel shows a separate gripper rig. The older speed claims mix rendering and export workloads. See [the measured arm test and current benchmark](../validation.md) before quoting results.

# solv3d — X Launch Copy (Plain-Text Ready, Zero Markdown Symbols)

- **Quote-RT target:** `https://x.com/bndrw88/status/2134160684900602063`
- **Post 1 video:** `/Users/isseikuwatani/.t3/projects/solv3d/docs/media/solv3d_global_launch.mp4`
- **Reply 2 image:** `/Users/isseikuwatani/.t3/projects/solv3d/docs/images/fair_benchmark_and_scaling.png`
- **Reply 3 image:** `/Users/isseikuwatani/.t3/projects/solv3d/docs/images/robot_arm_6dof_sheet.png`

---

## Pattern 1: X Premium (Long-Form 4-Post Thread — Plain Text)

### Post 1 (Quote-RT of `@bndrw88` + Video: `solv3d_global_launch.mp4`)

Loved @bndrw88's bob so much I pushed the idea further for Apple Silicon Metal + Physical AI — built solv3d from scratch in Swift (941 KB, zero deps, MIT) at inovie.inc / physical-ai.media:

• Live GPU CAD from internal parts: builds a 6-DOF robot arm from 18 copper stator coils, 36-tooth brass harmonic drives, bearings & truss links with live 3D kinematics
• 1.38s 6-view blueprint vs Blender EEVEE GPU (4.02s), Cycles CPU (10.74s) & Cycles Metal GPU (243.3s cold)
• 80.2 ms for 1,024 parts (O(1) GPU folding) vs Blender 8,119 ms (101.2x faster)
• Moving mechanisms + real physics: solv3d animate --verify checks 48/48 frames collision-free on an ATC cam changer + exports to real MuJoCo 4.2 pick-and-place (6.33 N grip, 0.02° tilt)

Repo (MIT): https://github.com/physical-ai-topics/solv3d

Watch the 30fps coaxial assembly → 1.0x 4-way race → ATC cam + MuJoCo grasp 👇

### Reply 2 (Image: `fair_benchmark_and_scaling.png`)

Full same-machine Apple M4 benchmark (--factory-startup, clean agent sandbox, exact same 180-part turbofan):

• solv3d 6-view blueprint: 1.38 s
• solv3d 1280x720 PBR (2xMSAA): 1.83 s
• Blender 5.3.1 EEVEE GPU: 4.02 s (2.9x slower, single view only)
• Blender 5.3.1 Cycles CPU: 10.74 s (7.8x slower, single view only)
• Blender 5.3.1 Cycles Metal GPU: 243.3 s (~4 min recompiling Metal kernels!)

Scaling 16 → 1,024 parts:
Blender blows up to 8.12 s (without even rendering). solv3d stays flat at 80.2 ms via fixed GPU SDF bytecode (0 ms shader recompile).

### Reply 3 (Image: `robot_arm_6dof_sheet.png`)

Why this matters for AI agents & Physical AI:

1. Zero manual XYZ math — center_on(), rest_on(), attach(part.side("-X")), mirror("x"), radial(), array().
2. 6-View Diagnostic Sheet in 1 GPU pass (226–332 ms) — Beauty + 3 ortho blueprints with CoM crosshair + internal cross-section + 45° overhang heatmap.
3. Motion & Sim2Real verification — solv3d animate --verify checks no_intersection() across every frame of a moving mechanism, and exports watertight STL/GLB + URDF/MJCF for MuJoCo & Isaac Lab.

### Reply 4 (Repo & Credit)

941 KB single native binary. Zero external dependencies. Built-in MCP server (mcp/solv3d-mcp.py). Interactive Metal browser studio (solv3d serve). MIT licensed.

Reproduce every Apple M4 benchmark (incl. Blender 5.3.1 EEVEE & Cycles) + MuJoCo pick-and-place with 1 command:
https://github.com/physical-ai-topics/solv3d

Built by Issei Kuwatani (inovie.inc) · https://physical-ai.media/

---

## Pattern 2: Free Account (<= 280 chars per post — 4-Post Thread, Plain Text)

### Post 1 (Quote-RT + Video: `solv3d_global_launch.mp4`)

Loved @bndrw88's bob so I pushed it further for Apple Silicon Metal + Physical AI — built solv3d in Swift (941 KB, zero deps, MIT):

• 1.38s vs Blender EEVEE (4.02s) & Cycles (10.74s)
• 80.2ms for 1,024 parts (101x faster)
• 6-DOF arm + ATC cam + real MuJoCo grasp 👇

### Reply 2 (Image: `fair_benchmark_and_scaling.png`)

Same Apple M4 cold-start benchmark (180-part turbofan):
• solv3d 6-view sheet: 1.38s
• solv3d PBR: 1.83s
• Blender EEVEE GPU: 4.02s
• Blender Cycles CPU: 10.74s
• Cycles Metal GPU: 243.3s (kernel recompile!)

1,024 parts: 80.2ms O(1) vs Blender 8,119ms.

### Reply 3 (Image: `robot_arm_6dof_sheet.png`)

Built for AI agents & Physical AI:
• Constraint-first DSL (zero XYZ math) + solve() + ensures{} contracts
• 6-view cross-section & overhang sheet in 1 GPU pass
• solv3d animate --verify: 48/48 frames collision-free
• Exports STL/GLB + MuJoCo MJCF & URDF (6.33N real grip)

### Reply 4 (Repo & Credit)

941 KB single binary. Zero dependencies. Built-in MCP server & live Metal studio. MIT open source.

Repo + 1-command Apple M4 benchmark script:
https://github.com/physical-ai-topics/solv3d

Built by Issei Kuwatani (inovie.inc) · https://physical-ai.media/
