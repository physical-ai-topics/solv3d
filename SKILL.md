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
9. With Blender installed, export a rigged design as `.blend` or `.fbx`. Use `render --engine cycles --out studio.png --spp 32` for Blender path tracing. Record which renderer was used.

10. For embedded letters use `text("B08",size=10mm,h=1mm)`. Use `taper`, `curve` or `lattice` to deform shapes. Export deformations and `thread(d=12mm,pitch=2mm,h=30mm)` as meshes.
11. For pictures apply `unwrap() | mat("lacquer",texture="label.png")` and export GLB. Supply PNG or JPEG relative to the model. Use `render --engine trace --spp 64 --out image.png` for the native CPU path tracer. Add `--transparent` for RGBA cutouts.
12. Export transform animation with `animate --param t=0:1 --frames 121 --fps 24 --out motion.glb model.s3d`. Add `--verify` to require successful contracts and solve goals. Use the MCP `verify_motion` tool's `clip` argument to save a GLB after successful checks. Treat part motion as sampled kinematics. Geometry changes require video output.
13. For characters fit `rig("human",motion="walk",phase=t)` to a neutral T-pose facing −Y. Quadrupeds and birds face +X. See [the walker](examples/walker.s3d) and [custom bones](examples/fin.s3d). Use MCP `export_clip` for unverified GLB or skinned FBX motion, optionally with `motions=["walk","idle"]`. Never infer posed geometry checks from neutral solids.
14. For native weather and hair follow [the field station](examples/weather_station.s3d) and [the fox](examples/field_fox.s3d). Use a fixed camera with `render --shutter t=0:0.1 --steps 8`. Use GIF, Y4M or numbered PNG without FFmpeg.
15. For faceted STEP or rest-pose binary FBX use `--native-exchange` or MCP `native_exchange=true`. Keep the default STEP path when analytic surfaces are needed.
