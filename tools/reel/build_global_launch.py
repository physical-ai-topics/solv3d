#!/usr/bin/env python3
"""
Build the dark-mode, 100% English global launch video for X / Hacker News / GitHub:
  docs/media/solv3d_global_launch.mp4 (1920x1080, 30fps, ~34s)

Scenes:
  1. High-speed Typewriter Progressive Build (0.0s - 9.0s):
     Streams robot_gripper.s3d line-by-line on the left while real Metal GPU
     stages snap into existence on the right with measured ms badges + 6-view ensures{} pass.
  2. 1.0x Real-Time 4-Way Split-Screen Race (9.0s - 21.5s):
     Exact same 180-part Turbofan Jet Engine (1280x720, cold start on Apple M4):
       Q1: solv3d (Metal GPU SDF)          -> 1.38s 6-view / 1.83s PBR -> spins 360° while others wait
       Q2: Blender 5.3.1 EEVEE GPU         -> 4.02s (single view)
       Q3: Blender 5.3.1 Cycles CPU        -> 10.74s (single view)
       Q4: Blender 5.3.1 Cycles Metal GPU  -> 243.3s (~4 min, still compiling Metal kernels at 12s)
  3. 1,024-Part O(1) Scaling (101.2x) + Practical Industrial Hardware (21.5s - 27.0s):
     No toy buildings — Autonomous Robot Smart Factory + LiDAR/Stereo Sensor Mount + 1024-part array.
  4. Live MuJoCo 4.2.0 Drop Test (16/16 upright, 0.051° tilt) + Dark Global CTA (27.0s - 34.0s).
"""
import json
import math
import subprocess
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

ROOT = Path("/Users/isseikuwatani/.t3/projects/solv3d")
OUT_MP4 = ROOT / "docs/media/solv3d_global_launch.mp4"
FFMPEG = "/opt/homebrew/bin/ffmpeg"

W, H, FPS = 1920, 1080, 30

# Dark high-contrast global engineering palette
BG       = (6, 9, 17)
PANEL    = (12, 18, 32)
PANEL2   = (17, 25, 43)
BORDER   = (34, 48, 74)
BORDER_HI= (54, 78, 116)
TEXT     = (244, 248, 255)
MUTED    = (142, 160, 190)
DIM      = (92, 108, 138)
CYAN     = (0, 229, 255)
BLUE     = (59, 130, 246)
GREEN    = (16, 185, 129)
AMBER    = (245, 158, 11)
ORANGE   = (251, 146, 60)
RED      = (239, 68, 68)
PURPLE   = (167, 139, 250)

FONT_CACHE = {}

def f_sans(size, bold=False):
    key = ("sans", size, bold)
    if key not in FONT_CACHE:
        path = "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf"
        FONT_CACHE[key] = ImageFont.truetype(path, size)
    return FONT_CACHE[key]

def f_black(size):
    key = ("black", size)
    if key not in FONT_CACHE:
        FONT_CACHE[key] = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Black.ttf", size)
    return FONT_CACHE[key]

def f_mono(size, bold=False):
    key = ("mono", size, bold)
    if key not in FONT_CACHE:
        path = "/System/Library/Fonts/Menlo.ttc"
        FONT_CACHE[key] = ImageFont.truetype(path, size, index=1 if bold else 0)
    return FONT_CACHE[key]

def fit_cover(im, tw, th):
    iw, ih = im.size
    s = max(tw / iw, th / ih)
    nw, nh = int(round(iw * s)), int(round(ih * s))
    r = im.resize((nw, nh), Image.Resampling.LANCZOS)
    x0 = (nw - tw) // 2
    y0 = (nh - th) // 2
    return r.crop((x0, y0, x0 + tw, y0 + th))

def fit_contain(im, tw, th, bg=PANEL):
    iw, ih = im.size
    s = min(tw / iw, th / ih)
    nw, nh = int(round(iw * s)), int(round(ih * s))
    r = im.resize((nw, nh), Image.Resampling.LANCZOS)
    out = Image.new("RGB", (tw, th), bg)
    out.paste(r, ((tw - nw) // 2, (th - nh) // 2))
    return out

def load_video_frames(path, tw, th, max_frames=240):
    cmd = [
        FFMPEG, "-nostdin", "-loglevel", "error", "-i", str(path),
        "-vf", f"scale={tw}:{th}:force_original_aspect_ratio=increase,crop={tw}:{th}",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-"
    ]
    raw = subprocess.run(cmd, check=True, stdout=subprocess.PIPE).stdout
    fsz = tw * th * 3
    n = min(max_frames, len(raw) // fsz)
    return [Image.frombytes("RGB", (tw, th), raw[i*fsz:(i+1)*fsz]) for i in range(n)]

def ease_out(t):
    t = max(0.0, min(1.0, t))
    return 1.0 - (1.0 - t) ** 3

def draw_pill(d, x, y, text, bg_col, fg_col=BG, font=None, px=14, py=6, radius=6):
    font = font or f_mono(15, bold=True)
    bb = d.textbbox((0, 0), text, font=font)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    d.rounded_rectangle([x, y, x + tw + px * 2, y + th + py * 2], radius=radius, fill=bg_col)
    d.text((x + px - bb[0], y + py - bb[1]), text, fill=fg_col, font=font)
    return x + tw + px * 2

def draw_top_header(d, tag, title, right_badge=None, right_col=CYAN):
    d.rectangle([0, 0, W, 86], fill=(9, 14, 26))
    d.line([(0, 86), (W, 86)], fill=BORDER, width=2)
    # solv3d wordmark
    d.text((48, 22), "solv", fill=TEXT, font=f_black(34))
    d.text((129, 22), "3d", fill=CYAN, font=f_black(34))
    d.line([(194, 20), (194, 66)], fill=BORDER_HI, width=2)
    draw_pill(d, 214, 27, tag, (14, 34, 58), CYAN, f_mono(15, bold=True), px=12, py=6)
    d.text((430 if len(tag) < 16 else 475, 29), title, fill=TEXT, font=f_sans(24, bold=True))
    if right_badge:
        bb = d.textbbox((0, 0), right_badge, font=f_mono(24, bold=True))
        rw = bb[2] - bb[0]
        d.rounded_rectangle([W - rw - 88, 19, W - 48, 67], radius=8, fill=(14, 26, 44), outline=right_col, width=2)
        d.text((W - rw - 68, 28), right_badge, fill=right_col, font=f_mono(24, bold=True))

def draw_syntax_line(d, x, y, line, font):
    """Simple, crisp syntax highlighter for .s3d code."""
    s = line
    if s.strip().startswith("//"):
        d.text((x, y), s, fill=(94, 114, 145), font=font)
        return
    # Tokenize by spaces preserving indentation
    cx = x
    i = 0
    keywords = {"param", "in", "ensures", "solve", "studio", "camera"}
    ops = {"cyl", "box", "cut", "at", "z0", "radial", "center_on", "attach", "rot", "mirror", "mat", "watertight", "stands_upright", "side"}
    while i < len(s):
        ch = s[i]
        if ch == '"':
            j = s.find('"', i + 1)
            j = len(s) if j == -1 else j + 1
            tok = s[i:j]
            col = GREEN
            i = j
        elif ch.isalpha() or ch == "_":
            j = i
            while j < len(s) and (s[j].isalnum() or s[j] == "_"):
                j += 1
            tok = s[i:j]
            if tok in keywords:
                col = PURPLE
            elif tok in ops:
                col = CYAN
            else:
                col = TEXT
            i = j
        elif ch.isdigit():
            j = i
            while j < len(s) and (s[j].isdigit() or s[j] in ".mmdeg"):
                j += 1
            tok = s[i:j]
            col = AMBER
            i = j
        elif ch in "|={}()[]":
            tok = ch
            col = (120, 175, 255)
            i += 1
        else:
            tok = ch
            col = MUTED
            i += 1
        d.text((cx, y), tok, fill=col, font=font)
        cx += d.textlength(tok, font=font)

def main():
    print("Loading verified assets...")
    # 6-DOF Robot Arm fine-grained 19-step internal-to-assembly micro-stages (industrial palette)
    mdir = ROOT / "out/arm_micro"
    mtim = json.loads((mdir / "timings.json").read_text())
    micro_imgs = [fit_cover(Image.open(s["png"]).convert("RGB"), 916, 740) for s in mtim["stages"]]
    micro_ms = [s["wall_ms"] for s in mtim["stages"]]
    micro_labels = [s["label"] for s in mtim["stages"]]
    arm_sheet = fit_contain(Image.open(ROOT / "docs/images/robot_arm_6dof_sheet.png").convert("RGB"), 520, 346, bg=(10, 15, 26))
    arm_sheet_card = fit_contain(Image.open(ROOT / "docs/images/robot_arm_6dof_sheet.png").convert("RGB"), 756, 384, bg=(10, 15, 26))

    # 4-way race assets (exact same 180-part turbine)
    rdir = ROOT / "out/race_stages"
    fdir = ROOT / "out/fair_bench"
    Q_W, Q_H = 904, 412
    t_stages = [fit_cover(Image.open(rdir / f"stage{i}.png").convert("RGB"), Q_W, Q_H) for i in range(1, 7)]
    t_sheet = fit_contain(Image.open(fdir / "fair_s3d_sheet.png").convert("RGB"), Q_W, Q_H, bg=(8, 13, 24))
    t_pbr = fit_cover(Image.open(fdir / "fair_s3d_spp2.png").convert("RGB"), Q_W, Q_H)
    b_eevee = fit_cover(Image.open(fdir / "fair_blender_eevee.png").convert("RGB"), Q_W, Q_H)
    b_cycles = fit_cover(Image.open(fdir / "fair_blender_cycles_cpu.png").convert("RGB"), Q_W, Q_H)
    scale_1024 = fit_cover(Image.open(fdir / "scale_s3d_1024.png").convert("RGB"), 260, 160)

    # Live orbit, ATC motion & MuJoCo articulated grasp clips (ZERO megacity!)
    v_turbine_q = load_video_frames(ROOT / "docs/media/jet_turbine_orbit.mp4", Q_W, Q_H, max_frames=90)
    v_factory = load_video_frames(ROOT / "docs/media/gigafactory_orbit.mp4", 756, 384, max_frames=90)
    v_sensor = load_video_frames(ROOT / "docs/media/sensor_mount_orbit.mp4", 756, 384, max_frames=90)
    v_atc = load_video_frames(ROOT / "docs/media/atc_changer_motion.mp4", 904, 620, max_frames=120)
    v_grasp = load_video_frames(ROOT / "docs/media/mujoco_gripper_grasp.mp4", 904, 620, max_frames=180)

    bench = json.loads((ROOT / "bench/fair_and_scaling.json").read_text())

    # Open ffmpeg writer
    cmd = [
        FFMPEG, "-y", "-nostdin", "-loglevel", "error",
        "-f", "rawvideo", "-vcodec", "rawvideo", "-pix_fmt", "rgb24",
        "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "18",
        "-preset", "medium", "-movflags", "+faststart",
        str(OUT_MP4),
    ]
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE)

    def write_frame(im):
        proc.stdin.write(im.tobytes())

    def crossfade(a, b, n=8):
        for k in range(n):
            write_frame(Image.blend(a, b, ease_out((k + 1) / (n + 1))))

    # =========================================================================
    # SCENE 1 (0.0s - 9.5s, 285 frames): 6-DOF ROBOT ARM BUILT FROM INTERNAL PARTS
    # Every internal sub-assembly (copper coils, brass harmonic gears, bearings, truss pockets)
    # + live kinematic arm sweep snaps live on Apple Silicon Metal GPU!
    # =========================================================================
    MICRO_EVENTS = [
        # (start_f, done_f, stage_idx, line_idx, text_to_type, mode)
        (0,   10,  0,  4, 'base_plate = cyl(r=92mm,h=18mm) | cut(bolts | radial(8)) | mat("dark_metal")', "append"),
        (10,  22,  1,  5, 'base_housing = base_plate | add(turret_ring | cut(cutaway_bay))', "append"),
        (22,  34,  2,  7, 'base_stator = box(11,8,24) | at(43mm,0,38mm) | radial(18) | mat("copper")', "append_gap"),
        (34,  46,  3,  8, 'base_gear = flex_ring | add(tooth | radial(36)) | mat("brass")', "append"),
        (46,  58,  4,  9, 'base_bearings = sphere(r=4.2mm) | at(46mm,0,68mm) | radial(20) | mat("steel")', "append"),
        (58,  71,  5, 11, 'shoulder = turret_cap | add(yoke_l) | add(yoke_r) | add(drum | cut(bay)) | mat("titanium")', "append_gap"),
        (71,  84,  6, 12, 'sh_internals = (coils | radial(14) | mat("copper")) + (gear | radial(24) | mat("brass"))', "append"),
        (84,  97,  7, 14, 'lower_link = box(44,56,210mm,round=5mm) | rot(0,shoulder_deg,0) | mat("dark_metal")', "append_gap"),
        (97, 110,  8, 15, '           | cut(truss_pockets) | add(steel_drive_rod | mat("aluminum"))', "append"),
        (110, 123, 9, 17, 'elbow = (harmonic_gear | radial(28) | mat("brass")) + (encoder_ring | mat("emissive"))', "append_gap"),
        (123, 136, 10, 18, 'forearm = cyl(r=23,h=185mm) | add(ribs | array((1,1,7))) | mat("aluminum")', "append"),
        (136, 149, 11, 20, 'wrist_body = collar | add(actuator_box) | add(rail) | mat("dark_metal")', "append_gap"),
        (149, 162, 12, 21, '_jaw = box(9,18,52mm) | cut(slot) | at(jaw_gap/2+4.5mm, 0, 86mm)', "append"),
        (162, 174, 13, 22, 'gripper = (_jaw | mirror("x") | mat("aluminum")) + (pads | mirror("x") | mat("rubber"))', "append"),
        # Live 6-DOF kinematic arm articulation!
        (174, 184, 14, 1, (-8,  80, 14), "kin"),
        (184, 194, 15, 1, (10,  66, 12), "kin"),
        (194, 204, 16, 1, (24,  86, 36), "kin"),
        (204, 214, 17, 1, ( 4, 102, 42), "kin"),
        (214, 224, 18, 1, (-22, 92, 24), "kin"),
        # Contracts gate
        (224, 246, 19, 24, 'ensures { watertight(base_housing); watertight(lower_link); watertight(forearm); upright }', "append_gap"),
    ]

    empty_vp = Image.new("RGB", (916, 740), (9, 14, 24))
    ed = ImageDraw.Draw(empty_vp)
    for gx in range(0, 916, 44):
        ed.line([(gx, 0), (gx, 740)], fill=(18, 28, 46), width=1)
    for gy in range(0, 740, 44):
        ed.line([(0, gy), (916, gy)], fill=(18, 28, 46), width=1)
    ed.text((295, 355), "SOLV3D LIVE METAL GPU STUDIO", fill=DIM, font=f_mono(17, bold=True))

    def make_typewriter_frame(f):
        im = Image.new("RGB", (W, H), BG)
        d = ImageDraw.Draw(im)
        draw_top_header(d, "LIVE METAL GPU", "Internal Stator Coils & Harmonic Gears -> Complete 6-DOF Robot Arm", "0 ms RECOMPILE", CYAN)

        # Left IDE panel
        lx, ly, lw, lh = 48, 114, 880, 914
        d.rounded_rectangle([lx, ly, lx + lw, ly + lh], radius=12, fill=PANEL, outline=BORDER, width=2)
        d.rounded_rectangle([lx, ly, lx + lw, ly + 44], radius=12, fill=(16, 24, 42))
        d.rectangle([lx, ly + 30, lx + lw, ly + 44], fill=(16, 24, 42))
        for idx_dot, dc in enumerate([(239, 68, 68), (245, 158, 11), (16, 185, 129)]):
            d.ellipse([lx + 18 + idx_dot * 22, ly + 15, lx + 30 + idx_dot * 22, ly + 27], fill=dc)
        d.text((lx + 96, ly + 13), "robot_arm_6dof.s3d  —  Live Internal Assembly (solv3d serve)", fill=MUTED, font=f_mono(15, bold=True))

        sh_v, el_v, gap_v = -22, 92, 24
        lines = [
            "// 6-DOF Industrial Robot Arm with Harmonic-Drive Internals",
            f"param shoulder_deg = {sh_v:+d}  |  elbow_deg = {el_v}  |  jaw_gap = {gap_v}mm",
            "kinematics: elbow = fk(shoulder_deg, 210mm); wrist = fk(elbow_deg, 185mm)",
            "",
        ]
        active_stage = -1
        active_line = 4
        is_param_mode = False
        flash_alpha = 0.0
        cursor_pos = None

        for s_f, e_f, stg, lidx, txt, mode in MICRO_EVENTS:
            if f >= e_f:
                active_stage = stg
                if f - e_f < 5:
                    flash_alpha = max(flash_alpha, 1.0 - (f - e_f) / 5.0)
                if mode == "append":
                    lines.append(txt)
                elif mode == "append_gap":
                    lines.append("")
                    lines.append(txt)
                elif mode == "kin":
                    sh_v, el_v, gap_v = txt
                    lines[1] = f"param shoulder_deg = {sh_v:+d}  |  elbow_deg = {el_v}  |  jaw_gap = {gap_v}mm"
                    if s_f <= f < e_f + 4:
                        active_line = 1
                        is_param_mode = True
            elif f >= s_f:
                prog = (f - s_f) / max(1, (e_f - s_f))
                if mode == "kin":
                    sh_v, el_v, gap_v = txt
                    lines[1] = f"param shoulder_deg = {sh_v:+d}  |  elbow_deg = {el_v}  |  jaw_gap = {gap_v}mm"
                    active_line = 1
                    is_param_mode = True
                    active_stage = stg
                    flash_alpha = 0.85
                    cursor_pos = (1, len(lines[1]))
                else:
                    if mode == "append_gap":
                        lines.append("")
                    k = max(1, int(len(txt) * prog))
                    lines.append(txt[:k])
                    active_line = len(lines) - 1
                    cursor_pos = (active_line, k)
                break
            else:
                break

        if f >= 246:
            active_line = len(lines) - 1
            is_param_mode = False

        code_font = f_mono(14, bold=False)
        cy = ly + 54
        for idx_ln, ln in enumerate(lines):
            if idx_ln == active_line:
                hl_col = (46, 36, 16) if is_param_mode else (14, 34, 54)
                bar_col = AMBER if is_param_mode else (GREEN if active_stage == 19 else CYAN)
                d.rectangle([lx + 4, cy - 3, lx + lw - 4, cy + 21], fill=hl_col)
                d.rectangle([lx + 4, cy - 3, lx + 8, cy + 21], fill=bar_col)
            d.text((lx + 14, cy), f"{idx_ln+1:2d}", fill=AMBER if (idx_ln == 1 and is_param_mode) else DIM, font=f_mono(13))
            draw_syntax_line(d, lx + 44, cy, ln, code_font)
            if cursor_pos and cursor_pos[0] == idx_ln and f < 248:
                cw = d.textlength(ln[:cursor_pos[1]], font=code_font)
                d.rectangle([lx + 45 + cw, cy + 1, lx + 54 + cw, cy + 18], fill=AMBER if is_param_mode else CYAN)
            cy += 24

        if is_param_mode:
            draw_pill(d, lx + 654, ly + 74, "LIVE 6-DOF FK", AMBER, BG, f_mono(13, bold=True), px=10, py=4)

        # Terminal output at bottom of IDE panel
        ty = ly + lh - 122
        d.line([(lx, ty), (lx + lw, ty)], fill=BORDER, width=2)
        d.text((lx + 20, ty + 14), "$ solv3d serve --live robot_arm_6dof.s3d", fill=MUTED, font=f_mono(15, bold=True))
        if active_stage < 0:
            d.text((lx + 20, ty + 46), "Streaming internal actuator geometry -> Apple M4 Metal GPU...", fill=CYAN, font=f_mono(15))
        elif active_stage < 19:
            ms_now = micro_ms[active_stage]
            lbl_now = micro_labels[active_stage]
            tcol = AMBER if active_stage >= 14 else CYAN
            d.text((lx + 20, ty + 46), f"[Part {active_stage+1:02d}/19] {lbl_now}", fill=tcol, font=f_mono(15, bold=True))
            d.text((lx + 20, ty + 76), f"Metal GPU update: {ms_now:.1f} ms  |  15 sub-assemblies  |  0 ms shader recompile", fill=GREEN, font=f_mono(14))
        else:
            d.text((lx + 20, ty + 44), "PASS  ensures { watertight(base, lower_link, forearm); stands_upright }", fill=GREEN, font=f_mono(15, bold=True))
            d.text((lx + 20, ty + 76), "6-view cross-section blueprint: 226.3 ms  |  GLB + STL + URDF + MJCF ready", fill=CYAN, font=f_mono(14))

        # Right Live GPU Viewport
        rx, ry, rw, rh = 956, 114, 916, 740
        if active_stage < 0:
            im.paste(empty_vp, (rx, ry))
        else:
            im.paste(micro_imgs[min(active_stage, 18)], (rx, ry))

        bcol = AMBER if is_param_mode else (GREEN if active_stage == 19 else (CYAN if flash_alpha > 0.15 else BORDER_HI))
        bw = 4 if (flash_alpha > 0.15 or is_param_mode or active_stage == 19) else 2
        d.rectangle([rx, ry, rx + rw, ry + rh], outline=bcol, width=bw)

        if active_stage >= 0:
            op_idx = min(active_stage, 18)
            ms_val = micro_ms[op_idx]
            if is_param_mode:
                draw_pill(d, rx + 20, ry + 20, f"LIVE KINEMATICS: sh={sh_v:+d}° el={el_v}° jaw={gap_v}mm", AMBER, BG, f_mono(15, bold=True))
            else:
                draw_pill(d, rx + 20, ry + 20, f"STEP {op_idx+1:02d}/19  ·  {ms_val:.0f} ms GPU  ·  {micro_labels[op_idx]}", (8, 16, 30), CYAN, f_mono(13, bold=True))
            if active_stage == 19:
                draw_pill(d, rx + 20, ry + 60, "✓ 4/4 CONTRACTS PASSED", GREEN, BG, f_mono(15, bold=True))
                pip_prog = ease_out((f - 246) / 14.0)
                if pip_prog > 0.05:
                    px = rx + rw - 540
                    py = ry + rh - 366 + int((1.0 - pip_prog) * 40)
                    im.paste(arm_sheet, (px, py))
                    d.rectangle([px, py, px + 520, py + 346], outline=GREEN, width=3)
                    draw_pill(d, px + 10, py + 10, "6-VIEW CROSS-SECTION BLUEPRINT (226 ms)", (8, 16, 30), GREEN, f_mono(13, bold=True), px=10, py=4)

        # Progress bar below viewport
        by = 876
        d.rounded_rectangle([rx, by, rx + rw, 1028], radius=12, fill=PANEL, outline=BORDER, width=2)
        d.text((rx + 24, by + 18), "INTERNAL ACTUATOR PARTS -> FULL 6-DOF INDUSTRIAL ARM (APPLE M4 METAL)", fill=CYAN, font=f_mono(14, bold=True))
        steps_txt = [
            ("1. Base+Bay", 1),
            ("2. Coils+Gear", 3),
            ("3. Shoulder", 6),
            ("4. Truss Arm", 8),
            ("5. Forearm", 10),
            ("6. Gripper", 13),
            ("7. Live FK", 14),
            ("8. ensures{}", 19),
        ]
        sx = rx + 24
        for idx_s, (st, thresh) in enumerate(steps_txt):
            done = active_stage >= thresh
            col_bg = GREEN if (idx_s == 7 and done) else (AMBER if (idx_s == 6 and is_param_mode) else (CYAN if done else (20, 30, 50)))
            col_fg = BG if done else DIM
            nx = draw_pill(d, sx, by + 56, st, col_bg, col_fg, f_mono(12, bold=True), px=8, py=6)
            sx = nx + 6
        d.text((rx + 24, by + 108), "18 copper stator coils, 36-tooth brass harmonic drives, bearings & links — compiled live on GPU.", fill=MUTED, font=f_sans(18))
        return im

    for f in range(285):
        write_frame(make_typewriter_frame(f))
    s1_end = make_typewriter_frame(284)

    # =========================================================================
    # SCENE 2 (9.0s - 21.5s, 375 frames): 1.0x REAL-TIME 4-WAY SPLIT-SCREEN RACE
    # =========================================================================
    T_SOLV_SHEET = bench["solv3d"]["sheet_6view"]["total_wall_s"]        # 1.378
    T_SOLV_PBR   = bench["solv3d"]["pbr_1280x720_spp2"]["total_wall_s"]  # 1.830
    T_EEVEE      = bench["blender_eevee_gpu"]["total_wall_s"]            # 4.024
    T_CYCLES_CPU = bench["blender_cycles_cpu"]["total_wall_s"]           # 10.743
    T_CYCLES_GPU = bench["blender_cycles_metal_gpu"]["total_wall_s"]     # 243.348

    def draw_quad_header(d, x, y, w, title, badge, badge_bg, badge_fg=BG):
        d.rectangle([x, y, x + w, y + 42], fill=(14, 21, 38))
        d.text((x + 14, y + 10), title, fill=TEXT, font=f_sans(19, bold=True))
        bb = d.textbbox((0, 0), badge, font=f_mono(15, bold=True))
        bw = bb[2] - bb[0] + 24
        draw_pill(d, x + w - bw - 10, y + 7, badge, badge_bg, badge_fg, f_mono(15, bold=True), px=12, py=5)

    def draw_waiting_box(d, x, y, w, h, accent, big_status, sub_status, prog, elapsed_s, detail_lines):
        d.rectangle([x, y, x + w, y + h], fill=(8, 13, 24))
        # Subtle grid
        for gx in range(x, x + w, 56):
            d.line([(gx, y), (gx, y + h)], fill=(15, 22, 38), width=1)
        for gy in range(y, y + h, 56):
            d.line([(x, gy), (x + w, gy)], fill=(15, 22, 38), width=1)

        # Spinner / pulsing dot
        cx, cy = x + 64, y + 92
        ang = elapsed_s * 6.0
        d.arc([cx - 24, cy - 24, cx + 24, cy + 24], start=int(math.degrees(ang)), end=int(math.degrees(ang)) + 250, fill=accent, width=4)
        d.text((x + 106, y + 66), big_status, fill=TEXT, font=f_sans(26, bold=True))
        d.text((x + 106, y + 102), sub_status, fill=accent, font=f_mono(17, bold=True))

        # Progress bar
        bx, by, bw, bh = x + 44, y + 162, w - 88, 22
        d.rounded_rectangle([bx, by, bx + bw, by + bh], radius=6, fill=(18, 28, 46), outline=BORDER, width=1)
        fw = max(12, int(bw * max(0.0, min(1.0, prog))))
        d.rounded_rectangle([bx, by, bx + fw, by + bh], radius=6, fill=accent)

        # Terminal detail log
        ly = y + 214
        for dl, dcol in detail_lines:
            d.text((x + 44, ly), dl, fill=dcol, font=f_mono(16))
            ly += 28

    def make_race_frame(f):
        t = min(12.2, f / float(FPS))
        im = Image.new("RGB", (W, H), BG)
        d = ImageDraw.Draw(im)
        draw_top_header(
            d,
            "1.0x REAL-TIME",
            "4-Way Split-Screen Race: Same 180-Part Turbofan (1280×720 · Cold Start on Apple M4)",
            f"CLOCK  {t:05.2f} s",
            CYAN if t < T_SOLV_PBR else GREEN,
        )

        # 4 Quadrant positions (each card is 904 x 454: 42px header + 412px content)
        quads = [
            (48, 108),   # Q1 Top-Left: solv3d
            (968, 108),  # Q2 Top-Right: Blender EEVEE GPU
            (48, 578),   # Q3 Bottom-Left: Blender Cycles CPU
            (968, 578),  # Q4 Bottom-Right: Blender Cycles Metal GPU
        ]

        # ---- Q1: solv3d (Metal GPU SDF) ----
        qx, qy = quads[0]
        vy = qy + 42
        if t < 1.15:
            si = min(5, int((t / 1.15) * 6))
            im.paste(t_stages[si], (qx, vy))
            draw_quad_header(d, qx, qy, Q_W, "1. solv3d (Apple Silicon Metal GPU)", f"BUILDING {t:.2f}s", CYAN, BG)
            draw_pill(d, qx + 16, vy + Q_H - 46, f"STAGE {si+1}/6  ·  180 PARTS  ·  0ms SHADER COMPILE", (8, 16, 30), CYAN, f_mono(14, bold=True))
        elif t < 2.20:
            im.paste(t_sheet if t < 1.83 else t_pbr, (qx, vy))
            tag = f"✓ 6-VIEW DONE {T_SOLV_SHEET:.2f}s" if t < 1.83 else f"✓ PBR DONE {T_SOLV_PBR:.2f}s"
            draw_quad_header(d, qx, qy, Q_W, "1. solv3d (Apple Silicon Metal GPU)", tag, GREEN, BG)
            draw_pill(d, qx + 16, vy + Q_H - 46, "2.9× FASTER THAN EEVEE  ·  6-VIEW + PBR + GLB READY", GREEN, BG, f_mono(14, bold=True))
        else:
            # Already finished -> live 360° GPU turntable spin while waiting for Blender!
            o_idx = int((t - 2.20) * 24) % len(v_turbine_q)
            im.paste(v_turbine_q[o_idx], (qx, vy))
            draw_quad_header(d, qx, qy, Q_W, "1. solv3d (Apple Silicon Metal GPU)", f"✓ DONE {T_SOLV_SHEET:.2f}s (2.9× vs EEVEE)", GREEN, BG)
            draw_pill(d, qx + 16, vy + 16, f"FINISHED AT {T_SOLV_SHEET:.2f}s — SPINNING 360° LIVE WHILE BLENDER RENDERS", GREEN, BG, f_mono(14, bold=True))
            draw_pill(d, qx + 16, vy + Q_H - 44, "OUTPUT: 6-VIEW BLUEPRINT + PBR + WATERTIGHT GLB/STL", (8, 16, 30), CYAN, f_mono(13, bold=True))
        d.rectangle([qx, qy, qx + Q_W, qy + 454], outline=GREEN if t >= T_SOLV_SHEET else CYAN, width=3)

        # ---- Q2: Blender 5.3.1 EEVEE GPU ----
        qx, qy = quads[1]
        vy = qy + 42
        if t < T_EEVEE:
            sub = "Booting Blender + building 180 meshes..." if t < 1.14 else "EEVEE Next GPU rasterizing 1280×720..."
            draw_waiting_box(
                d, qx, vy, Q_W, Q_H, AMBER,
                "Blender 5.3.1 — EEVEE GPU",
                f"{sub}  ({t:.2f}s)",
                t / T_EEVEE, t,
                [
                    ("$ blender --background --factory-startup --engine BLENDER_EEVEE", MUTED),
                    (f"  Startup + Python bpy mesh build:  1.14 s", TEXT if t >= 1.14 else DIM),
                    (f"  EEVEE GPU render pass:            {max(0.0, t-1.14):.2f} s / 2.84 s", AMBER if t >= 1.14 else DIM),
                    ("  Output: single camera view only (no contracts / no 6-view)", DIM),
                ]
            )
            draw_quad_header(d, qx, qy, Q_W, "2. Blender 5.3.1 — EEVEE GPU (Fastest)", f"RUNNING {t:.2f}s", AMBER, BG)
            d.rectangle([qx, qy, qx + Q_W, qy + 454], outline=AMBER, width=2)
        else:
            im.paste(b_eevee, (qx, vy))
            draw_quad_header(d, qx, qy, Q_W, "2. Blender 5.3.1 — EEVEE GPU (Fastest)", f"DONE {T_EEVEE:.2f}s (2.9× SLOWER)", AMBER, BG)
            draw_pill(d, qx + 16, vy + Q_H - 44, "SINGLE VIEW ONLY · NO 6-VIEW DIAGNOSTICS · NO CONTRACTS", (10, 14, 24), AMBER, f_mono(13, bold=True))
            d.rectangle([qx, qy, qx + Q_W, qy + 454], outline=AMBER, width=2)

        # ---- Q3: Blender 5.3.1 Cycles CPU ----
        qx, qy = quads[2]
        vy = qy + 42
        if t < T_CYCLES_CPU:
            if t < 1.03:
                sub = f"Booting Blender + building 180 meshes... ({t:.2f}s)"
                spp = 0
            else:
                spp = min(32, int(((t - 1.03) / (T_CYCLES_CPU - 1.03)) * 32) + 1)
                sub = f"Path tracing Sample {spp}/32 + OIDN denoise... ({t:.2f}s)"
            draw_waiting_box(
                d, qx, vy, Q_W, Q_H, ORANGE,
                "Blender 5.3.1 — Cycles CPU",
                sub,
                t / T_CYCLES_CPU, t,
                [
                    ("$ blender --background --factory-startup --engine CYCLES (CPU)", MUTED),
                    (f"  Startup + Python bpy mesh build:  1.03 s", TEXT if t >= 1.03 else DIM),
                    (f"  Cycles CPU 32 spp + OIDN:         {max(0.0, t-1.03):.2f} s / 9.68 s", ORANGE if t >= 1.03 else DIM),
                    ("  AI agent loop blocked waiting for single view...", DIM),
                ]
            )
            draw_quad_header(d, qx, qy, Q_W, "3. Blender 5.3.1 — Cycles CPU (32 spp)", f"RENDERING {t:.2f}s", ORANGE, BG)
            d.rectangle([qx, qy, qx + Q_W, qy + 454], outline=ORANGE, width=2)
        else:
            im.paste(b_cycles, (qx, vy))
            draw_quad_header(d, qx, qy, Q_W, "3. Blender 5.3.1 — Cycles CPU (32 spp)", f"DONE {T_CYCLES_CPU:.2f}s (7.8× SLOWER)", ORANGE, BG)
            draw_pill(d, qx + 16, vy + Q_H - 44, "7.8× SLOWER THAN solv3d · SINGLE VIEW ONLY", (10, 14, 24), ORANGE, f_mono(13, bold=True))
            d.rectangle([qx, qy, qx + Q_W, qy + 454], outline=ORANGE, width=2)

        # ---- Q4: Blender 5.3.1 Cycles Metal GPU (Cold) ----
        qx, qy = quads[3]
        vy = qy + 42
        pct = (t / T_CYCLES_GPU) * 100.0
        draw_waiting_box(
            d, qx, vy, Q_W, Q_H, RED,
            "Blender 5.3.1 — Cycles Metal GPU",
            f"Compiling Metal kernels... {pct:.1f}%  ({t:.2f}s / 243.3s)",
            t / T_CYCLES_GPU, t,
            [
                ("$ blender --background --factory-startup --engine CYCLES (METAL)", MUTED),
                ("  Clean agent sandbox triggers full Metal kernel recompile!", RED),
                ("  Measured wall-clock on Apple M4:  243.3 s (~4 min · 176× slower)", RED),
                ("  solv3d fixed GPU bytecode -> 0 ms shader recompile every run.", CYAN),
            ]
        )
        draw_quad_header(d, qx, qy, Q_W, "4. Blender 5.3.1 — Cycles Metal GPU (Cold)", f"STUCK {t:.2f}s / 243.3s", RED, TEXT)
        d.rectangle([qx, qy, qx + Q_W, qy + 454], outline=RED, width=2)
        return im

    crossfade(s1_end, make_race_frame(0), 8)
    for f in range(367):
        write_frame(make_race_frame(f))
    s2_end = make_race_frame(366)

    # =========================================================================
    # SCENE 3 (21.5s - 27.0s, 165 frames): 1,024-PART O(1) SCALING + INDUSTRIAL HARDWARE
    # =========================================================================
    SC_PTS = [(s["parts"], s["solv3d_render_ms"], s["blender_wall_ms"]) for s in bench["scaling"]]

    def make_scaling_frame(f):
        prog = ease_out(min(1.0, (f + 4) / 48.0))
        im = Image.new("RGB", (W, H), BG)
        d = ImageDraw.Draw(im)
        draw_top_header(d, "O(1) SCALING", "16 -> 1,024 Parts: 80.2 ms Flat vs Blender 8,119 ms (101.2× Faster)", "101.2× AT 1,024 PARTS", CYAN)

        # Left chart card
        cx, cy, cw, ch = 48, 114, 1044, 914
        d.rounded_rectangle([cx, cy, cx + cw, cy + ch], radius=14, fill=PANEL, outline=BORDER, width=2)
        d.text((cx + 34, cy + 28), "REAL INDUSTRIAL SCALING BENCHMARK (APPLE M4)", fill=CYAN, font=f_mono(16, bold=True))
        d.text((cx + 34, cy + 56), "Same N-part bevel-cut array: solv3d (incl. PBR render) vs Blender (build + GLB only)", fill=MUTED, font=f_sans(19))

        # Plot region
        px0, py0, px1, py1 = cx + 116, cy + 124, cx + cw - 48, cy + 638
        d.rectangle([px0, py0, px1, py1], fill=(8, 13, 24), outline=BORDER, width=1)
        for v in [0, 2000, 4000, 6000, 8000]:
            gy = int(py1 - (v / 8800.0) * (py1 - py0))
            d.line([(px0, gy), (px1, gy)], fill=(20, 30, 50), width=1)
            d.text((px0 - 92, gy - 10), f"{v:,} ms", fill=DIM, font=f_mono(14))

        xs = [px0 + 60, px0 + 310, px0 + 570, px1 - 60]
        bl_pts = [(xs[i], int(py1 - (SC_PTS[i][2] / 8800.0) * (py1 - py0))) for i in range(4)]
        s3_pts = [(xs[i], int(py1 - (SC_PTS[i][1] / 8800.0) * (py1 - py0))) for i in range(4)]

        # Draw animated polyline
        def draw_anim_line(pts, col, width):
            segs = 3.0 * prog
            for i in range(3):
                if segs <= i:
                    break
                frac = min(1.0, segs - i)
                x0, y0 = pts[i]
                x1, y1 = pts[i + 1]
                xe = int(x0 + (x1 - x0) * frac)
                ye = int(y0 + (y1 - y0) * frac)
                d.line([(x0, y0), (xe, ye)], fill=col, width=width)

        draw_anim_line(bl_pts, RED, 5)
        draw_anim_line(s3_pts, CYAN, 5)

        for i, (n_parts, s_ms, b_ms) in enumerate(SC_PTS):
            d.text((xs[i] - 32, py1 + 14), f"{n_parts:,} parts", fill=MUTED, font=f_mono(15, bold=True))
            if prog >= i / 3.0 - 0.05:
                bx, by = bl_pts[i]
                sx, sy = s3_pts[i]
                d.ellipse([bx - 8, by - 8, bx + 8, by + 8], fill=RED, outline=TEXT, width=2)
                d.ellipse([sx - 8, sy - 8, sx + 8, sy + 8], fill=CYAN, outline=BG, width=2)
                # Red label
                bl_lbl = f"{b_ms:,.0f} ms"
                d.text((bx - (88 if i == 3 else 36), by - 38), bl_lbl, fill=RED, font=f_mono(17, bold=True))
                # Cyan label positioned with zero overlap on red dots
                if i in (0, 1):
                    d.text((sx + 16, sy - 20), f"{s_ms:.0f} ms", fill=CYAN, font=f_mono(15, bold=True))
                else:
                    d.text((sx - (62 if i == 3 else 30), sy - 34), f"{s_ms:.0f} ms", fill=CYAN, font=f_mono(16, bold=True))

        # Big callout badge inside chart
        if prog > 0.78:
            d.rounded_rectangle([px0 + 36, py0 + 30, px0 + 478, py0 + 188], radius=12, fill=(11, 20, 38), outline=CYAN, width=2)
            d.text((px0 + 58, py0 + 44), "101.2× FASTER", fill=CYAN, font=f_black(46))
            d.text((px0 + 58, py0 + 108), "AT 1,024 PARTS (80.2 ms vs 8,118.8 ms)", fill=TEXT, font=f_mono(16, bold=True))
            d.text((px0 + 58, py0 + 138), "O(1) GPU spatial folding — zero mesh explosion", fill=MUTED, font=f_sans(17))

        # Bottom inset showing actual 1,024-part render + explanation
        ix, iy = cx + 34, cy + 706
        im.paste(scale_1024, (ix, iy))
        d.rectangle([ix, iy, ix + 260, iy + 160], outline=CYAN, width=2)
        draw_pill(d, ix + 8, iy + 8, "1,024 PARTS · 80.2 ms", (8, 16, 30), CYAN, f_mono(12, bold=True), px=8, py=3)
        d.text((ix + 286, iy + 10), "Why AI Agents Stop Hitting a Wall", fill=TEXT, font=f_sans(25, bold=True))
        d.text((ix + 286, iy + 52), "• Blender/OpenSCAD duplicate geometry in memory -> O(N) blow-up.", fill=MUTED, font=f_sans(19))
        d.text((ix + 286, iy + 86), "• solv3d folds space directly on Apple M4 Metal GPU -> flat O(1).", fill=CYAN, font=f_sans(19, bold=True))
        d.text((ix + 286, iy + 120), "• Ideal for robot cells, PCB arrays, heat sinks & warehouse sims.", fill=MUTED, font=f_sans(19))

        # Right column: 2 practical industrial 360° hardware cards (NO megacity!)
        rx = 1116
        # Card 1: Autonomous Robot Smart Factory
        fr1 = v_factory[int(f * 0.65) % len(v_factory)]
        im.paste(fr1, (rx, 114))
        d.rectangle([rx, 114, rx + 756, 114 + 384], outline=BORDER_HI, width=2)
        draw_pill(d, rx + 16, 130, "PHYSICAL AI FACTORY CELL  ·  6-VIEW 294 ms", (8, 16, 30), CYAN, f_mono(14, bold=True))
        d.rectangle([rx, 498, rx + 756, 560], fill=PANEL, outline=BORDER, width=1)
        d.text((rx + 18, 515), "Autonomous Multi-Robot Assembly Line  (Conveyors + AGVs + Gantry)", fill=TEXT, font=f_sans(20, bold=True))

        # Card 2: 6-DOF Robot Arm Cross-Section Blueprint (industrial hardware, zero toy colors!)
        im.paste(arm_sheet_card, (rx, 582))
        d.rectangle([rx, 582, rx + 756, 582 + 384], outline=BORDER_HI, width=2)
        d.rectangle([rx, 966, rx + 756, 1028], fill=PANEL, outline=BORDER, width=1)
        d.text((rx + 18, 983), "6-DOF Arm Diagnostic Sheet (226 ms · Coils, Cross-Section & Overhangs)", fill=TEXT, font=f_sans(19, bold=True))
        return im

    crossfade(s2_end, make_scaling_frame(0), 8)
    for f in range(157):
        write_frame(make_scaling_frame(f))
    s3_end = make_scaling_frame(156)

    # =========================================================================
    # SCENE 4 (27.0s - 32.5s, 165 frames): SIDE-BY-SIDE MOVING MECHANISMS + MUJOCO PICK & PLACE
    # =========================================================================
    def make_motion_physics_frame(f):
        im = Image.new("RGB", (W, H), BG)
        d = ImageDraw.Draw(im)
        draw_top_header(
            d,
            "LIVE MECHANICS",
            "Not Just Static Meshes: Moving Cam Mechanisms + Real Articulated MuJoCo Grasp",
            "48/48 FRAMES + 6.33 N GRIP",
            GREEN,
        )

        # Left panel: ATC Barrel-Cam Tool Changer (solv3d animate --verify)
        lx, ly = 48, 112
        # Play 2 full cycles smoothly over 165 frames
        atc_idx = int((f / 165.0) * len(v_atc) * 2.0) % len(v_atc)
        im.paste(v_atc[atc_idx], (lx, ly + 44))
        draw_quad_header(d, lx, ly, 904, "1. ATC Barrel-Cam Tool Changer (solv3d animate)", "✓ 48/48 COLLISION-FREE", CYAN, BG)
        draw_pill(d, lx + 16, ly + 60, "EXTEND -> 180° TOOL SWAP -> RETRACT  ·  METAL GPU", (8, 16, 30), CYAN, f_mono(14, bold=True))
        d.rectangle([lx, ly, lx + 904, ly + 664], outline=CYAN, width=3)

        # Left bottom spec box
        d.rounded_rectangle([lx, ly + 682, lx + 904, 1028], radius=12, fill=PANEL, outline=BORDER, width=2)
        d.text((lx + 22, ly + 700), "$ solv3d animate --param phase=0:1 --verify atc_changer.s3d", fill=CYAN, font=f_mono(16, bold=True))
        d.text((lx + 22, ly + 736), "Real S-curve cam law driving coupled axial stroke + 180° tool swap.", fill=TEXT, font=f_sans(20, bold=True))
        d.text((lx + 22, ly + 770), "ensures { no_intersection(atc_arm, frame) } checked at EVERY frame.", fill=MUTED, font=f_sans(19))
        d.text((lx + 22, ly + 804), "Result: 48 / 48 frames verified collision-free (27 ms/frame).", fill=GREEN, font=f_mono(17, bold=True))

        # Right panel: Real MuJoCo 4.2.0 Articulated Robot Gripper Pick & Place
        rx, ry = 968, 112
        gr_idx = min(len(v_grasp) - 1, int(f * len(v_grasp) / 165.0))
        im.paste(v_grasp[gr_idx], (rx, ry + 44))
        draw_quad_header(d, rx, ry, 904, "2. Industrial Gripper -> Real MuJoCo 4.2 Pick & Place", "✓ 6.33 N GRIP · 0.02° TILT", GREEN, BG)
        draw_pill(d, rx + 16, ry + 60, "LIVE MUJOCO 4.2 RIGID-BODY CONTACT (9.81 m/s²)", (8, 16, 30), GREEN, f_mono(14, bold=True))
        d.rectangle([rx, ry, rx + 904, ry + 664], outline=GREEN, width=3)

        # Right bottom spec box
        d.rounded_rectangle([rx, ry + 682, rx + 904, 1028], radius=12, fill=PANEL, outline=BORDER, width=2)
        d.text((rx + 22, ry + 700), "solv3d Exported Gripper STL -> Articulated MJCF (4 Actuators)", fill=GREEN, font=f_mono(16, bold=True))
        d.text((rx + 22, ry + 736), "Descends -> Clamps (6.33 N friction) -> Lifts 88.6mm -> Places upright.", fill=TEXT, font=f_sans(20, bold=True))
        d.text((rx + 22, ry + 770), "Free 6-DOF workpiece under gravity — zero kinematic cheating.", fill=MUTED, font=f_sans(19))
        d.text((rx + 22, ry + 804), "Carry: 140.0 mm  |  Final pedestal tilt: 0.02° (PASS)", fill=CYAN, font=f_mono(17, bold=True))
        return im

    crossfade(s3_end, make_motion_physics_frame(0), 8)
    for f in range(165):
        write_frame(make_motion_physics_frame(f))
    s4_end = make_motion_physics_frame(164)

    # =========================================================================
    # SCENE 5 (31.5s - 34.3s, 84 frames): PUNCHY DARK GLOBAL OUTRO CTA
    # =========================================================================
    outro = Image.new("RGB", (W, H), BG)
    od = ImageDraw.Draw(outro)
    # Subtle radial glow lines
    for gx in range(0, W, 80):
        od.line([(gx, 0), (gx, H)], fill=(12, 19, 34), width=1)
    for gy in range(0, H, 80):
        od.line([(0, gy), (W, gy)], fill=(12, 19, 34), width=1)

    # Center card
    od.rounded_rectangle([180, 148, W - 180, H - 148], radius=22, fill=PANEL, outline=CYAN, width=3)
    # Centered wordmark
    w1 = od.textlength("solv", font=f_black(112))
    w2 = od.textlength("3d", font=f_black(112))
    sx = (W - (w1 + w2)) // 2
    od.text((sx, 224), "solv", fill=TEXT, font=f_black(112))
    od.text((sx + w1, 224), "3d", fill=CYAN, font=f_black(112))

    sub1 = "GPU-Native, Contract-Verified 3D Engine for AI Agents & Physical AI"
    sw1 = od.textlength(sub1, font=f_sans(34, bold=True))
    od.text(((W - sw1) // 2, 376), sub1, fill=TEXT, font=f_sans(34, bold=True))

    sub2 = "Built from scratch in Swift + Apple Silicon Metal. Zero external dependencies."
    sw2 = od.textlength(sub2, font=f_sans(24))
    od.text(((W - sw2) // 2, 434), sub2, fill=MUTED, font=f_sans(24))

    # 4 feature pills centered
    pills = [
        ("941 KB Single Binary", (16, 36, 62), CYAN),
        ("101× Faster at 1,024 Parts", (14, 48, 42), GREEN),
        ("animate --verify + solve() + ensures{}", (26, 32, 62), PURPLE),
        ("GLB · STL · URDF · MuJoCo MJCF", (46, 34, 18), AMBER),
    ]
    pf = f_mono(19, bold=True)
    total_pw = sum(od.textlength(t, font=pf) + 44 for t, _, _ in pills) + 18 * 3
    px = (W - total_pw) // 2
    for txt, pbg, pfg in pills:
        px = draw_pill(od, int(px), 524, txt, pbg, pfg, pf, px=22, py=12, radius=10) + 18

    # GitHub CTA pill
    cta = "github.com/physical-ai-topics/solv3d   ·   MIT Open Source"
    cw = od.textlength(cta, font=f_mono(26, bold=True))
    draw_pill(od, int((W - cw - 72) // 2), 642, cta, CYAN, BG, f_mono(26, bold=True), px=36, py=17, radius=14)

    credit = "Created by Issei Kuwatani (inovie.inc)  ·  physical-ai.media"
    crw = od.textlength(credit, font=f_sans(24, bold=True))
    od.text(((W - crw) // 2, 742), credit, fill=TEXT, font=f_sans(24, bold=True))

    foot = "Reproduce all Apple M4 benchmarks (incl. Blender 5.3.1 EEVEE & Cycles) with 1 command."
    fw = od.textlength(foot, font=f_sans(19))
    od.text(((W - fw) // 2, 792), foot, fill=MUTED, font=f_sans(19))

    crossfade(s4_end, outro, 10)
    for _ in range(74):
        write_frame(outro)

    proc.stdin.close()
    proc.wait()
    assert proc.returncode == 0
    print(f"Global dark launch reel rendered: {OUT_MP4}")


if __name__ == "__main__":
    main()
