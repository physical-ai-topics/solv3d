"""Optional Blender bridge. Run inside factory-startup background Blender."""

import json
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector


def add_rig(links, meshes, span):
    """Build a rigid armature. Bone local +Y is the joint axis at rest."""
    bones = bpy.data.armatures.new("Mechanism")
    arm = bpy.data.objects.new("Mechanism", bones)
    bpy.context.collection.objects.link(arm)
    bpy.context.view_layer.objects.active = arm
    arm.show_in_front = True
    bpy.ops.object.mode_set(mode="EDIT")
    for link in links:
        bone = bones.edit_bones.new(link["id"])
        if bone.name != link["id"]:
            raise ValueError("Link name too long for Blender")
        bone.head = Vector(link["origin"])
        bone.tail = bone.head + Vector(link["axis"]) * (span * 0.08)
        if link["parent"]:
            bone.parent = bones.edit_bones[link["parent"]]
    bpy.ops.object.mode_set(mode="OBJECT")
    by_part = {}
    for obj in meshes:
        by_part.setdefault(obj.data.name, []).append(obj)
    for link in links:
        key = link["id"]
        pose = arm.pose.bones[key]
        pose.rotation_mode = "XYZ"
        pose.lock_scale = (True, True, True)
        pose.lock_rotation = (True, link["kind"] != "hinge", True)
        pose.lock_location = (True, link["kind"] != "slide", True)
        pose.bone["joint"] = link["kind"]
        pose.bone["limits"] = link["limits"]
        if link["kind"] != "fixed":
            hinge = link["kind"] == "hinge"
            limit = pose.constraints.new("LIMIT_ROTATION" if hinge else "LIMIT_LOCATION")
            limit.owner_space = "LOCAL"
            if hinge:
                limit.use_limit_y = True
            else:
                limit.use_min_y = limit.use_max_y = True
            limit.min_y, limit.max_y = link["limits"]
        for name in link["parts"]:
            if name not in by_part:
                raise ValueError(f"Cannot bind Blender mesh {name} to {key}")
            for obj in by_part[name]:
                obj.data = obj.data.copy() if obj.data.users > 1 else obj.data
                group = obj.vertex_groups.new(name=key)
                group.add(list(range(len(obj.data.vertices))), 1.0, "REPLACE")
                obj.parent = arm
                obj.modifiers.new("Mechanism", "ARMATURE").object = arm


def add_studio(scene, cfg, center, span):
    dark = cfg["studio"] == "dark"
    world = bpy.data.worlds.new("Studio")
    scene.world = world
    world.color = (0.07, 0.08, 0.105) if dark else (0.33, 0.34, 0.37)
    look = Vector(cfg.get("look", center))
    data = bpy.data.cameras.new("Camera")
    camera = bpy.data.objects.new("Camera", data)
    scene.collection.objects.link(camera)
    scene.camera = camera
    data.clip_start = span * 0.0001
    data.clip_end = span * 1000
    data.sensor_fit = "VERTICAL"
    data.angle = math.radians(cfg["fov"])
    direction = Vector((1.15, -1.5, 1.35)).normalized()
    w, h, _ = cfg.get("render", (1024, 768, 4))
    distance = 0.61 * span * max(1, h / w) / math.sin(data.angle / 2)
    camera.location = Vector(cfg.get("eye", look + distance * direction))
    camera.rotation_euler = (look - camera.location).to_track_quat("-Z", "Y").to_euler()

    def lamp(pos, color, energy, size):
        data = bpy.data.lights.new("Softbox", "AREA")
        data.color = color
        data.energy = energy
        data.shape = "DISK"
        data.size = size
        obj = bpy.data.objects.new("Softbox", data)
        scene.collection.objects.link(obj)
        obj.location = pos
        obj.rotation_euler = (center - obj.location).to_track_quat("-Z", "Y").to_euler()

    if not cfg["lights"]:
        # A broad reflection across horizontal machined surfaces.
        lamp(center + span * Vector((-0.8, 1.05, 1.2)), (0.92, 0.96, 1), 42 * span**2, 1.5 * span)
    if cfg["lights"]:
        for light in cfg["lights"]:
            lamp(light["pos"], light["color"], light["power"], 0.3 * span)
    else:
        lamp(center + span * Vector((-0.7, -1, 1.35)), (1, 0.92, 0.8), 105 * span**2, 1.3 * span)
        lamp(center + span * Vector((1, 0.7, 0.6)), (0.68, 0.83, 1), 94 * span**2, 0.76 * span)
        lamp(center + span * Vector((0.5, -0.3, 1.4)), (0.94, 0.98, 1), 62 * span**2, 0.32 * span)


def main(src, config, dest):
    cfg = json.loads(config.read_text(encoding="utf-8"))
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    bpy.ops.import_scene.gltf(filepath=str(src))
    meshes = [obj for obj in scene.objects if obj.type == "MESH"]
    corners = [obj.matrix_world @ Vector(p) for obj in meshes for p in obj.bound_box]
    low = Vector(map(min, zip(*corners)))
    high = Vector(map(max, zip(*corners)))
    span = (high - low).length
    if cfg["links"] and not cfg.get("render"):
        add_rig(cfg["links"], meshes, span)
    if dest.suffix.lower() == ".fbx":
        result = bpy.ops.export_scene.fbx(
            filepath=str(dest),
            object_types={"ARMATURE", "MESH"},
            add_leaf_bones=False,
            bake_anim=False,
            use_custom_props=True,
            use_mesh_modifiers=False,
        )
        if "FINISHED" not in result:
            raise ValueError("FBX export failed")
        return
    add_studio(scene, cfg, (low + high) * 0.5, span)
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    if dest.suffix.lower() == ".blend":
        bpy.ops.wm.save_as_mainfile(filepath=str(dest))
        return
    scene.render.resolution_x, scene.render.resolution_y, scene.cycles.samples = cfg["render"]
    scene.render.resolution_percentage = 100
    scene.cycles.use_denoising = True
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(dest)
    bpy.ops.render.render(write_still=True)


if __name__ == "__main__":
    main(*(Path(x) for x in sys.argv[sys.argv.index("--") + 1 :]))
