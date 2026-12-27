"""Re-import skinned GLB clips and native FBX assets in background Blender."""

import sys
from pathlib import Path

import bpy

folder = Path(sys.argv[sys.argv.index("--") + 1]).resolve()


def check(name, expected, ext):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 24
    file = str(folder / (name + ext))
    if ext == ".fbx":
        bpy.ops.import_scene.fbx(filepath=file, use_anim=False)
    else:
        bpy.ops.import_scene.gltf(filepath=file)
    (rig,) = [o for o in scene.objects if o.type == "ARMATURE"]
    parts = [
        o
        for o in scene.objects
        if o.type == "MESH"
        and o.name not in {bone.custom_shape.name for bone in rig.pose.bones if bone.custom_shape}
    ]
    print(name, ext, len(parts), len(rig.pose.bones))
    assert len(rig.pose.bones) == expected
    assert parts and all(o.find_armature() == rig for o in parts)
    assert all(abs(sum(g.weight for g in v.groups) - 1) < 1e-4 for o in parts for v in o.data.vertices)

    def positions():
        bpy.context.view_layer.update()
        graph = bpy.context.evaluated_depsgraph_get()
        points = []
        for obj in parts:
            mesh = obj.evaluated_get(graph)
            points.extend(mesh.matrix_world @ v.co for v in list(mesh.data.vertices)[::27])
        return points

    scene.frame_set(0)
    start = positions()
    if ext == ".fbx":
        if name == "arm":
            assert len(parts) == 19
            rig.pose.bones["left"].location.y = 0.002
        else:
            rig.pose.bones["spine"].rotation_mode = "XYZ"
            rig.pose.bones["spine"].rotation_euler.z = 0.35
    else:
        scene.frame_set(6)
    end = positions()
    deviation = max((a - b).length for a, b in zip(start, end))
    print("maximum sampled displacement (metres)", deviation)
    if name == "arm":
        assert abs(deviation - 0.002) < 1e-5, deviation
    else:
        assert 0.03 < deviation < 2, deviation
    if name == "walker" and ext == ".glb":
        samples = []
        for frame in range(13):
            scene.frame_set(frame)
            samples.append(rig.matrix_world @ rig.pose.bones["right_foot"].head)
        drift = max((p - samples[0]).length for p in samples)
        print("stance drift (m)", drift)
        assert drift < 1e-4, drift


for name, bones in [("walker", 15), ("wing", 15), ("field_fox", 17)]:
    check(name, bones, ".glb")
check("walker", 15, ".fbx")
check("arm", 9, ".fbx")


def trajectories(ext):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 24
    path = str(folder / ("motions." + ext))
    if ext == "fbx":
        bpy.ops.import_scene.fbx(filepath=path, use_anim=True, anim_offset=0)
    else:
        bpy.ops.import_scene.gltf(filepath=path)
    (rig,) = [obj for obj in scene.objects if obj.type == "ARMATURE"]
    actions = {a.name.split("|")[-1]: a for a in bpy.data.actions}
    print(ext, sorted(actions))
    assert set(actions) == {"walk", "run", "idle", "wave", "jump"}
    for track in rig.animation_data.nla_tracks:
        track.mute = True
    result = {}
    for name in ["walk", "idle", "wave", "run", "jump"]:
        action = actions[name]
        rig.animation_data.action = action
        if len(action.slots):
            rig.animation_data.action_slot = action.slots[0]
        result[name] = []
        for frame in range(25):
            scene.frame_set(frame)
            result[name].extend(
                rig.matrix_world @ bone.head for bone in sorted(rig.pose.bones, key=lambda bone: bone.name)
            )
    return result


a = trajectories("glb")
b = trajectories("fbx")
for name in a:
    assert len(a[name]) == len(b[name]) == 375
    error = max((x - y).length for x, y in zip(a[name], b[name]))
    print(name, "Maximum GLB/FBX joint difference (m)", error)
    assert error < 1e-5
print("Skinning checks passed")
