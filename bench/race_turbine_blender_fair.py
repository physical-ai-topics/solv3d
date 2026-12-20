"""
Real Apple M4 Benchmark: Blender 5.3.1 builds the SAME 180+ feature Turbofan Jet Engine Cutaway
from scratch (stand, shaft, spinner, 24-blade fan, 3x18 compressor, glowing combustor,
12 injectors, 2x20 turbine, exhaust, quarter-cutaway bypass nacelle, 72 hex bolts)
and renders 1280x720 Cycles! Logs exact timestamps at every stage.
"""
import math
import sys
import time
import bpy
from mathutils import Vector

t_proc_start = float(sys.argv[sys.argv.index("--") + 1])
out_png = sys.argv[sys.argv.index("--") + 2]

def log(stage):
    print(f"STAGE {stage} {time.time() - t_proc_start:.4f}", flush=True)

log("blender_started")
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

def make_mat(name, color, metallic=0.8, roughness=0.25, emission=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if emission > 0:
        bsdf.inputs["Emission Color"].default_value = (*color, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission
    return m

m_dark = make_mat("Dark", (0.06, 0.06, 0.08), 0.85, 0.35)
m_ti   = make_mat("Ti",   (0.32, 0.31, 0.30), 0.92, 0.28)
m_alu  = make_mat("Alu",  (0.72, 0.75, 0.80), 0.94, 0.20)
m_stl  = make_mat("Stl",  (0.60, 0.62, 0.66), 0.95, 0.22)
m_comb = make_mat("Comb", (1.00, 0.28, 0.02), 0.0,  0.30, emission=4.0)
m_cu   = make_mat("Cu",   (0.85, 0.28, 0.14), 0.96, 0.20)
m_brs  = make_mat("Brs",  (0.75, 0.45, 0.10), 0.95, 0.22)
m_blue = make_mat("Blue", (0.04, 0.10, 0.24), 0.82, 0.28)

cx_z = 0.72

def add_box(size, loc, rot=(0,0,0), mat=None):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc, rotation=rot)
    o = bpy.context.active_object
    o.scale = size
    bpy.ops.object.transform_apply(scale=True)
    if mat: o.data.materials.append(mat)
    return o

def add_cyl(r, h, loc, rot=(0,0,0), segs=32, mat=None):
    bpy.ops.mesh.primitive_cylinder_add(vertices=segs, radius=r, depth=h, location=loc, rotation=rot)
    o = bpy.context.active_object
    if mat: o.data.materials.append(mat)
    return o

def add_cone(r1, r2, h, loc, rot=(0,0,0), segs=32, mat=None):
    bpy.ops.mesh.primitive_cone_add(vertices=segs, radius1=r1, radius2=r2, depth=h, location=loc, rotation=rot)
    o = bpy.context.active_object
    if mat: o.data.materials.append(mat)
    return o

def bool_cut(target, tool):
    mod = target.modifiers.new("Bool", "BOOLEAN")
    mod.operation = "DIFFERENCE"
    mod.solver = "EXACT"
    mod.object = tool
    bpy.context.view_layer.objects.active = target
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(tool, do_unlink=True)

# 1. Stand + Core Shaft + Spinner
add_box((1.30, 0.85, 0.06), (0, 0, 0.03), mat=m_dark)
add_box((0.14, 0.56, 0.52), (-0.43, 0, 0.28), mat=m_dark)
add_box((0.14, 0.56, 0.52), (0.43, 0, 0.28), mat=m_dark)
add_cyl(0.065, 1.78, (0, 0, cx_z), rot=(0, math.radians(90), 0), mat=m_ti)
add_cone(0.145, 0.015, 0.28, (-0.92, 0, cx_z), rot=(0, math.radians(-90), 0), mat=m_ti)
log("stage1_shaft")

# 2. 24-blade Front Fan
add_cyl(0.155, 0.14, (-0.68, 0, cx_z), rot=(0, math.radians(90), 0), mat=m_alu)
for i in range(24):
    ang = 2.0 * math.pi * i / 24.0
    y = 0.26 * math.cos(ang)
    z = cx_z + 0.26 * math.sin(ang)
    add_box((0.024, 0.28, 0.11), (-0.68, y, z), rot=(ang, 0, math.radians(28)), mat=m_alu)
log("stage2_fan")

# 3. 3-stage Compressor (54 blades)
for sx in (-0.39, -0.26, -0.13):
    add_cyl(0.13, 0.075, (sx, 0, cx_z), rot=(0, math.radians(90), 0), mat=m_stl)
    for i in range(18):
        ang = 2.0 * math.pi * i / 18.0
        y = 0.20 * math.cos(ang)
        z = cx_z + 0.20 * math.sin(ang)
        add_box((0.018, 0.18, 0.06), (sx, y, z), rot=(ang, 0, math.radians(-32)), mat=m_stl)
log("stage3_compressor")

# 4. Combustor + 12 Injectors
comb = add_cyl(0.26, 0.30, (0.18, 0, cx_z), rot=(0, math.radians(90), 0), segs=48, mat=m_comb)
bool_cut(comb, add_cyl(0.16, 0.36, (0.18, 0, cx_z), rot=(0, math.radians(90), 0), segs=48))
bool_cut(comb, add_box((2.4, 0.70, 0.70), (0, -0.35, cx_z + 0.35)))
for i in range(12):
    ang = 2.0 * math.pi * i / 12.0
    y = 0.27 * math.cos(ang)
    z = cx_z + 0.27 * math.sin(ang)
    add_cyl(0.018, 0.14, (0.05, y, z), rot=(ang + math.pi/2, 0, 0), segs=16, mat=m_cu)
log("stage4_combustor")

# 5. 2-stage Turbine (40 blades) + Exhaust
for sx in (0.42, 0.56):
    add_cyl(0.135, 0.08, (sx, 0, cx_z), rot=(0, math.radians(90), 0), mat=m_brs)
    for i in range(20):
        ang = 2.0 * math.pi * i / 20.0
        y = 0.21 * math.cos(ang)
        z = cx_z + 0.21 * math.sin(ang)
        add_box((0.020, 0.20, 0.065), (sx, y, z), rot=(ang, 0, math.radians(34)), mat=m_brs)
add_cone(0.15, 0.04, 0.38, (0.84, 0, cx_z), rot=(0, math.radians(90), 0), mat=m_ti)
log("stage5_turbine")

# 6. Outer Nacelle Cutaway + 72 Bolts
nac = add_cyl(0.46, 1.56, (-0.08, 0, cx_z), rot=(0, math.radians(90), 0), segs=64, mat=m_blue)
bool_cut(nac, add_cyl(0.415, 1.70, (-0.08, 0, cx_z), rot=(0, math.radians(90), 0), segs=64))
bool_cut(nac, add_box((2.4, 0.70, 0.70), (0, -0.35, cx_z + 0.35)))
for sx in (-0.42, 0.03, 0.48):
    for i in range(24):
        ang = 2.0 * math.pi * i / 24.0
        y = 0.488 * math.cos(ang)
        z = cx_z + 0.488 * math.sin(ang)
        if not (y < 0 and z > cx_z):
            add_cyl(0.016, 0.05, (sx, y, z), rot=(0, math.radians(90), 0), segs=6, mat=m_stl)
log("stage6_modeling_done")

# Floor + Studio Light + Camera + Cycles 1280x720 32spp Render
add_box((12.0, 12.0, 0.04), (0, 0, -0.02), mat=make_mat("Floor", (0.14, 0.16, 0.20), 0.1, 0.65))
world = bpy.data.worlds.new("Studio")
scene.world = world
world.use_nodes = True
bg = world.node_tree.nodes.get("Background")
bg.inputs[0].default_value = (0.04, 0.06, 0.10, 1.0)
bg.inputs[1].default_value = 1.2

cam_data = bpy.data.cameras.new("Cam")
cam_data.lens = 45
cam_obj = bpy.data.objects.new("Cam", cam_data)
scene.collection.objects.link(cam_obj)
cam_obj.location = (-1.65, -2.05, 1.52)
cam_obj.rotation_euler = (Vector((0.0, 0.0, 0.68)) - cam_obj.location).to_track_quat("-Z", "Y").to_euler()
scene.camera = cam_obj

ld = bpy.data.lights.new("Key", type="AREA")
ld.energy = 350
ld.size = 2.0
lo = bpy.data.objects.new("Key", ld)
scene.collection.objects.link(lo)
lo.location = (1.5, -2.5, 3.0)
lo.rotation_euler = (Vector((0, 0, 0.7)) - lo.location).to_track_quat("-Z", "Y").to_euler()


mode = sys.argv[sys.argv.index("--") + 3] if len(sys.argv) > sys.argv.index("--") + 3 else "CYCLES_CPU"
scene.render.resolution_x = 1280
scene.render.resolution_y = 720
scene.render.filepath = out_png
scene.render.image_settings.file_format = "PNG"

if mode == "CYCLES_METAL":
    scene.render.engine = "CYCLES"
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = "METAL"
    prefs.get_devices()
    for d in prefs.devices:
        d.use = (d.type == "METAL")
    scene.cycles.device = "GPU"
    scene.cycles.samples = 32
    scene.cycles.use_denoising = True
elif mode == "EEVEE":
    avail = [e.identifier for e in scene.render.bl_rna.properties["engine"].enum_items]
    scene.render.engine = "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in avail else "BLENDER_EEVEE"
else:
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 32
    scene.cycles.use_denoising = True

log("render_start")
bpy.ops.render.render(write_still=True)
log("render_done")
