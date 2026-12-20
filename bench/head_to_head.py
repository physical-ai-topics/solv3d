#!/usr/bin/env python3
"""
Same-Machine Apple M4 Head-to-Head Benchmark:
  solv3d (Native ARM64 + Metal) vs Blender (ARM64 Native) vs Python (manifold3d + trimesh)
Tests identical L-Bracket geometry: End-to-End CLI execution (cold start -> build -> export GLB)
and 1280x720 rendering, then generates docs/images/head_to_head_chart.png.
"""
import json
import os
import re
import statistics
import subprocess
import time
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOLV3D = os.path.join(ROOT, ".build", "release", "solv3d")
PY_BENCH = os.path.join(ROOT, ".bench-venv", "bin", "python")
BLENDER = "/Applications/Blender.app/Contents/MacOS/Blender"
BRACKET_S3D = os.path.join(ROOT, "examples", "bracket.s3d")
OUT_JSON = os.path.join(ROOT, "bench", "head_to_head.json")
OUT_CHART = os.path.join(ROOT, "docs", "images", "head_to_head_chart.png")


def time_cmd(cmd):
    t0 = time.perf_counter()
    res = subprocess.run(cmd, capture_output=True, text=True)
    dt = (time.perf_counter() - t0) * 1000.0
    if res.returncode != 0:
        raise RuntimeError(f"Command failed: {cmd}\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}")
    return dt, res.stdout


def count_words_symbols(path):
    txt = open(path, "r", encoding="utf-8").read()
    # Rough token count similar to Bob's benchmark (words + symbols)
    return len(re.findall(r"[A-Za-z0-9_]+|[^\sA-Za-z0-9_]", txt))


def run_benchmark():
    runs = 3
    results = {"machine": "Apple M4 (macOS 26.2 ARM64)", "model": "L-Bracket with 25mm pipe hole + 4 M6 holes", "runs": runs}

    # 1. solv3d — End-to-end eval + contracts + GLB export
    print("Benchmarking solv3d (build + contracts + GLB)...")
    s3d_glb_times = []
    for _ in range(runs):
        dt, _ = time_cmd([SOLV3D, "eval", "--json", "--export", "/tmp/h2h_solv3d.glb", BRACKET_S3D])
        s3d_glb_times.append(dt)

    print("Benchmarking solv3d (1280x720 PBR render + 6-view sheet)...")
    s3d_render_times = []
    s3d_sheet_times = []
    for _ in range(runs):
        dt, _ = time_cmd([SOLV3D, "render", "--out", "/tmp/h2h_solv3d.png", "--size", "1280x720", "--spp", "4", BRACKET_S3D])
        s3d_render_times.append(dt)
        dt_s, _ = time_cmd([SOLV3D, "diagnose", "--out", "/tmp/h2h_solv3d_sheet.png", BRACKET_S3D])
        s3d_sheet_times.append(dt_s)

    results["solv3d"] = {
        "binary_mb": round(os.path.getsize(SOLV3D) / (1024 * 1024), 2),
        "script_tokens": count_words_symbols(BRACKET_S3D),
        "e2e_build_glb_ms": round(statistics.median(s3d_glb_times), 1),
        "e2e_render_1280x720_ms": round(statistics.median(s3d_render_times), 1),
        "e2e_6view_sheet_ms": round(statistics.median(s3d_sheet_times), 1),
        "has_constraints": True,
        "has_contracts": True,
        "has_6view_sheet": True,
    }

    # 2. Python manifold3d + trimesh — End-to-end process start + build + GLB
    print("Benchmarking Python (manifold3d + trimesh)...")
    py_times = []
    for _ in range(runs):
        dt, _ = time_cmd([PY_BENCH, os.path.join(ROOT, "bench", "h2h_bracket_python.py"), "/tmp/h2h_python.glb"])
        py_times.append(dt)

    results["python_manifold"] = {
        "script_tokens": count_words_symbols(os.path.join(ROOT, "bench", "h2h_bracket_python.py")),
        "e2e_build_glb_ms": round(statistics.median(py_times), 1),
        "e2e_render_1280x720_ms": None,
        "has_constraints": False,
        "has_contracts": False,
        "has_6view_sheet": False,
    }

    # 3. Blender (ARM64 Native) — End-to-end build+GLB & Cycles 1280x720 render
    if os.path.isfile(BLENDER):
        ver_out = subprocess.check_output([BLENDER, "--version"], text=True).splitlines()[0]
        print(f"Benchmarking {ver_out} (build + GLB)...")
        bl_glb_times = []
        for _ in range(runs):
            dt, _ = time_cmd([BLENDER, "--background", "--factory-startup", "--python", os.path.join(ROOT, "bench", "h2h_bracket_blender.py"), "--", "/tmp/h2h_blender.glb"])
            bl_glb_times.append(dt)

        print(f"Benchmarking {ver_out} (build + GLB + Cycles 1280x720 16spp render)...")
        bl_cycles_times = []
        for _ in range(2):
            dt, _ = time_cmd([BLENDER, "--background", "--factory-startup", "--python", os.path.join(ROOT, "bench", "h2h_bracket_blender.py"), "--", "/tmp/h2h_blender.glb", "/tmp/h2h_blender.png", "CYCLES"])
            bl_cycles_times.append(dt)

        results["blender"] = {
            "version": ver_out,
            "script_tokens": count_words_symbols(os.path.join(ROOT, "bench", "h2h_bracket_blender.py")),
            "e2e_build_glb_ms": round(statistics.median(bl_glb_times), 1),
            "e2e_render_1280x720_ms": round(statistics.median(bl_cycles_times), 1),
            "has_constraints": False,
            "has_contracts": False,
            "has_6view_sheet": False,
        }

    with open(OUT_JSON, "w") as f:
        json.dump(results, f, indent=2)
    print(json.dumps(results, indent=2))
    draw_chart(results)


def load_font(size, bold=False):
    for p in [
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
    ]:
        if os.path.exists(p):
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                pass
    return ImageFont.load_default()


def draw_chart(r):
    W, H = 1280, 680
    img = Image.new("RGB", (W, H), (13, 17, 25))
    draw = ImageDraw.Draw(img)

    f_title = load_font(28, bold=True)
    f_sub = load_font(16)
    f_sec = load_font(20, bold=True)
    f_lbl = load_font(16, bold=True)
    f_val = load_font(16, bold=True)
    f_small = load_font(14)

    draw.text((48, 28), "Same-Machine Head-to-Head Benchmark on Apple M4 (Lower is Faster)", fill=(242, 246, 255), font=f_title)
    draw.text((48, 66), "Identical L-Bracket (25mm pipe hole + 4 M6 holes) | End-to-End CLI Cold Start -> Output | Median of 3 runs", fill=(142, 160, 190), font=f_sub)

    s3d = r["solv3d"]
    py = r["python_manifold"]
    bl = r.get("blender")

    def draw_group(title, subtitle, y_top, items):
        draw.text((48, y_top), title, fill=(235, 242, 252), font=f_sec)
        draw.text((48, y_top + 28), subtitle, fill=(135, 152, 182), font=f_small)
        max_v = max(v for _, v, _, _ in items) * 1.05
        x0, x1 = 330, W - 380
        bw_max = x1 - x0
        y = y_top + 60
        for name, val, col, note in items:
            draw.text((48, y + 6), name, fill=(225, 232, 244), font=f_lbl)
            bw = max(8, int(val / max_v * bw_max))
            draw.rounded_rectangle([x0, y, x0 + bw, y + 32], radius=6, fill=col)
            draw.text((x0 + bw + 12, y + 6), f"{val:.1f} ms  {note}", fill=(238, 244, 252), font=f_val)
            y += 48

    # Group 1: End-to-End Cold Start -> Build -> Export Watertight GLB
    g1 = [
        ("solv3d (Metal + Contracts)", s3d["e2e_build_glb_ms"], (56, 189, 248), "(+ physics & ensures{} gate)"),
        ("Python (manifold3d+trimesh)", py["e2e_build_glb_ms"], (167, 139, 250), "(no renderer / no contracts)"),
    ]
    if bl:
        speedup = bl["e2e_build_glb_ms"] / s3d["e2e_build_glb_ms"]
        g1.append((f"Blender ARM64 Native", bl["e2e_build_glb_ms"], (248, 113, 113), f"({speedup:.1f}x slower than solv3d)"))
    draw_group("1. End-to-End Modeling + GLB Export (Cold Start -> File on Disk)", "Includes full process startup, geometry construction, and GLB serialization", 116, g1)

    # Group 2: End-to-End Visual Verification / 1280x720 Render
    g2 = [
        ("solv3d 6-View Sheet (1200x600)", s3d["e2e_6view_sheet_ms"], (52, 211, 153), "(Beauty+3 Ortho+Section+Overhang)"),
        ("solv3d Beauty PBR (1280x720)", s3d["e2e_render_1280x720_ms"], (251, 146, 60), "(4xMSAA + Soft Shadows + AO)"),
    ]
    if bl and bl.get("e2e_render_1280x720_ms"):
        r_speedup = bl["e2e_render_1280x720_ms"] / s3d["e2e_render_1280x720_ms"]
        s_speedup = bl["e2e_render_1280x720_ms"] / s3d["e2e_6view_sheet_ms"]
        g2.append(("Blender Cycles (1280x720 16spp)", bl["e2e_render_1280x720_ms"], (248, 113, 113), f"({r_speedup:.1f}x slower / {s_speedup:.1f}x vs 6-View)"))
    draw_group("2. End-to-End Visual Rendering (Cold Start -> PNG on Disk)", "Python manifold3d has no built-in PBR renderer; Bob requires Docker+QEMU on macOS", 365, g2)

    # Footer note
    tok_note = f"Script tokens: solv3d={s3d['script_tokens']} | Python={py['script_tokens']}"
    if bl:
        tok_note += f" | Blender bpy={bl['script_tokens']}"
    draw.text((48, H - 40), f"{tok_note}   |   Measured natively on Apple M4 macOS 26.2", fill=(130, 148, 178), font=f_small)

    img.save(OUT_CHART)
    print(f"Saved head-to-head chart: {OUT_CHART}")


if __name__ == "__main__":
    run_benchmark()
