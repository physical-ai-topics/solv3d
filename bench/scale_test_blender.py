
import math, sys, time, bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
nx = int(argv[0])
ny = int(argv[1])
out_glb = argv[2]
t0 = float(argv[3])

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
t_build0 = time.time()

# Create mesh data blocks and objects one by one (standard scripted bpy pattern)
for ix in range(nx):
    for iy in range(ny):
        x = (ix - (nx - 1) * 0.5) * 0.15
        y = (iy - (ny - 1) * 0.5) * 0.15
        bpy.ops.mesh.primitive_cube_add(size=0.08, location=(x, y, 0.04))

t_build1 = time.time()
bpy.ops.export_scene.gltf(filepath=out_glb, export_format="GLB")
t_end = time.time()
print(f"SCALE_RESULT n={nx*ny} build_ms={(t_build1-t_build0)*1000:.2f} total_wall_ms={(t_end-t0)*1000:.2f}", flush=True)
