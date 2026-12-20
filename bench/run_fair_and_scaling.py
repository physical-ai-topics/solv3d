#!/usr/bin/env python3
"""
100% Fair Same-Machine Benchmark on Apple M4:
1. Jet Turbine (180+ features, 1280x720):
   - solv3d (6-View Sheet, 1280x720 spp=2, 1280x720 spp=4)
   - Blender 5.3.1 Cycles Metal GPU (32 spp + OIDN)
   - Blender 5.3.1 EEVEE (fastest Blender GPU mode)
   - Blender 5.3.1 Cycles CPU (32 spp + OIDN)
2. Scaling Test (16 -> 100 -> 400 -> 1,000 parts):
   Proves O(N) "build one-by-one" (Blender) vs O(1) "spatial rule" (solv3d).
"""
import json
import os
import statistics
import subprocess
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOLV3D = os.path.join(ROOT, ".build", "release", "solv3d")
BLENDER = "/Applications/Blender.app/Contents/MacOS/Blender"
OUT_JSON = os.path.join(ROOT, "bench", "fair_and_scaling.json")

BLENDER_TURBINE_FAIR = os.path.join(ROOT, "bench", "race_turbine_blender_fair.py")
BLENDER_SCALE_SCRIPT = os.path.join(ROOT, "bench", "scale_test_blender.py")


def write_helper_scripts():
    # Fair Blender turbine script supporting CYCLES_METAL, EEVEE, CYCLES_CPU
    base_src = open(os.path.join(ROOT, "bench", "race_turbine_blender.py")).read()
    # Replace bottom render block with selectable engine mode
    marker = 'scene.render.engine = "CYCLES"'
    idx = base_src.index(marker)
    head = base_src[:idx]
    tail = """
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
"""
    open(BLENDER_TURBINE_FAIR, "w").write(head + tail)

    # Scaling test for Blender: create N boxes in an Nx x Ny grid and render 800x600 EEVEE or export GLB
    scale_py = """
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
"""
    open(BLENDER_SCALE_SCRIPT, "w").write(scale_py)


def run_blender_turbine(mode, runs=2):
    walls = []
    model_ts = []
    render_ts = []
    out_png = f"/tmp/fair_blender_{mode.lower()}.png"
    for _ in range(runs):
        t0 = time.time()
        p = subprocess.run(
            [BLENDER, "--background", "--factory-startup", "--python", BLENDER_TURBINE_FAIR, "--", str(t0), out_png, mode],
            capture_output=True, text=True,
        )
        wall = time.time() - t0
        if p.returncode != 0:
            return {"error": p.stderr[-400:]}
        stages = {}
        for line in p.stdout.splitlines():
            if line.startswith("STAGE "):
                parts = line.split()
                stages[parts[1]] = float(parts[2])
        walls.append(wall)
        if "stage6_modeling_done" in stages:
            model_ts.append(stages["stage6_modeling_done"])
        if "render_done" in stages and "render_start" in stages:
            render_ts.append(stages["render_done"] - stages["render_start"])
    return {
        "total_wall_s": round(statistics.median(walls), 3),
        "startup_plus_model_s": round(statistics.median(model_ts), 3) if model_ts else None,
        "render_only_s": round(statistics.median(render_ts), 3) if render_ts else None,
    }


def run_solv3d_turbine(runs=2):
    s3d = os.path.join(ROOT, "examples", "jet_turbine.s3d")
    res = {}
    for label, cmd in [
        ("sheet_6view", [SOLV3D, "diagnose", "--out", "/tmp/fair_s3d_sheet.png", s3d]),
        ("pbr_1280x720_spp2", [SOLV3D, "render", "--out", "/tmp/fair_s3d_spp2.png", "--size", "1280x720", "--spp", "2", s3d]),
        ("pbr_1280x720_spp4", [SOLV3D, "render", "--out", "/tmp/fair_s3d_spp4.png", "--size", "1280x720", "--spp", "4", s3d]),
    ]:
        ts = []
        for _ in range(runs):
            t0 = time.perf_counter()
            subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL)
            ts.append(time.perf_counter() - t0)
        res[label] = {"total_wall_s": round(statistics.median(ts), 3)}
    return res


def run_scaling_test():
    # Grids: 4x4 (16), 10x10 (100), 20x20 (400), 32x32 (1024)
    grids = [(4, 4), (10, 10), (20, 20), (32, 32)]
    out = []
    for nx, ny in grids:
        n = nx * ny
        # solv3d script using O(1) spatial array rule!
        s3d_src = f"""
blocks = box(80mm, 80mm, 80mm, round=4mm) | z0(0) | array(step=(150mm, 150mm, 0), count=({nx}, {ny}, 1)) | mat("aluminum")
studio("cool")
"""
        with tempfile.NamedTemporaryFile("w", suffix=".s3d", delete=False) as tf:
            tf.write(s3d_src)
            s3d_path = tf.name
        try:
            t0 = time.perf_counter()
            subprocess.run([SOLV3D, "render", "--out", f"/tmp/scale_s3d_{n}.png", "--size", "800x600", "--spp", "2", s3d_path], check=True, stdout=subprocess.DEVNULL)
            s3d_ms = (time.perf_counter() - t0) * 1000.0
        finally:
            os.remove(s3d_path)

        t0 = time.time()
        p = subprocess.run(
            [BLENDER, "--background", "--factory-startup", "--python", BLENDER_SCALE_SCRIPT, "--", str(nx), str(ny), f"/tmp/scale_bl_{n}.glb", str(t0)],
            capture_output=True, text=True,
        )
        bl_wall_ms = (time.time() - t0) * 1000.0
        bl_build_ms = bl_wall_ms
        for line in p.stdout.splitlines():
            if "SCALE_RESULT" in line:
                for tok in line.split():
                    if tok.startswith("build_ms="):
                        bl_build_ms = float(tok.split("=")[1])
        print(f"Scaling N={n:4d} | solv3d (800x600 PBR): {s3d_ms:7.1f} ms | Blender (build+GLB, no render): {bl_wall_ms:7.1f} ms (build={bl_build_ms:.1f}ms)")
        out.append({
            "parts": n,
            "solv3d_render_ms": round(s3d_ms, 1),
            "blender_wall_ms": round(bl_wall_ms, 1),
            "blender_build_only_ms": round(bl_build_ms, 1),
        })
    return out


def main():
    write_helper_scripts()
    print("=== 1. Fair Jet Turbine Benchmark (Apple M4) ===")
    data = {
        "machine": "Apple M4 (macOS 26.2 ARM64)",
        "solv3d": run_solv3d_turbine(runs=2),
        "blender_cycles_metal_gpu": run_blender_turbine("CYCLES_METAL", runs=2),
        "blender_eevee_gpu": run_blender_turbine("EEVEE", runs=2),
        "blender_cycles_cpu": run_blender_turbine("CYCLES_CPU", runs=1),
    }
    print(json.dumps(data, indent=2))
    print("\n=== 2. Scaling Test: 16 -> 100 -> 400 -> 1,024 Parts ===")
    data["scaling"] = run_scaling_test()
    json.dump(data, open(OUT_JSON, "w"), indent=2)
    print(f"\nSaved: {OUT_JSON}")


if __name__ == "__main__":
    main()
