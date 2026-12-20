#!/usr/bin/env python3
"""
Run comprehensive Apple Silicon benchmarks across all solv3d models
and generate clean PNG benchmark charts for documentation and articles.
"""
import json
import os
import statistics
import subprocess
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BIN = os.path.join(ROOT, ".build", "release", "solv3d")
OUT_JSON = os.path.join(ROOT, "bench", "results.json")
IMG_DIR = os.path.join(ROOT, "docs", "images")
os.makedirs(IMG_DIR, exist_ok=True)
os.makedirs(os.path.dirname(OUT_JSON), exist_ok=True)

MODELS = [
    ("bracket", "examples/bracket.s3d", "3D-Print L-Bracket"),
    ("robot_gripper", "examples/robot_gripper.s3d", "Robot 2-Finger Gripper"),
    ("desk_lamp", "examples/desk_lamp.s3d", "Brass & Marble Lamp"),
    ("sensor_mount", "examples/sensor_mount.s3d", "LiDAR + Stereo Mount"),
    ("mug", "examples/mug.s3d", "Ceramic Mug (w/ solve)"),
]


def run_bench(rel_path, runs=3):
    samples = []
    for _ in range(runs):
        res = subprocess.run(
            [BIN, "bench", os.path.join(ROOT, rel_path)],
            capture_output=True,
            text=True,
            check=True,
        )
        samples.append(json.loads(res.stdout))
    keys = [
        "metal_init_ms",
        "parse_and_eval_ms",
        "diagnostics_ms",
        "gpu_6view_sheet_1200x600_ms",
        "gpu_beauty_1280x720_ms",
        "gpu_glb_export_ms",
    ]
    med = {k: round(statistics.median(s[k] for s in samples), 2) for k in keys}
    med["gpu"] = samples[0]["gpu"]
    med["glb_triangles"] = samples[0]["glb_triangles"]
    med["all_contracts_passed"] = samples[0]["all_contracts_passed"]
    med["runs"] = runs
    return med


def load_font(size, bold=False):
    candidates = [
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/Library/Fonts/Arial.ttf",
    ]
    for p in candidates:
        if os.path.exists(p):
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                pass
    return ImageFont.load_default()


def draw_benchmark_chart(results, out_path):
    W, H = 1280, 740
    img = Image.new("RGB", (W, H), (13, 17, 25))
    draw = ImageDraw.Draw(img)

    f_title = load_font(30, bold=True)
    f_sub = load_font(17, bold=False)
    f_lbl = load_font(16, bold=True)
    f_val = load_font(15, bold=True)
    f_small = load_font(14, bold=False)

    bin_kb = os.path.getsize(BIN) // 1024
    draw.text((48, 32), "solv3d Benchmarks on Apple M4 (Metal GPU, Native ARM64)", fill=(240, 245, 255), font=f_title)
    draw.text((48, 72), f"Median of 3 runs per model | Zero external dependencies | Binary size: {bin_kb} KB", fill=(142, 160, 190), font=f_sub)

    # Legend
    legend = [
        ("Parse + Constraints", (56, 189, 248)),
        ("Physics + Contracts", (52, 211, 153)),
        ("6-View Sheet (1200x600 GPU)", (251, 146, 60)),
        ("Watertight GLB Export (GPU)", (167, 139, 250)),
        ("Beauty PBR (1280x720 4xMSAA)", (244, 114, 182)),
    ]
    lx = 48
    ly = 112
    for name, col in legend:
        draw.rounded_rectangle([lx, ly + 3, lx + 14, ly + 17], radius=3, fill=col)
        draw.text((lx + 22, ly), name, fill=(210, 222, 240), font=f_small)
        lx += 240

    # Horizontal grouped bar chart for non-solve models + mug rendering
    chart_x0 = 260
    chart_x1 = W - 95
    chart_w = chart_x1 - chart_x0

    max_ms = max(
        max(
            r["gpu_beauty_1280x720_ms"],
            r["gpu_6view_sheet_1200x600_ms"],
            r["gpu_glb_export_ms"],
            r["diagnostics_ms"],
            r["parse_and_eval_ms"] if k != "mug" else 0,
        )
        for k, r in results.items()
    )
    max_ms = max(max_ms * 1.12, 100.0)

    # Grid lines
    grid_y0 = 158
    grid_y1 = H - 82
    for frac in [0.0, 0.25, 0.5, 0.75, 1.0]:
        gx = int(chart_x0 + chart_w * frac)
        draw.line([(gx, grid_y0), (gx, grid_y1)], fill=(34, 43, 60), width=1)
        val_txt = f"{int(max_ms * frac)} ms"
        draw.text((gx - 18, grid_y1 + 10), val_txt, fill=(130, 148, 178), font=f_small)

    row_h = (grid_y1 - grid_y0) // len(MODELS)
    for idx, (key, _, label) in enumerate(MODELS):
        r = results[key]
        ry = grid_y0 + idx * row_h + 10
        draw.text((48, ry + 18), label, fill=(235, 242, 252), font=f_lbl)
        tri_str = f"{r['glb_triangles']:,} tris | contracts: {'PASS' if r['all_contracts_passed'] else 'FAIL'}"
        draw.text((48, ry + 42), tri_str, fill=(125, 145, 175), font=f_small)
        if key == "mug":
            draw.text((48, ry + 62), f"(solve 60-iter opt: {r['parse_and_eval_ms']:.0f}ms)", fill=(251, 191, 36), font=f_small)

        bars = [
            (r["parse_and_eval_ms"] if key != "mug" else 12.0, legend[0][1], f"{r['parse_and_eval_ms']:.1f}ms" if key != "mug" else "solve"),
            (r["diagnostics_ms"], legend[1][1], f"{r['diagnostics_ms']:.1f}ms"),
            (r["gpu_6view_sheet_1200x600_ms"], legend[2][1], f"{r['gpu_6view_sheet_1200x600_ms']:.1f}ms"),
            (r["gpu_glb_export_ms"], legend[3][1], f"{r['gpu_glb_export_ms']:.1f}ms"),
            (r["gpu_beauty_1280x720_ms"], legend[4][1], f"{r['gpu_beauty_1280x720_ms']:.1f}ms"),
        ]
        bar_h = 12
        gap = 4
        for bi, (val, col, txt) in enumerate(bars):
            by = ry + bi * (bar_h + gap)
            bw = max(4, int(min(val, max_ms) / max_ms * chart_w))
            draw.rounded_rectangle([chart_x0, by, chart_x0 + bw, by + bar_h], radius=3, fill=col)
            draw.text((chart_x0 + bw + 8, by - 2), txt, fill=(215, 225, 240), font=f_small)

        if idx < len(MODELS) - 1:
            sep_y = grid_y0 + (idx + 1) * row_h - 2
            draw.line([(48, sep_y), (chart_x1, sep_y)], fill=(26, 33, 48), width=1)

    draw.text((48, H - 36), "Note: Mug includes 60-iteration Nelder-Mead solve() optimization in parse_and_eval_ms. All GPU metrics measured on Apple M4 Metal.", fill=(120, 138, 168), font=f_small)
    img.save(out_path)
    print(f"Saved chart: {out_path}")


def main():
    results = {}
    for key, path, label in MODELS:
        print(f"Benchmarking {label} ({path})...")
        results[key] = run_bench(path, runs=3)
    with open(OUT_JSON, "w") as f:
        json.dump(results, f, indent=2)
    print(f"Saved JSON: {OUT_JSON}")
    draw_benchmark_chart(results, os.path.join(IMG_DIR, "benchmark_chart.png"))


if __name__ == "__main__":
    main()
