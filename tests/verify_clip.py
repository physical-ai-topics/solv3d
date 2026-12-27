"""Round-trip the 121-frame, 24 fps robot_arm_6dof GLB in Blender."""

import sys
from pathlib import Path

import bpy
from mathutils import Vector

path = Path(sys.argv[sys.argv.index("--") + 1]).resolve()
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.fps = 24
bpy.ops.import_scene.gltf(filepath=str(path))
meshes = [obj for obj in scene.objects if obj.type == "MESH"]
(camera,) = [obj for obj in scene.objects if obj.type == "CAMERA"]
assert len(meshes) == 19
a, b = (scene.objects[name] for name in ("pad_a", "pad_b"))
spacing_mm = {0: 63.4, 60: 27.4, 96: 11.4, 120: 27.4}
camera_m = {0: (0.215, -0.310, 0.145), 120: (0.490, -0.790, 0.380)}

for frame in range(121):
    scene.frame_set(frame)
    for obj in meshes:
        assert abs(obj.matrix_world.determinant() - 1) < 1e-4, (frame, obj.name)
    if frame in spacing_mm:
        gap = (a.matrix_world.translation - b.matrix_world.translation).length * 1000
        assert abs(gap - spacing_mm[frame]) < 0.01, (frame, gap)
        print("Frame", frame, "pad center spacing (mm)", gap)
    if frame in camera_m:
        assert (camera.matrix_world.translation - Vector(camera_m[frame])).length < 1e-6
print("Arm clip round trip passed")
