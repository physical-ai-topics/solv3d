"""Use Blender in background mode to verify robot_arm_6dof.blend and .fbx."""

import sys
from pathlib import Path

import bpy


def point(obj):
    bpy.context.view_layer.update()
    evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    return evaluated.matrix_world @ evaluated.data.vertices[0].co


def check(path):
    if path.suffix == ".blend":
        bpy.ops.wm.open_mainfile(filepath=str(path), use_scripts=False)
    else:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.fbx(filepath=str(path), use_anim=False)
    (rig,) = [obj for obj in bpy.context.scene.objects if obj.type == "ARMATURE"]
    assert len(rig.pose.bones) == 9
    meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
    assert len(meshes) == 19, len(meshes)
    for mesh in meshes:
        assert mesh.find_armature() == rig, mesh.name
    pad, other, base = [bpy.data.objects[key] for key in ("pad_a", "pad_b", "base_housing")]
    assert rig.pose.bones["left"].parent.name == "hand"
    left = rig.pose.bones["left"]
    initial, opposite, fixed = point(pad), point(other), point(base)
    left.location.y = 0.002
    shift = (point(pad) - initial).length
    print(path.name, "slide travel (m)", shift, "bones", len(rig.pose.bones), "meshes", len(meshes))
    assert abs(shift - 0.002) < 1e-5, shift
    assert (point(other) - opposite).length < 1e-6
    left.location.y = 0
    shoulder = rig.pose.bones["shoulder"]
    shoulder.rotation_mode = "XYZ"
    shoulder.rotation_euler.y = 0.2
    assert (point(pad) - initial).length > 0.005
    assert (point(base) - fixed).length < 1e-6
    return initial


paths = sys.argv[sys.argv.index("--") + 1 :]
blend, fbx = (check(Path(path).resolve()) for path in paths)
assert (blend - fbx).length < 1e-5, (blend, fbx)
print("Armature round trip passed")
