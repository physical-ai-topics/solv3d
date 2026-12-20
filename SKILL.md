---
name: solv3d
description: GPU-native Constraint-First 3D modeling engine with auto-optimization (`solve`) and Rattle-style geometric/physical contracts (`ensures`) for AI agents. Use to design solid 3D parts, robotics assemblies, product renders, 6-view diagnostic sheets, and watertight GLB/STL/OBJ models.
---

# Modeling with solv3d

Run `solv3d spec` first (~950 tokens, complete reference).

## Why solv3d is different (Zero-Guesswork Loop)

1. **Never hand-calculate attachment coordinates.** Use `rest_on(target.top)`, `center_on(target)`, `align(target, "xy")`, and `attach(target.side("+X"), overlap=2mm)`.
2. **Declare intent with `solve(...)` and invariants with `ensures { ... }`.**
   - Put exact volume, stability (`stands_upright`), clearance, wall thickness, and overhang limits in `ensures { ... }`.
   - Let `solve(r, h) { ... }` converge dimensions automatically instead of burning LLM turns guessing numbers.
3. **One-shot 6-View Visual Verification.**
   - Run `solv3d diagnose --out sheet.png --json model.s3d` to inspect Perspective, Front, Right, Top+COM, Cross-Section, and 45° Overhang Heatmap in a single ~25ms GPU render.
4. **Parallel Design Exploration.**
   - Run `solv3d variants --param r=32mm:55mm --out grid.png model.s3d` to visually compare multiple designs in 1 turn.
5. **Final Export.**
   - Run `solv3d render --out final.png --size 1280x720 --spp 4 --export model.glb --export model.stl model.s3d`.
