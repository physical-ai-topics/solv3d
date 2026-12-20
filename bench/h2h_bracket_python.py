"""Same L-Bracket built with Python manifold3d + trimesh for Apple M4 head-to-head benchmark."""
import sys
import time
import numpy as np
import manifold3d as m3d
import trimesh

t0 = time.perf_counter()
out_glb = sys.argv[1] if len(sys.argv) > 1 else "/tmp/h2h_python.glb"

base = m3d.Manifold.cube([0.092, 0.054, 0.008], center=True).translate([0.0, 0.0, 0.004])
vert = m3d.Manifold.cube([0.012, 0.054, 0.068], center=True).translate([-0.038, 0.0, 0.034])
rib = m3d.Manifold.cube([0.056, 0.008, 0.048], center=True).translate([-0.012, 0.0, 0.024])
collar = m3d.Manifold.cylinder(0.042, 0.0205, 0.0205, 48, True).rotate([90, 0, 0]).translate([0.008, 0.0, 0.038])

part = base + vert + rib + collar

pipe_hole = m3d.Manifold.cylinder(0.080, 0.0125, 0.0125, 48, True).rotate([90, 0, 0]).translate([0.008, 0.0, 0.038])
part = part - pipe_hole

for sx, sy in [(0.032, 0.016), (0.032, -0.016), (-0.016, 0.016), (-0.016, -0.016)]:
    h = m3d.Manifold.cylinder(0.020, 0.0032, 0.0032, 32, True).translate([sx, sy, 0.004])
    part = part - h

mesh_m = part.to_mesh()
verts = np.asarray(mesh_m.vert_properties)[:, :3]
faces = np.asarray(mesh_m.tri_verts)
tm = trimesh.Trimesh(vertices=verts, faces=faces, process=False)
tm.export(out_glb)
t1 = time.perf_counter()

print(f"PYTHON_METRICS total_inner_ms={(t1 - t0)*1000:.2f} watertight={tm.is_watertight} tris={len(faces)}")
