#!/usr/bin/env python3
"""
Build the 1920x1080 30fps Launch Demo Reel for solv3d (`docs/media/solv3d_launch_reel.mp4`).
Combines:
  1. Hook intro typography
  2. Animated same-machine Apple M4 benchmark bars (solv3d vs Blender 5.3.1)
  3. Constraint-First DSL + live typing terminal with real contract PASS output
  4. 2x2 simultaneous 360-degree Metal GPU PBR turntable showcase
  5. 6-View AI Agent Diagnostic Contact Sheets (24-63ms)
  6. Physical AI 32-Asset Dataset Catalog + REAL MuJoCo 4.2.0 16-asset drop-test video
  7. Clean outro card
"""
import math
import os
import subprocess
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
IMG_DIR = os.path.join(ROOT, "docs", "images")
MED_DIR = os.path.join(ROOT, "docs", "media")
OUT_MP4 = os.path.join(MED_DIR, "solv3d_launch_reel.mp4")
FFMPEG = "/opt/homebrew/bin/ffmpeg"

W, H, FPS = 1920, 1080, 30
BG = (10, 14, 23)
CARD = (18, 24, 38)
BORDER = (44, 56, 78)
WHITE = (244, 248, 255)
MUTED = (146, 164, 194)
CYAN = (56, 189, 248)
GREEN = (52, 211, 153)
AMBER = (251, 146, 60)
RED = (248, 113, 113)
PURPLE = (167, 139, 250)


def load_font(size, bold=False, mono=False):
    if mono:
        cands = [
            "/System/Library/Fonts/Menlo.ttc",
            "/System/Library/Fonts/SFNSMono.ttf",
            "/System/Library/Fonts/Monaco.ttf",
        ]
    elif bold:
        cands = [
            "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
            "/System/Library/Fonts/Helvetica.ttc",
        ]
    else:
        cands = [
            "/System/Library/Fonts/Supplemental/Arial.ttf",
            "/System/Library/Fonts/Helvetica.ttc",
        ]
    for p in cands:
        if os.path.exists(p):
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                pass
    return ImageFont.load_default()


F_HERO = load_font(112, bold=True)
F_H1 = load_font(56, bold=True)
F_H2 = load_font(36, bold=True)
F_SUB = load_font(28)
F_BODY = load_font(24, bold=True)
F_SMALL = load_font(20)
F_TAG = load_font(22, bold=True)
F_MONO = load_font(21, mono=True)
F_MONO_SM = load_font(19, mono=True)


def ease_out(t):
    t = max(0.0, min(1.0, t))
    return 1.0 - (1.0 - t) ** 3


def blend_col(c1, c2, a):
    a = max(0.0, min(1.0, a))
    return tuple(int(c1[i] * (1 - a) + c2[i] * a) for i in range(3))


def draw_centered(draw, text, y, font, fill):
    bbox = draw.textbbox((0, 0), text, font=font)
    tw = bbox[2] - bbox[0]
    draw.text(((W - tw) // 2, y), text, fill=fill, font=font)


def load_video_frames(path, target_w, target_h):
    """Decode MP4 into list of PIL Images with aspect-preserving center crop."""
    cmd = [
        FFMPEG, "-nostdin", "-loglevel", "error", "-i", path,
        "-vf", f"scale={target_w}:{target_h}:force_original_aspect_ratio=increase:flags=lanczos,crop={target_w}:{target_h}",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1",
    ]
    raw = subprocess.check_output(cmd)
    frame_bytes = target_w * target_h * 3
    n = len(raw) // frame_bytes
    frames = []
    for i in range(n):
        chunk = raw[i * frame_bytes : (i + 1) * frame_bytes]
        frames.append(Image.frombytes("RGB", (target_w, target_h), chunk))
    return frames


def fit_image(path, max_w, max_h):
    im = Image.open(path).convert("RGB")
    scale = min(max_w / im.width, max_h / im.height)
    nw, nh = max(1, int(round(im.width * scale))), max(1, int(round(im.height * scale)))
    return im.resize((nw, nh), Image.Resampling.LANCZOS)


def draw_badge(draw, x, y, text, accent, alpha=1.0):
    bbox = draw.textbbox((0, 0), text, font=F_TAG)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    pad_x, pad_y = 20, 10
    bg = blend_col(BG, (accent[0] // 5, accent[1] // 5, accent[2] // 5), alpha)
    out = blend_col(BG, accent, alpha)
    fg = blend_col(BG, accent, alpha)
    draw.rounded_rectangle([x, y, x + tw + pad_x * 2, y + th + pad_y * 2], radius=10, fill=bg, outline=out, width=2)
    draw.text((x + pad_x, y + pad_y - 2), text, fill=fg, font=F_TAG)
    return tw + pad_x * 2


def draw_progress_bar(draw, frac):
    draw.rectangle([0, H - 6, W, H], fill=(24, 32, 48))
    draw.rectangle([0, H - 6, int(W * frac), H], fill=CYAN)


def main():
    print("Preloading video clips & static renders...")
    v_turbine = load_video_frames(os.path.join(MED_DIR, "jet_turbine_orbit.mp4"), 840, 440)
    v_factory = load_video_frames(os.path.join(MED_DIR, "gigafactory_orbit.mp4"), 840, 440)
    v_city = load_video_frames(os.path.join(MED_DIR, "megacity_orbit.mp4"), 840, 440)
    v_gripper = load_video_frames(os.path.join(MED_DIR, "robot_gripper_orbit.mp4"), 840, 440)
    v_mujoco = load_video_frames(os.path.join(MED_DIR, "mujoco_drop_demo.mp4"), 1500, 844)

    im_sheet_grip = fit_image(os.path.join(IMG_DIR, "jet_turbine_sheet.png"), 1600, 780)
    im_sheet_mug = fit_image(os.path.join(IMG_DIR, "gigafactory_sheet.png"), 1600, 780)
    im_cat_mugs = fit_image(os.path.join(IMG_DIR, "dataset_mugs_catalog.png"), 860, 720)
    im_cat_bots = fit_image(os.path.join(IMG_DIR, "dataset_bottles_catalog.png"), 860, 720)

    # Scene durations in frames (30 fps) -> total 35.5s = 1065 frames
    S1 = 105   # 3.5s Hook
    S2 = 210   # 7.0s Benchmark Showdown
    S3 = 180   # 6.0s Constraint DSL + Terminal
    S4 = 165   # 5.5s 2x2 360-deg Metal GPU Showcase
    S5 = 120   # 4.0s 6-View Diagnostic Sheet (24-63ms)
    S6A = 65   # 2.2s Dataset Catalog (32 assets in 1.28s)
    S6B = 135  # 4.5s Real MuJoCo 4.2 16-asset drop video
    S7 = 90    # 3.0s Outro
    TOTAL = S1 + S2 + S3 + S4 + S5 + S6A + S6B + S7

    proc = subprocess.Popen(
        [
            FFMPEG, "-y", "-nostdin", "-loglevel", "error",
            "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS),
            "-i", "pipe:0",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "17", "-movflags", "+faststart",
            OUT_MP4,
        ],
        stdin=subprocess.PIPE,
    )

    g_frame = 0

    def emit(img):
        nonlocal g_frame
        d = ImageDraw.Draw(img)
        draw_progress_bar(d, g_frame / max(TOTAL - 1, 1))
        proc.stdin.write(img.tobytes())
        g_frame += 1

    # ------------------------------------------------------------------
    # SCENE 1: HOOK INTRO
    # ------------------------------------------------------------------
    for f in range(S1):
        img = Image.new("RGB", (W, H), BG)
        draw = ImageDraw.Draw(img)
        t = f / FPS
        fade_out = 1.0 - max(0.0, (f - (S1 - 12)) / 12.0)

        a0 = ease_out(t / 0.45) * fade_out
        a1 = ease_out((t - 0.25) / 0.55) * fade_out
        a2 = ease_out((t - 0.70) / 0.55) * fade_out
        a3 = ease_out((t - 1.15) / 0.50) * fade_out

        # Clean top horizontal accent hairline
        draw.rectangle([W // 2 - 220, 224, W // 2 + 220, 227], fill=blend_col(BG, CYAN, a0))

        draw_centered(draw, "OPEN-SOURCE  ·  APPLE SILICON METAL NATIVE  ·  926 KB", 260, F_TAG, blend_col(BG, CYAN, a0))
        y_hero = int(345 + (1 - ease_out((t - 0.25) / 0.55)) * 28)
        draw_centered(draw, "Meet solv3d.", y_hero, F_HERO, blend_col(BG, WHITE, a1))
        draw_centered(draw, "A GPU-native 3D modeling & physics-verified data engine for AI agents.", 510, F_H2, blend_col(BG, MUTED, a2))

        pills = [("Zero Dependencies", CYAN), ("Constraint-First DSL", GREEN), ("Rattle-Style ensures{}", AMBER), ("MuJoCo / URDF Ready", PURPLE)]
        total_pw = 0
        widths = []
        for txt, _ in pills:
            bb = draw.textbbox((0, 0), txt, font=F_TAG)
            w = bb[2] - bb[0] + 40
            widths.append(w)
            total_pw += w + 18
        total_pw -= 18
        px = (W - total_pw) // 2
        for (txt, col), w in zip(pills, widths):
            draw_badge(draw, px, 640, txt, col, alpha=a3)
            px += w + 18
        emit(img)

    # ------------------------------------------------------------------
    # SCENE 2: SAME-MACHINE APPLE M4 BENCHMARK SHOWDOWN
    # ------------------------------------------------------------------
    for f in range(S2):
        img = Image.new("RGB", (W, H), BG)
        draw = ImageDraw.Draw(img)
        t = f / FPS
        fade_in = ease_out(f / 10.0)
        fade_out = 1.0 - max(0.0, (f - (S2 - 12)) / 12.0)
        al = fade_in * fade_out

        draw.text((100, 66), "Same-Machine Head-to-Head on Apple M4", fill=blend_col(BG, WHITE, al), font=F_H1)
        draw.text((100, 136), "Identical L-Bracket (25mm pipe hole + 4 M6 holes)  ·  Cold Start to File on Disk  ·  Median of 3 runs", fill=blend_col(BG, MUTED, al), font=F_SUB)

        p1 = ease_out((t - 0.35) / 1.35)
        p2 = ease_out((t - 2.20) / 1.45)

        def draw_bar_section(title, y0, items, prog, badge_text, badge_delay):
            draw.text((100, y0), title, fill=blend_col(BG, CYAN, al), font=F_H2)
            x_bar = 540
            max_bw = 860
            max_v = max(v for _, v, _, _ in items)
            y = y0 + 64
            for name, val, col, sub in items:
                draw.text((100, y + 12), name, fill=blend_col(BG, WHITE, al), font=F_BODY)
                cur_v = val * prog
                bw = max(10, int((cur_v / max_v) * max_bw))
                draw.rounded_rectangle([x_bar, y, x_bar + bw, y + 50], radius=8, fill=blend_col(BG, col, al))
                draw.text((x_bar + bw + 20, y + 12), f"{cur_v:.1f} ms  {sub}", fill=blend_col(BG, WHITE, al), font=F_BODY)
                y += 74
            ba = ease_out((t - badge_delay) / 0.45) * fade_out
            if ba > 0.02:
                draw_badge(draw, 1450, y0 - 2, badge_text, GREEN, alpha=ba)

        draw_bar_section(
            "1. Modeling + Watertight GLB Export",
            220,
            [
                ("solv3d (Metal + Contracts)", 93.6, CYAN, "(+ physics & ensures{})"),
                ("Blender 5.3.1 (ARM64 Native)", 710.5, RED, "(no fillets / no contracts)"),
            ],
            p1,
            "7.6x FASTER",
            1.65,
        )

        draw_bar_section(
            "2. Visual Verification Render (Cold Start -> PNG)",
            540,
            [
                ("solv3d 6-View Sheet (1200x600)", 108.8, GREEN, "(6 views + Section + Overhang)"),
                ("solv3d Beauty PBR (1280x720)", 391.6, AMBER, "(4xMSAA + Soft Shadows)"),
                ("Blender Cycles (1280x720 16spp)", 2058.5, RED, "(single view only)"),
            ],
            p2,
            "18.9x FASTER",
            3.6,
        )

        draw.text((100, H - 72), "Script size: solv3d 409 tokens vs Blender bpy 1,185 tokens (2.9x shorter)  ·  Bob requires Docker+QEMU on macOS", fill=blend_col(BG, MUTED, al), font=F_SMALL)
        emit(img)

    # ------------------------------------------------------------------
    # SCENE 3: CONSTRAINT-FIRST DSL + LIVE TYPING TERMINAL
    # ------------------------------------------------------------------
    code_lines = [
        ("param cup_r = 42mm in [34mm, 58mm]", CYAN),
        ("param cup_h = 98mm in [72mm, 130mm]", CYAN),
        ("", WHITE),
        ("table = box(360mm, 280mm, 18mm) | z0(-18mm)", WHITE),
        ("_body = cyl(r=cup_r, h=cup_h, round=4mm)", WHITE),
        ("      | rest_on(table.top)           # auto-snap!", GREEN),
        ("_handle = torus(R=26mm, r=6.5mm) | rot(90,0,0)", WHITE),
        ("        | attach(_body.side('+X'), overlap=10mm)", GREEN),
        ("", WHITE),
        ("mug = _body | smooth_add(_handle, k=6mm)", WHITE),
        ("    | mat('ceramic')", WHITE),
        ("", WHITE),
        ("solve(cup_r, cup_h) {", AMBER),
        ("  volume(mug) == 175ml", WHITE),
        ("  stands_upright(mug)", WHITE),
        ("}", AMBER),
        ("", WHITE),
        ("ensures {", PURPLE),
        ("  watertight(mug)  ·  stands_upright(mug)", WHITE),
        ("  no_intersection(mug, table)", WHITE),
        ("  min_wall(mug) >= 3.5mm", WHITE),
        ("}", PURPLE),
    ]
    term_cmd_1 = "$ solv3d render --sheet mug_sheet.png --export mug.glb \\"
    term_cmd_2 = "    examples/mug.s3d"
    term_cmd = term_cmd_1 + "\n" + term_cmd_2
    term_out = [
        ("solv3d ok | contracts=PASS", GREEN),
        ("  solve: {cup_r: 39.3mm, cup_h: 105.5mm} (converged)", AMBER),
        ("  - mug: WT=ok comp=1 vol=191ml upright=true margin=29.8mm", WHITE),
        ("  [PASS] watertight(mug)", GREEN),
        ("  [PASS] stands_upright(mug) (support_margin=29.8mm)", GREEN),
        ("  [PASS] no_intersection(mug, table) (gap=0.0mm)", GREEN),
        ("  [PASS] min_wall(mug) >= 3.5mm (actual=6.04mm)", GREEN),
        ("  rendered: mug.png (1280x720, 188.0 ms on Apple M4)", CYAN),
        ("  6-view sheet: mug_sheet.png (24.5 ms on Apple M4)", CYAN),
        ("  exported: mug.glb (46,828 tris, 31.4 ms)", PURPLE),
    ]

    for f in range(S3):
        img = Image.new("RGB", (W, H), BG)
        draw = ImageDraw.Draw(img)
        t = f / FPS
        al = ease_out(f / 10.0) * (1.0 - max(0.0, (f - (S3 - 12)) / 12.0))

        draw.text((88, 56), "No Coordinate Guessing. Declare Intent & Contracts.", fill=blend_col(BG, WHITE, al), font=F_H1)
        draw.text((88, 124), "Constraint-First placement + auto-optimization solve() + Rattle-inspired ensures{} gate", fill=blend_col(BG, MUTED, al), font=F_SUB)

        # Left card: DSL code
        draw.rounded_rectangle([88, 194, 924, 984], radius=16, fill=CARD, outline=BORDER, width=2)
        draw.text((116, 214), "examples/mug.s3d", fill=blend_col(BG, CYAN, al), font=F_TAG)
        cy = 264
        for txt, col in code_lines:
            draw.text((116, cy), txt, fill=blend_col(BG, col, al), font=F_MONO_SM)
            cy += 31

        # Right card: Live terminal
        draw.rounded_rectangle([964, 194, 1832, 984], radius=16, fill=(11, 15, 22), outline=CYAN, width=2)
        # Window dots
        for di, dc in enumerate([(248, 113, 113), (251, 191, 36), (52, 211, 153)]):
            draw.ellipse([992 + di * 24, 218, 1006 + di * 24, 232], fill=blend_col(BG, dc, al))
        draw.text((1076, 214), "Terminal — Apple M4 Native", fill=blend_col(BG, MUTED, al), font=F_SMALL)

        # Typing animation (0.0 -> 1.6s)
        typed_n = min(len(term_cmd), int(t * 50))
        cur_str = term_cmd[:typed_n] + ("_" if (f // 8) % 2 == 0 and typed_n < len(term_cmd) else "")
        cmd_lines = cur_str.split("\n")
        draw.text((992, 270), cmd_lines[0], fill=blend_col(BG, WHITE, al), font=F_MONO)
        if len(cmd_lines) > 1:
            draw.text((992, 302), cmd_lines[1], fill=blend_col(BG, WHITE, al), font=F_MONO)

        # Reveal real output lines sequentially starting at t=1.8s
        ty = 365
        for li, (line, col) in enumerate(term_out):
            if t >= 1.85 + li * 0.16:
                draw.text((992, ty), line, fill=blend_col(BG, col, al), font=F_MONO_SM)
            ty += 42

        if t >= 3.8:
            draw_badge(draw, 992, 860, "ALL CONTRACTS VERIFIED · ZERO GUESSWORK", GREEN, alpha=ease_out((t - 3.8) / 0.4) * al)
        emit(img)

    # ------------------------------------------------------------------
    # SCENE 4: 2x2 SIMULTANEOUS 360-DEG MEGA-SCALE METAL GPU SHOWCASE
    # ------------------------------------------------------------------
    quad_meta = [
        (v_turbine, 96, 156, "Turbofan Jet Engine Cutaway · 180+ Features · 6-View in 258ms"),
        (v_factory, 984, 156, "Autonomous Robot Gigafactory · 6 Arms + AMRs + Racks · O(1) GPU"),
        (v_city, 96, 616, "Procedural Megacity Skyline · 70+ Towers · 1280x720 in 968ms"),
        (v_gripper, 984, 616, "Physical AI 2-Finger Gripper · 128K tris GLB in 87ms"),
    ]
    for f in range(S4):
        img = Image.new("RGB", (W, H), BG)
        draw = ImageDraw.Draw(img)
        al = ease_out(f / 10.0) * (1.0 - max(0.0, (f - (S4 - 12)) / 12.0))
        draw.text((96, 44), "Mega-Scale Assemblies · Rendered From Code in Milliseconds", fill=blend_col(BG, WHITE, al), font=F_H1)
        draw.text((96, 110), "O(1) GPU Radial & Domain Arrays  ·  Zero Shader Recompile  ·  GGX PBR + Soft Shadows + Reflections", fill=blend_col(BG, MUTED, al), font=F_SMALL)

        for frames_list, x, y, lbl in quad_meta:
            fi = int(f * 0.65) % len(frames_list)
            fr = frames_list[fi]
            img.paste(fr, (x, y))
            draw.rounded_rectangle([x, y, x + 840, y + 440], radius=10, outline=BORDER, width=2)
            draw.rounded_rectangle([x + 12, y + 388, x + 760, y + 428], radius=6, fill=(10, 14, 23))
            draw.text((x + 24, y + 396), lbl, fill=blend_col(BG, WHITE, al), font=F_SMALL)
        emit(img)

    # ------------------------------------------------------------------
    # SCENE 5: 6-VIEW AI AGENT DIAGNOSTIC CONTACT SHEETS
    # ------------------------------------------------------------------
    for f in range(S5):
        img = Image.new("RGB", (W, H), BG)
        draw = ImageDraw.Draw(img)
        al = ease_out(f / 10.0) * (1.0 - max(0.0, (f - (S5 - 12)) / 12.0))
        draw.text((96, 42), "Agent Vision: 6-View Blueprint & Section in One GPU Pass", fill=blend_col(BG, WHITE, al), font=F_H1)
        draw.text((96, 108), "Perspective · Front · Right · Top+CoM · Internal Cross-Section · 45° Overhang Heatmap", fill=blend_col(BG, MUTED, al), font=F_SMALL)

        sheet = im_sheet_grip if f < S5 // 2 else im_sheet_mug
        sw, sh = sheet.size
        sx = (W - sw) // 2
        sy = 160 + (810 - sh) // 2
        img.paste(sheet, (sx, sy))
        draw.rounded_rectangle([sx - 2, sy - 2, sx + sw + 2, sy + sh + 2], radius=8, outline=CYAN, width=3)

        tag_txt = "jet_turbine.s3d — 258 ms on Apple M4 (internal shaft & combustor section)" if f < S5 // 2 else "gigafactory.s3d — 294 ms on Apple M4 (full factory floorplan + CoM)"
        draw_badge(draw, sx, sy + sh + 16, tag_txt, GREEN, alpha=al)
        emit(img)

    # ------------------------------------------------------------------
    # SCENE 6A: PHYSICAL AI 32-ASSET SYNTHETIC DATASET CATALOG
    # ------------------------------------------------------------------
    for f in range(S6A):
        img = Image.new("RGB", (W, H), BG)
        draw = ImageDraw.Draw(img)
        al = ease_out(f / 10.0) * (1.0 - max(0.0, (f - (S6A - 10)) / 10.0))
        draw.text((88, 42), "Physical AI Factory: 32 Sim-Ready Assets in 1.28 Seconds", fill=blend_col(BG, WHITE, al), font=F_H1)
        draw.text((88, 108), "GLB + Watertight STL + MuJoCo MJCF + URDF + Mass & Inertia  ·  8 defective candidates auto-rejected by ensures{}", fill=blend_col(BG, MUTED, al), font=F_SMALL)

        img.paste(im_cat_mugs, (88, 185))
        draw.rounded_rectangle([88, 185, 88 + im_cat_mugs.width, 185 + im_cat_mugs.height], radius=8, outline=AMBER, width=2)
        draw.text((88, 922), "16 Grasp Mugs · 861 ms (53.8 ms/asset) · 8 defects auto-rejected", fill=blend_col(BG, AMBER, al), font=F_BODY)

        rx = 972
        img.paste(im_cat_bots, (rx, 185))
        draw.rounded_rectangle([rx, 185, rx + im_cat_bots.width, 185 + im_cat_bots.height], radius=8, outline=CYAN, width=2)
        draw.text((rx, 922), "16 Grasp Bottles · 423 ms (26.5 ms/asset · 37/sec)", fill=blend_col(BG, CYAN, al), font=F_BODY)
        emit(img)

    # ------------------------------------------------------------------
    # SCENE 6B: REAL MUJOCO 4.2.0 16-ASSET DROP-TEST VIDEO
    # ------------------------------------------------------------------
    for f in range(S6B):
        img = Image.new("RGB", (W, H), BG)
        draw = ImageDraw.Draw(img)
        al = ease_out(f / 8.0) * (1.0 - max(0.0, (f - (S6B - 12)) / 12.0))
        draw.text((88, 38), "Verified Live in MuJoCo 4.2.0 Physics Engine", fill=blend_col(BG, WHITE, al), font=F_H1)
        draw.text((88, 104), "16 solv3d-generated MJCF assets dropped under g = -9.81 m/s²  ·  Zero NaNs  ·  Zero Tipping", fill=blend_col(BG, MUTED, al), font=F_SMALL)

        mi = min(len(v_mujoco) - 1, int(f * len(v_mujoco) / S6B))
        mfr = v_mujoco[mi]
        mx = (W - mfr.width) // 2
        my = 165
        img.paste(mfr, (mx, my))
        draw.rounded_rectangle([mx - 2, my - 2, mx + mfr.width + 2, my + mfr.height + 2], radius=10, outline=GREEN, width=3)

        if f >= 42:
            draw_badge(draw, mx + 24, my + 24, "16 / 16 (100%) UPRIGHT  ·  MAX TILT 0.051°", GREEN, alpha=ease_out((f - 42) / 14.0) * al)
        else:
            draw_badge(draw, mx + 24, my + 24, "LIVE GRAVITY DROP TEST (g = -9.81 m/s²)", AMBER, alpha=al)
        emit(img)

    # ------------------------------------------------------------------
    # SCENE 7: OUTRO
    # ------------------------------------------------------------------
    for f in range(S7):
        img = Image.new("RGB", (W, H), BG)
        draw = ImageDraw.Draw(img)
        al = ease_out(f / 14.0)
        draw.rectangle([W // 2 - 220, 272, W // 2 + 220, 275], fill=blend_col(BG, CYAN, al))
        draw_centered(draw, "solv3d", 310, F_HERO, blend_col(BG, WHITE, al))
        draw_centered(draw, "Constraint-First.  GPU-Native.  Physics-Verified.", 468, F_H2, blend_col(BG, CYAN, al))
        draw_centered(draw, "926 KB Native Binary  ·  Zero Dependencies  ·  CLI + MCP + Live Studio  ·  MIT", 560, F_SUB, blend_col(BG, MUTED, al))
        url_txt = "github.com/IsseiKuwatani/solv3d"
        ub = draw.textbbox((0, 0), url_txt, font=F_TAG)
        uw = (ub[2] - ub[0]) + 40
        draw_badge(draw, (W - uw) // 2, 660, url_txt, GREEN, alpha=al)
        emit(img)

    proc.stdin.close()
    proc.wait()
    assert proc.returncode == 0
    print(f"Launch reel rendered successfully: {OUT_MP4} ({TOTAL} frames, {TOTAL/FPS:.1f}s)")


if __name__ == "__main__":
    main()
