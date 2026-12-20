"""Same L-Bracket built with Blender bpy for Apple M4 head-to-head benchmark."""
import math
import os
import sys
import time
import bpy

argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
out_glb = argv[0] if len(argv) > 0 else "/tmp/h2h_blender.glb"
out_png = argv[1] if len(argv) > 1 else ""
engine = argv[2] if len(argv) > 2 else "CYCLES"

t_model_start = time.perf_counter()

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

def add_box(name, size, loc):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = size
    bpy.ops.object.transform_apply(scale=True)
    return obj

def add_cyl(name, r, h, loc, rot=(0, 0, 0), segs=48):
    bpy.ops.mesh.primitive_cylinder_add(vertices=segs, radius=r, depth=h, location=loc, rotation=rot)
    return bpy.context.active_object

def bool_op(target, tool, op):
    mod = target.modifiers.new(name="Bool", type="BOOLEAN")
    mod.operation = op
    mod.solver = "EXACT"
    mod.object = tool
    bpy.context.view_layer.objects.active = target
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(tool, do_unlink=True)

base = add_box("base", (0.092, 0.054, 0.008), (0.0, 0.0, 0.004))
vert = add_box("vert", (0.012, 0.054, 0.068), (-0.038, 0.0, 0.034))
rib = add_box("rib", (0.056, 0.008, 0.048), (-0.012, 0.0, 0.024))
collar = add_cyl("collar", 0.0205, 0.042, (0.008, 0.0, 0.038), rot=(math.radians(90), 0, 0))

bool_op(base, vert, "UNION")
bool_op(base, rib, "UNION")
bool_op(base, collar, "UNION")

pipe_hole = add_cyl("pipe_hole", 0.0125, 0.080, (0.008, 0.0, 0.038), rot=(math.radians(90), 0, 0))
bool_op(base, pipe_hole, "DIFFERENCE")

for sx, sy in [(0.032, 0.016), (0.032, -0.016), (-0.016, 0.016), (-0.016, -0.016)]:
    h = add_cyl("screw", 0.0032, 0.020, (sx, sy, 0.004), segs=32)
    bool_op(base, h, "DIFFERENCE")

mat = bpy.data.materials.new("Orange")
mat.use_nodes = True
bsdf = mat.node_tree.nodes.get("Principled BSDF")
bsdf.inputs["Base Color"].default_value = (0.82, 0.14, 0.01, 1.0)
bsdf.inputs["Metallic"].default_value = 0.15
bsdf.inputs["Roughness"].default_value = 0.38
base.data.materials.append(mat)

bpy.ops.export_scene.gltf(filepath=out_glb, export_format="GLB")
t_model_end = time.perf_counter()

t_render_ms = 0.0
if out_png:
    t_r0 = time.perf_counter()
    scene.render.resolution_x = 1280
    scene.render.resolution_y = 720
    scene.render.filepath = out_png
    scene.render.image_settings.file_format = "PNG"

    cam_data = bpy.data.cameras.new("Cam")
    cam_obj = bpy.data.objects.new("Cam", cam_data)
    scene.collection.objects.link(cam_obj)
    cam_obj.location = (0.135, -0.165, 0.115)
    direction = (0.0 - 0.135, 0.0 - (-0.165), 0.030 - 0.115)
    from mathutils import Vector
    cam_obj.rotation_euler = Vector(direction).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam_obj

    light_data = bpy.data.lights.new("Key", type="AREA")
    light_data.energy = 25
    light_obj = bpy.data.objects.new("Key", light_data)
    scene.collection.objects.link(light_obj)
    light_obj.location = (0.25, -0.28, 0.35)

    if engine == "CYCLES":
        scene.render.engine = "CYCLES"
        scene.cycles.device = "CPU"
        scene.cycles.samples = 16
        scene.cycles.use_denoising = False
    else:
        scene.render.engine = "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in [e.identifier for e in scene.render.bl_rna.properties["engine"].enum_items] else "BLENDER_EEVEE"

    bpy.ops.render.render(write_still=True)
    t_render_ms = (time.perf_counter() - t_r0) * 1000.0

print(f"BLENDER_METRICS model_export_ms={(t_model_end - t_model_start)*1000:.2f} render_ms={t_render_ms:.2f}")
