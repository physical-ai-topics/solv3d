---
name: solv3d
description: GPU-native Constraint-First 3D modeling engine with auto-optimization (`solve`) and Rattle-style geometric/physical contracts (`ensures`) for AI agents. Use to design solid 3D parts, robotics assemblies, product renders, 6-view diagnostic sheets, and watertight GLB/STL/OBJ models.
---

# Modeling with solv3d

Run `solv3d spec` for language syntax. See [validation notes](docs/validation.md) for setup and test conditions.

1. Place parts using anchors such as `rest_on(target.top)`. Use `extrude`, `revolve` and `tube` for polygon profiles and routed paths.
2. Declare goals in `solve(...)` and constraints in `ensures`. Run `solv3d eval --json model.s3d`. Check the exit status and the final `solve.goals`. Status 1 means invalid input or execution error. Status 2 signals failed checks. Material volume and all sampled geometry metrics are estimates.
3. Inspect the diagnostic sheet with `solv3d diagnose --out sheet.png --json model.s3d`. Use `solv3d variants` to compare visual options.
4. Check motion with `solv3d animate --check-only --all-pairs --param phase=0:1 --frames 48 --report checks.json model.s3d`. Review overlaps per sampled pose.
5. Use `link` directives for articulated MJCF and URDF. Run `solv3d grasp --mass-g 500 --out-dir out/grasp` for the included six-axis bottle example. Report failures and perturbation results. Keep simulation and hardware claims separate.
6. Export with `solv3d eval --json --export model.glb --export model.stl model.s3d`. Audit a final file with `solv3d inspect model.stl`. Edge checks alone cannot certify a solid for manufacture.

7. For mechanical models use `gear` (bore diameter), `rect2d`, `circle2d`, `loft`, `sweep`, `spline`, `bezier` and `resample`. Match winding and vertex order between loft sections. Sweep uses parallel XY sections with increasing Z. Give `cut` a list for differently shaped tools.
8. Export analytic solids with `--export part.step` and verify with `solv3d inspect part.step`. Use the exchange environment in [validation](docs/validation.md#solid-and-mesh-exchange). Check solid count, size in mm and volume in mL. For mesh errors use `boundary_samples_mm`, `nonmanifold_samples_mm` and `repeated_directed_samples_mm` to locate problems. Treat genus as conditional on a manifold surface.
9. With Blender installed, export a rigged design as `.blend` or `.fbx`. Use `render --engine cycles --out studio.png --spp 32` for path tracing. Record which renderer was used.
