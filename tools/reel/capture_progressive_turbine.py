#!/usr/bin/env python3
"""
Capture 6 progressive construction stages of the Turbofan Jet Engine in solv3d
and measure exact real-world execution times on Apple M4.
"""
import json
import os
import subprocess
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BIN = os.path.join(ROOT, ".build", "release", "solv3d")
OUT_DIR = os.path.join(ROOT, "out", "race_stages")
os.makedirs(OUT_DIR, exist_ok=True)

HEADER = """
_stand_base = box(1.30, 0.85, 0.06, round=0.015) | z0(0)
_stand_pillar = box(0.14, 0.56, 0.52, round=0.015) | at(0, 0, 0.28) | array(step=(0.86, 0, 0), count=(2, 1, 1))
stand = _stand_base | add(_stand_pillar) | mat("dark_metal")
cx_z = 0.72
_shaft = cyl(r=0.065, h=1.78, round=0.01) | rot(0, 90, 0) | at(0, 0, cx_z)
_spinner = cone(r0=0.145, r1=0.015, h=0.28) | rot(0, -90, 0) | at(-0.92, 0, cx_z)
core_shaft = _shaft | smooth_add(_spinner, k=0.015) | mat("titanium")
"""

S2 = """
_fan_blade = box(0.28, 0.024, 0.11, round=0.005) | rot(28, 0, 0) | at(0.26, 0, 0) | radial(24) | rot(0, 90, 0) | at(-0.68, 0, cx_z)
_fan_hub = cyl(r=0.155, h=0.14, round=0.015) | rot(0, 90, 0) | at(-0.68, 0, cx_z)
front_fan = _fan_hub | add(_fan_blade) | mat("aluminum", roughness=0.20)
"""

S3 = """
_comp_blade = box(0.18, 0.018, 0.06, round=0.004) | rot(-32, 0, 0) | at(0.20, 0, 0) | radial(18) | rot(0, 90, 0)
_comp_stage = _comp_blade | add(cyl(r=0.13, h=0.075, round=0.008) | rot(0, 90, 0))
compressor = _comp_stage | at(-0.26, 0, cx_z) | array(step=(0.13, 0, 0), count=(3, 1, 1)) | mat("steel", roughness=0.20)
"""

S4 = """
_comb_outer = cyl(r=0.26, h=0.30, round=0.03) | rot(0, 90, 0) | at(0.18, 0, cx_z)
_comb_inner = cyl(r=0.16, h=0.36) | rot(0, 90, 0) | at(0.18, 0, cx_z)
_cut_quarter = box(2.4, 0.70, 0.70) | at(0, -0.35, cx_z + 0.35)
combustor_core = _comb_outer | cut(_comb_inner) | cut(_cut_quarter) | mat("emissive", color=(1.0, 0.38, 0.06), emission=3.8)
injectors = cyl(r=0.018, h=0.14, round=0.004) | rot(0, 90, 0) | at(0.27, 0, 0) | radial(12) | rot(0, 90, 0) | at(0.05, 0, cx_z) | mat("copper")
"""

S5 = """
_turb_blade = box(0.20, 0.020, 0.065, round=0.004) | rot(34, 0, 0) | at(0.21, 0, 0) | radial(20) | rot(0, 90, 0)
_turb_stage = _turb_blade | add(cyl(r=0.135, h=0.08, round=0.008) | rot(0, 90, 0))
turbine = _turb_stage | at(0.49, 0, cx_z) | array(step=(0.14, 0, 0), count=(2, 1, 1)) | mat("brass", roughness=0.22)
exhaust = cone(r0=0.15, r1=0.04, h=0.38) | rot(0, 90, 0) | at(0.84, 0, cx_z) | mat("titanium")
"""

S6 = """
_nacelle_out = cyl(r=0.46, h=1.56, round=0.04) | rot(0, 90, 0) | at(-0.08, 0, cx_z)
_nacelle_in  = cyl(r=0.415, h=1.70) | rot(0, 90, 0) | at(-0.08, 0, cx_z)
_inlet_lip   = torus(R=0.44, r=0.036) | rot(0, 90, 0) | at(-0.84, 0, cx_z)
_flange_ring = torus(R=0.475, r=0.022) | rot(0, 90, 0) | at(-0.42, 0, cx_z) | array(step=(0.45, 0, 0), count=(3, 1, 1))
nacelle = _nacelle_out | smooth_add(_inlet_lip, k=0.02) | add(_flange_ring) | cut(_nacelle_in) | cut(_cut_quarter) | mat("anodized_blue", color=(0.14, 0.24, 0.42), metallic=0.82, roughness=0.28)
_bolt_ring = hex(r=0.016, h=0.05) | at(0.488, 0, 0) | radial(24) | rot(0, 90, 0)
bolts = _bolt_ring | at(-0.42, 0, cx_z) | array(step=(0.45, 0, 0), count=(3, 1, 1)) | cut(_cut_quarter) | mat("steel")
nozzle_shroud = cone(r0=0.42, r1=0.31, h=0.34) | cut(cone(r0=0.38, r1=0.27, h=0.38)) | rot(0, 90, 0) | at(0.84, 0, cx_z) | cut(_cut_quarter) | mat("dark_metal")
"""

FOOTER = """
studio("dark")
camera((-1.65, -2.05, 1.52), look=(0.0, 0.0, 0.68), fov=34)
"""

STAGES = [
    ("stage1", "Stand + Titanium Core Shaft + Spinner", HEADER),
    ("stage2", "+ 24-Blade Swept Front Fan", HEADER + S2),
    ("stage3", "+ 3-Stage Compressor (54 Blades)", HEADER + S2 + S3),
    ("stage4", "+ Glowing Combustor + 12 Copper Injectors", HEADER + S2 + S3 + S4),
    ("stage5", "+ 2-Stage Brass Turbine (40 Blades) + Exhaust", HEADER + S2 + S3 + S4 + S5),
    ("stage6", "+ Bypass Nacelle Cutaway + 72 Hex Bolts", HEADER + S2 + S3 + S4 + S5 + S6),
]

metrics = {"stages": []}
for key, label, body in STAGES:
    s3d_path = os.path.join(OUT_DIR, f"{key}.s3d")
    png_path = os.path.join(OUT_DIR, f"{key}.png")
    open(s3d_path, "w").write(body + FOOTER)
    t0 = time.perf_counter()
    subprocess.run([BIN, "render", "--out", png_path, "--size", "1280x720", "--spp", "2", s3d_path], check=True, stdout=subprocess.DEVNULL)
    dt = time.perf_counter() - t0
    print(f"{key}: {dt*1000:.1f} ms | {label}")
    metrics["stages"].append({"key": key, "label": label, "png": png_path, "wall_s": round(dt, 4)})

# Also time full 1-shot jet_turbine.s3d at 1280x720 spp=2 (fast preview) and spp=4 (final)
full_s3d = os.path.join(ROOT, "examples", "jet_turbine.s3d")
t0 = time.perf_counter()
subprocess.run([BIN, "render", "--out", os.path.join(OUT_DIR, "solv3d_final_spp2.png"), "--size", "1280x720", "--spp", "2", full_s3d], check=True, stdout=subprocess.DEVNULL)
metrics["solv3d_full_1280x720_spp2_s"] = round(time.perf_counter() - t0, 4)

t0 = time.perf_counter()
subprocess.run([BIN, "render", "--out", os.path.join(OUT_DIR, "solv3d_final_spp4.png"), "--size", "1280x720", "--spp", "4", full_s3d], check=True, stdout=subprocess.DEVNULL)
metrics["solv3d_full_1280x720_spp4_s"] = round(time.perf_counter() - t0, 4)

t0 = time.perf_counter()
subprocess.run([BIN, "diagnose", "--out", os.path.join(OUT_DIR, "solv3d_sheet.png"), full_s3d], check=True, stdout=subprocess.DEVNULL)
metrics["solv3d_6view_sheet_s"] = round(time.perf_counter() - t0, 4)

json.dump(metrics, open(os.path.join(OUT_DIR, "solv3d_timings.json"), "w"), indent=2)
print(json.dumps({k: v for k, v in metrics.items() if k != "stages"}, indent=2))
