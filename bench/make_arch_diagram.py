#!/usr/bin/env python3
"""Generate clean architecture comparison visual: Traditional/Bob vs solv3d."""
import os
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs", "images", "architecture_compare.png")


def load_font(size, bold=False):
    candidates = [
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
    ]
    for p in candidates:
        if os.path.exists(p):
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                pass
    return ImageFont.load_default()


W, H = 1280, 680
img = Image.new("RGB", (W, H), (13, 17, 25))
draw = ImageDraw.Draw(img)

f_title = load_font(28, bold=True)
f_sub = load_font(16)
f_h2 = load_font(21, bold=True)
f_box = load_font(16, bold=True)
f_small = load_font(14)

draw.text((48, 30), "Why solv3d Cuts Agent Wall-Clock Time: Architecture Shift", fill=(242, 246, 255), font=f_title)
draw.text((48, 68), "Optimizing single-run CPU time (3ms) isn't enough when LLM round-trips take 5-20s each.", fill=(142, 160, 190), font=f_sub)

# Left panel: Gen-1 (Bob / Traditional CLI CAD)
draw.rounded_rectangle([48, 118, 616, 634], radius=14, fill=(21, 26, 38), outline=(56, 68, 92), width=2)
draw.text((74, 140), "Gen-1: Fast CLI Mesh CSG (e.g. Bob)", fill=(248, 168, 112), font=f_h2)
draw.text((74, 170), "Bottleneck: LLM coordinate guessing + CPU render wait", fill=(150, 164, 188), font=f_small)

left_steps = [
    ("1. LLM writes absolute coordinates", "move(0.41, 0, 0.5) -> prone to 0.5mm drift"),
    ("2. Mesh CSG evaluates on CPU (3ms)", "Mac requires Docker + QEMU emulation"),
    ("3. Warning: 'handle almost touches'", "Burns another 10s LLM round-trip to patch"),
    ("4. CPU Path Tracer (seconds-minutes)", "Single perspective view hides internal flaws"),
    ("5. Repeat 4-8 turns to tune dimensions", "Manual trial & error for volume / stability"),
]
y = 212
for title, desc in left_steps:
    draw.rounded_rectangle([74, y, 590, y + 66], radius=8, fill=(30, 37, 52), outline=(72, 82, 108), width=1)
    draw.text((92, y + 10), title, fill=(235, 240, 248), font=f_box)
    draw.text((92, y + 36), desc, fill=(152, 166, 192), font=f_small)
    y += 80

# Right panel: Gen-2 (solv3d)
draw.rounded_rectangle([664, 118, 1232, 634], radius=14, fill=(16, 28, 38), outline=(56, 189, 248), width=2)
draw.text((690, 140), "Gen-2: solv3d (Constraint + GPU SDF)", fill=(56, 189, 248), font=f_h2)
draw.text((690, 170), "Native Apple M4 Metal | 834 KB | Zero dependencies", fill=(125, 211, 252), font=f_small)

right_steps = [
    ("1. LLM declares relations & intent", "rest_on(table.top), attach(body.side('+X')), solve()"),
    ("2. Solver + Rattle-style ensures{} gate", "Auto-fits volume/height; checks stability & wall mm"),
    ("3. 6-View GPU Diagnostic Sheet (24-88ms)", "Beauty + 3 Ortho + COM + Section + 45° Overhang"),
    ("4. Parallel Variants Grid (~134ms)", "Compare 4-9 design options in 1 LLM turn"),
    ("5. GPU Watertight GLB / STL + 360° MP4", "30-135ms Surface Nets export; 100% closed solids"),
]
y = 212
for title, desc in right_steps:
    draw.rounded_rectangle([690, y, 1206, y + 66], radius=8, fill=(20, 42, 58), outline=(56, 160, 215), width=1)
    draw.text((708, y + 10), title, fill=(235, 248, 255), font=f_box)
    draw.text((708, y + 36), desc, fill=(148, 206, 232), font=f_small)
    y += 80

img.save(OUT)
print(f"Saved: {OUT}")
