#!/usr/bin/env python3
"""
Generate PHYSICAL AI TOPICS (https://physical-ai.media/) tone-and-manner aligned:
  1. 6-slide presentation deck (1920x1080 PNGs in docs/slides/)
  2. Matching 1920x1080 30fps editorial showcase video (docs/media/solv3d_editorial_reel.mp4)

Strictly follows DESIGN.md & public/style.css tokens:
  - Light canvas: #F4F8FE / #FFFFFF / #F3F7FC / line #DCE4EE / ink #09182C
  - Dark navy canvas (.news): #080F1D / card #142039 / sky accent #81BAFF / muted #AFBED3
  - Brand blue: #0056D6 / #005BE7 (single-color .bars convention)
  - Typography: Hiragino Mincho ProN + Hiragino Sans W8 mixed headlines, Arial Black numerals
"""
import json
import os
import subprocess
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
IMG_DIR = os.path.join(ROOT, "docs", "images")
MED_DIR = os.path.join(ROOT, "docs", "media")
SLIDE_DIR = os.path.join(ROOT, "docs", "slides")
OUT_MP4 = os.path.join(MED_DIR, "solv3d_editorial_reel.mp4")
FFMPEG = "/opt/homebrew/bin/ffmpeg"
os.makedirs(SLIDE_DIR, exist_ok=True)

FAIR = json.load(open(os.path.join(ROOT, "bench", "fair_and_scaling.json")))

W, H, FPS = 1920, 1080, 30

# Exact PHYSICAL AI TOPICS palette from public/style.css & DESIGN.md
C_WHITE = (255, 255, 255)
C_SHOWCASE = (244, 248, 254)   # #f4f8fe
C_PAPER = (243, 247, 252)      # #f3f7fc
C_LINE = (220, 228, 238)       # #dce4ee
C_INK = (9, 24, 44)            # #09182c
C_MUTED = (83, 83, 101)        # #535365
C_ACCENT = (0, 86, 214)        # #0056d6
C_KICKER = (0, 91, 231)        # #005be7
C_SLATE = (137, 153, 174)      # #8999ae

C_NAVY = (8, 15, 29)           # #080f1d
C_NAVY_CARD = (20, 32, 57)     # #142039
C_NAVY_LINE = (38, 51, 72)     # #263348
C_SKY = (129, 186, 255)        # #81baff
C_NAVY_MUTED = (175, 190, 211) # #afbed3


def font_mincho(size):
    return ImageFont.truetype("/System/Library/Fonts/ヒラギノ明朝 ProN.ttc", size, index=0)


def font_sans(size, weight=6):
    p = f"/System/Library/Fonts/ヒラギノ角ゴシック W{weight}.ttc"
    return ImageFont.truetype(p, size)


def font_arial_black(size):
    return ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Black.ttf", size)


def font_arial(size, bold=False):
    p = "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf"
    return ImageFont.truetype(p, size)


def ease_out(t):
    t = max(0.0, min(1.0, t))
    return 1.0 - (1.0 - t) ** 3


def fit_crop(im, tw, th):
    sc = max(tw / im.width, th / im.height)
    nw, nh = int(round(im.width * sc)), int(round(im.height * sc))
    r = im.resize((nw, nh), Image.Resampling.LANCZOS)
    x0, y0 = (nw - tw) // 2, (nh - th) // 2
    return r.crop((x0, y0, x0 + tw, y0 + th))


def fit_contain(im, tw, th, bg):
    sc = min(tw / im.width, th / im.height)
    nw, nh = max(1, int(round(im.width * sc))), max(1, int(round(im.height * sc)))
    r = im.resize((nw, nh), Image.Resampling.LANCZOS)
    out = Image.new("RGB", (tw, th), bg)
    out.paste(r, ((tw - nw) // 2, (th - nh) // 2))
    return out


def paste_masked_right(base, im, x0, mask_ratio=0.30):
    """Replicate physical-ai.media .scene picture left-edge soft fade mask."""
    rw = W - x0
    cropped = fit_crop(im, rw, H).convert("RGBA")
    mask = Image.new("L", (rw, H), 255)
    md = ImageDraw.Draw(mask)
    fade_w = int(rw * mask_ratio)
    for x in range(fade_w):
        a = int(255 * (x / max(fade_w, 1)) ** 1.4)
        md.line([(x, 0), (x, H)], fill=a)
    cropped.putalpha(mask)
    base.paste(cropped, (x0, 0), cropped)


def draw_kicker(draw, x, y, text, dark=False):
    col = C_SKY if dark else C_KICKER
    draw.rectangle([x, y + 10, x + 36, y + 14], fill=col)
    draw.text((x + 52, y), text, fill=col, font=font_arial(20, bold=True))


def draw_mixed_line(draw, x, y, segments, dark=False):
    """Draw mixed Hiragino Mincho ProN + Hiragino Sans W8 + Arial Black with exact bottom-baseline alignment."""
    default_col = C_WHITE if dark else C_INK
    prepared = []
    max_ascent = 0
    for txt, style, size, col in segments:
        if style == "mincho":
            f = font_mincho(size)
        elif style == "black":
            f = font_arial_black(size)
        elif style == "w8":
            f = font_sans(size, 8)
        elif style == "w7":
            f = font_sans(size, 7)
        else:
            f = font_sans(size, 6)
        bb = draw.textbbox((0, 0), txt, font=f)
        # Visual bottom of glyphs (excluding descenders roughly via bb[3])
        baseline = bb[3]
        max_ascent = max(max_ascent, baseline)
        prepared.append((txt, f, bb, baseline, col if col is not None else default_col))

    cx = x
    for txt, f, bb, baseline, fill in prepared:
        dy = max_ascent - baseline
        draw.text((cx - bb[0], y + dy), txt, fill=fill, font=f)
        cx += (bb[2] - bb[0]) + 6
    return cx


def draw_slide_footer(draw, idx, total=6, dark=False):
    """Replicate physical-ai.media slide number indicator & wordmark."""
    y = H - 62
    x = 84
    f_num = font_arial(18, bold=True)
    for i in range(1, total + 1):
        lbl = f"{i:02d}"
        active = (i == idx)
        col = (C_SKY if dark else C_KICKER) if active else (C_NAVY_MUTED if dark else C_SLATE)
        draw.text((x, y), lbl, fill=col, font=f_num)
        if active:
            draw.rectangle([x, y + 26, x + 26, y + 30], fill=col)
        x += 54

    # Right wordmark
    wm = "SOLV3D  ·  PHYSICAL AI TOPICS STYLE"
    fw = font_arial(15, bold=True)
    bb = draw.textbbox((0, 0), wm, font=fw)
    draw.text((W - 84 - (bb[2] - bb[0]), y + 4), wm, fill=C_NAVY_MUTED if dark else C_SLATE, font=fw)


def load_video_frames(path, tw, th):
    cmd = [
        FFMPEG, "-nostdin", "-loglevel", "error", "-i", path,
        "-vf", f"scale={tw}:{th}:force_original_aspect_ratio=increase:flags=lanczos,crop={tw}:{th}",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1",
    ]
    raw = subprocess.check_output(cmd)
    fb = tw * th * 3
    return [Image.frombytes("RGB", (tw, th), raw[i * fb : (i + 1) * fb]) for i in range(len(raw) // fb)]


# ======================================================================
# SLIDE RENDERERS (used for both static PNG deck and animated video!)
# ======================================================================

def render_slide_1(im_turbine, prog=1.0):
    img = Image.new("RGB", (W, H), C_SHOWCASE)
    paste_masked_right(img, im_turbine, x0=760, mask_ratio=0.34)
    draw = ImageDraw.Draw(img)

    # Top subtle header bar (matching physical-ai.media clean top)
    draw.text((84, 46), "SOLV3D", fill=C_INK, font=font_arial_black(28))
    draw.text((226, 52), "GPU-NATIVE 3D ENGINE FOR AI AGENTS", fill=C_SLATE, font=font_arial(16, bold=True))

    y_shift = int((1.0 - ease_out(prog)) * 24)
    draw_kicker(draw, 84, 210 + y_shift, "01  /  PARADIGM SHIFT", dark=False)

    draw_mixed_line(draw, 84, 286 + y_shift, [("AI", "black", 96, C_ACCENT), ("が", "mincho", 84, C_INK), ("空間", "w8", 92, C_INK), ("を", "mincho", 84, C_INK)])
    draw_mixed_line(draw, 84, 408 + y_shift, [("0.08", "black", 104, C_INK), ("秒で", "mincho", 84, C_INK)])
    draw_mixed_line(draw, 84, 534 + y_shift, [("一発出現", "w8", 94, C_INK), ("させる", "mincho", 84, C_INK)])

    draw.text((84, 686), "外部依存ゼロ・926 KB・Apple Silicon Metal ネイティブ", fill=C_MUTED, font=font_sans(26, 6))
    draw.text((84, 728), "1個ずつポリゴンを組む時代から、空間ルールをGPUで同時計算する時代へ。", fill=C_MUTED, font=font_sans(24, 4))

    # Signature circle arrow CTA (.explore style)
    draw.text((84, 830), "実測ベンチマークと仕組みを見る", fill=C_INK, font=font_sans(24, 7))
    draw.ellipse([462, 822, 510, 870], fill=C_ACCENT)
    draw.text((474, 829), "→", fill=C_WHITE, font=font_sans(26, 7))

    draw_slide_footer(draw, 1, dark=False)
    return img


def render_slide_2_scaling(prog=1.0):
    img = Image.new("RGB", (W, H), C_NAVY)
    draw = ImageDraw.Draw(img)

    draw_kicker(draw, 84, 74, "02  /  O(1) SPATIAL RULES VS BUILD ONE-BY-ONE", dark=True)

    # Left column: Big Impact Typography (gripper.jpg style!)
    draw.text((84, 134), "部品が1,000個を超えても、", fill=C_WHITE, font=font_sans(44, 7))
    draw_mixed_line(draw, 84, 210, [("1,024", "black", 118, C_SKY), ("個で", "w8", 52, C_WHITE)], dark=True)
    draw_mixed_line(draw, 84, 344, [("101", "black", 136, C_SKY), ("倍速", "w8", 68, C_WHITE)], dark=True)

    draw.rectangle([84, 514, 730, 517], fill=C_NAVY_LINE)
    draw.text((84, 544), "従来の3Dソフト（Blender / CAD）", fill=C_NAVY_MUTED, font=font_sans(24, 7))
    draw.text((84, 582), "部品を1個ずつ並べるため、数が増えるほど急激に重くなる。", fill=C_WHITE, font=font_sans(22, 4))
    draw.text((84, 616), "1,024個の配置だけで 8.12秒（レンダリングなし）。", fill=C_NAVY_MUTED, font=font_sans(21, 4))

    draw.text((84, 690), "solv3d（GPU 空間ルール方式）", fill=C_SKY, font=font_sans(24, 7))
    draw.text((84, 728), "「格子状に並べる」という空間ルール1行をGPUが全画素同時計算。", fill=C_WHITE, font=font_sans(22, 4))
    draw.text((84, 762), "100個でも 400個でも 1,024個でも 80ms（描画込み）のまま一定。", fill=C_SKY, font=font_sans(22, 6))

    # Right column: Clean Scaling Curve Card
    cx0, cy0, cx1, cy1 = 810, 128, 1836, 932
    draw.rounded_rectangle([cx0, cy0, cx1, cy1], radius=6, fill=C_NAVY_CARD, outline=C_NAVY_LINE, width=2)
    draw.text((cx0 + 40, cy0 + 34), "同マシン Apple M4 実測：部品数と処理時間の伸び方", fill=C_WHITE, font=font_sans(26, 7))
    draw.text((cx0 + 40, cy0 + 74), "横軸：部品数（16 → 1,024個）  ／  縦軸：完了までの実測時間（低いほど高速）", fill=C_NAVY_MUTED, font=font_sans(18, 4))

    px0, py0, px1, py1 = cx0 + 104, cy0 + 150, cx1 - 64, cy1 - 110
    pw, ph = px1 - px0, py1 - py0
    max_ms = 9000.0
    for sec in [0, 2, 4, 6, 8]:
        gy = int(py1 - (sec * 1000 / max_ms) * ph)
        draw.line([(px0, gy), (px1, gy)], fill=C_NAVY_LINE, width=1)
        draw.text((cx0 + 34, gy - 10), f"{sec}s" if sec > 0 else "0ms", fill=C_NAVY_MUTED, font=font_arial(18))

    rows = FAIR["scaling"]
    xs = [int(px0 + (i / (len(rows) - 1)) * pw) for i in range(len(rows))]
    e = ease_out(prog)

    bl_pts = [(xs[i], int(py1 - (rows[i]["blender_wall_ms"] * e / max_ms) * ph)) for i in range(len(rows))]
    s3d_pts = [(xs[i], int(py1 - (rows[i]["solv3d_render_ms"] * e / max_ms) * ph)) for i in range(len(rows))]

    for i in range(len(rows)):
        draw.text((xs[i] - 24, py1 + 18), f"{rows[i]['parts']}個", fill=C_WHITE, font=font_sans(20, 7))

    # Blender line (slate-white dashed emphasis)
    for i in range(len(bl_pts) - 1):
        draw.line([bl_pts[i], bl_pts[i + 1]], fill=(210, 222, 238), width=5)
    for i, (x, y) in enumerate(bl_pts):
        draw.ellipse([x - 8, y - 8, x + 8, y + 8], fill=C_WHITE, outline=C_NAVY, width=2)
        if e > 0.4:
            ms = rows[i]["blender_wall_ms"]
            txt = f"{ms/1000:.2f}s" if ms >= 1000 else f"{ms:.0f}ms"
            ox = -68 if i == 3 else -24
            draw.text((x + ox, y - 38), txt, fill=C_WHITE, font=font_arial(20, bold=True))

    # solv3d line (signature sky-blue #81BAFF)
    for i in range(len(s3d_pts) - 1):
        draw.line([s3d_pts[i], s3d_pts[i + 1]], fill=C_SKY, width=6)
    for i, (x, y) in enumerate(s3d_pts):
        draw.ellipse([x - 8, y - 8, x + 8, y + 8], fill=C_SKY, outline=C_NAVY, width=2)
        if e > 0.4:
            ms = rows[i]["solv3d_render_ms"]
            ox = -66 if i == 3 else -24
            draw.text((x + ox, y - 34), f"{ms:.0f}ms", fill=C_SKY, font=font_arial(20, bold=True))

    # Legend inside chart
    draw.rectangle([px0 + 20, py0 + 16, px0 + 44, py0 + 24], fill=C_WHITE)
    draw.text((px0 + 56, py0 + 8), "Blender 5.3.1（構築＋GLBのみ・描画なし）", fill=C_WHITE, font=font_sans(19, 6))
    draw.rectangle([px0 + 20, py0 + 52, px0 + 44, py0 + 60], fill=C_SKY)
    draw.text((px0 + 56, py0 + 44), "solv3d（構築＋800×600 PBR描画まで完了）", fill=C_SKY, font=font_sans(19, 7))

    draw_slide_footer(draw, 2, dark=True)
    return img


def render_slide_3_fair(prog=1.0):
    img = Image.new("RGB", (W, H), C_WHITE)
    draw = ImageDraw.Draw(img)

    draw_kicker(draw, 84, 74, "03  /  FAIR BENCHMARK ON APPLE M4", dark=False)
    # Article H2 style thick top border rule (#09182C)
    draw.rectangle([84, 126, 1836, 130], fill=C_INK)
    draw.text((84, 152), "Blender最速GPU（EEVEE）を含めた完全フェア実測", fill=C_INK, font=font_sans(46, 8))
    draw.text((84, 218), "対象：同一の180部品ジェットタービン断面（1280×720）  ／  まっさらな新規起動からPNG保存までの実測秒数", fill=C_MUTED, font=font_sans(22, 4))

    s3d = FAIR["solv3d"]
    eevee = FAIR["blender_eevee_gpu"]["total_wall_s"]
    cpu = FAIR["blender_cycles_cpu"]["total_wall_s"]
    metal_gpu = FAIR["blender_cycles_metal_gpu"]["total_wall_s"]

    # Clean .bars card (#F3F7FC) — single brand blue #0056D6 for solv3d, slate #8999AE for Blender
    bx0, by0, bx1, by1 = 84, 286, 1836, 770
    draw.rounded_rectangle([bx0, by0, bx1, by1], radius=4, fill=C_PAPER, outline=C_LINE, width=1)

    items = [
        ("solv3d  6面診断シート（斜視＋3面図＋重心＋断面＋オーバーハング）", s3d["sheet_6view"]["total_wall_s"], C_ACCENT, "EEVEE比 2.9倍速"),
        ("solv3d  1280×720 PBR（2xMSAA・Metal GPU）", s3d["pbr_1280x720_spp2"]["total_wall_s"], C_ACCENT, "EEVEE比 2.2倍速"),
        ("solv3d  1280×720 PBR（4xMSAA・高品質）", s3d["pbr_1280x720_spp4"]["total_wall_s"], C_ACCENT, "Cycles CPU比 4.0倍速"),
        ("Blender 5.3.1  EEVEE GPU（Blender最速リアルタイムモード）", eevee, C_SLATE, "単一視点のみ"),
        ("Blender 5.3.1  Cycles CPU（32サンプル＋OIDNデノイズ）", cpu, C_SLATE, "単一視点のみ"),
    ]

    e = ease_out(prog)
    max_s = cpu * 1.05
    bar_left = 860
    bar_max_w = 680
    y = by0 + 42
    for label, sec, col, note in items:
        is_s3d = (col == C_ACCENT)
        draw.text((bx0 + 42, y + 10), label, fill=C_INK if is_s3d else C_MUTED, font=font_sans(22, 7 if is_s3d else 5))
        bw = max(8, int((sec * e / max_s) * bar_max_w))
        draw.rounded_rectangle([bar_left, y + 8, bar_left + bw, y + 42], radius=4, fill=col)
        end_x = draw_mixed_line(draw, bar_left + bw + 20, y + 8, [(f"{sec * e:.2f}", "black", 24, C_INK), ("秒", "w7", 19, C_INK)])
        draw.text((end_x + 14, y + 14), note, fill=C_ACCENT if is_s3d else C_MUTED, font=font_sans(18, 6))
        y += 84

    # Bottom note callout box (.workfile / .kit style)
    draw.rounded_rectangle([84, 804, 1836, 944], radius=4, fill=C_WHITE, outline=C_INK, width=2)
    draw.rectangle([84, 804, 96, 944], fill=C_ACCENT)
    draw.text((126, 822), f"補足：Blender Cycles Metal GPU（クリーン起動）は {metal_gpu:.1f} 秒（約4分）", fill=C_INK, font=font_sans(26, 8))
    draw.text((126, 868), "AIエージェントが毎回クリーン環境（--factory-startup）で呼ぶと、Blender は Metal カーネル再コンパイルで数分止まります。", fill=C_MUTED, font=font_sans(21, 4))
    draw.text((126, 902), "solv3d は固定バイトコード GPU SDF 方式のため、シェーダー再コンパイル 0ms・初期化は常に 22ms です。", fill=C_ACCENT, font=font_sans(21, 7))

    draw_slide_footer(draw, 3, dark=False)
    return img


def render_slide_4_vision(im_turbine_sheet, im_factory_sheet):
    img = Image.new("RGB", (W, H), C_WHITE)
    draw = ImageDraw.Draw(img)

    draw_kicker(draw, 84, 64, "04  /  AGENT-FIRST DESIGN & 6-VIEW DIAGNOSTICS", dark=False)
    draw.rectangle([84, 114, 1836, 118], fill=C_INK)
    draw.text((84, 138), "AIがミスを自分で直す「6面断面シート」と「契約ゲート」", fill=C_INK, font=font_sans(44, 8))
    draw.text((84, 200), "斜視・3面図・重心投影・中央断面・45°オーバーハングを1回のGPUパス（258〜294ms）で一括出力", fill=C_MUTED, font=font_sans(22, 4))

    # Two framed 6-view sheets side by side
    sw, sh = 856, 430
    s1 = fit_contain(im_turbine_sheet, sw, sh, C_NAVY)
    s2 = fit_contain(im_factory_sheet, sw, sh, C_NAVY)
    img.paste(s1, (84, 260))
    img.paste(s2, (980, 260))
    draw.rectangle([84, 260, 84 + sw, 260 + sh], outline=C_LINE, width=2)
    draw.rectangle([980, 260, 980 + sw, 260 + sh], outline=C_LINE, width=2)
    draw.text((84, 704), "ジェットタービン断面（180部品超）— 6面シート 258 ms", fill=C_INK, font=font_sans(21, 7))
    draw.text((980, 704), "自律ロボット巨大スマート工場 — 6面シート 294 ms", fill=C_INK, font=font_sans(21, 7))

    # 3 feature columns (.steps style #F3F7FC)
    cols = [
        ("01 / ズレない拘束配置", "rest_on / center_on / attach", "座標手計算を廃止し、面や側面への", "相対関係で厳密配置。"),
        ("02 / 寸法の自動最適化", "solve(r, h) { volume == 175ml }", "意図を宣言するだけで、体積・高さ・", "自立安定性を自動収束。"),
        ("03 / Rattle流 物理契約", "ensures { watertight; min_wall }", "穴あき・薄肉・転倒する不良品を", "出力前に自動排除。"),
    ]
    cw = 562
    for i, (k, code_t, d1, d2) in enumerate(cols):
        x = 84 + i * (cw + 25)
        draw.rounded_rectangle([x, 764, x + cw, 956], radius=4, fill=C_PAPER, outline=C_LINE, width=1)
        draw.text((x + 26, 784), k, fill=C_ACCENT, font=font_sans(20, 7))
        draw.text((x + 26, 822), code_t, fill=C_INK, font=font_arial(20, bold=True))
        draw.text((x + 26, 868), d1, fill=C_MUTED, font=font_sans(19, 4))
        draw.text((x + 26, 898), d2, fill=C_MUTED, font=font_sans(19, 4))

    draw_slide_footer(draw, 4, dark=False)
    return img


def render_slide_5_physical_ai(im_cat_mugs, im_cat_bots):
    img = Image.new("RGB", (W, H), C_NAVY)
    draw = ImageDraw.Draw(img)

    draw_kicker(draw, 84, 68, "05  /  PHYSICAL AI SYNTHETIC DATA FACTORY", dark=True)
    draw.text((84, 122), "ロボットAI訓練用の3D教材を1秒で量産、MuJoCoで100%自立", fill=C_WHITE, font=font_sans(44, 8))

    # KPI strip
    kpis = [
        ("1.28", "秒", "32種を自動量産（GLB+STL+MJCF+URDF）"),
        ("8", "個", "不良品（分離・薄肉）を契約で自動排除"),
        ("32/32", "", "MuJoCo 4.2 落下テスト自立率 100%"),
        ("0.064", "°", "着地後の最大傾き（転倒・吹っ飛びゼロ）"),
    ]
    kw = 418
    for i, (num, unit, desc) in enumerate(kpis):
        x = 84 + i * (kw + 20)
        draw.rounded_rectangle([x, 206, x + kw, 354], radius=6, fill=C_NAVY_CARD, outline=C_NAVY_LINE, width=1)
        if unit:
            draw_mixed_line(draw, x + 24, 224, [(num, "black", 56, C_SKY), (unit, "w7", 26, C_WHITE)], dark=True)
        else:
            draw.text((x + 24, 224), num, fill=C_SKY, font=font_arial_black(56))
        draw.text((x + 24, 304), desc, fill=C_NAVY_MUTED, font=font_sans(17, 5))

    # Two 4x4 dataset catalogs
    cw, ch = 856, 540
    c1 = fit_contain(im_cat_mugs, cw, ch, C_NAVY_CARD)
    c2 = fit_contain(im_cat_bots, cw, ch, C_NAVY_CARD)
    img.paste(c1, (84, 392))
    img.paste(c2, (980, 392))
    draw.rectangle([84, 392, 84 + cw, 392 + ch], outline=C_NAVY_LINE, width=2)
    draw.rectangle([980, 392, 980 + cw, 392 + ch], outline=C_NAVY_LINE, width=2)
    draw.text((84, 944), "把持用マグカップ 16種（861 ms・53.8 ms/個）", fill=C_NAVY_MUTED, font=font_sans(20, 6))
    draw.text((980, 944), "把持用ボトル 16種（423 ms・26.5 ms/個 ＝ 秒間37個）", fill=C_SKY, font=font_sans(20, 6))

    draw_slide_footer(draw, 5, dark=True)
    return img


def render_slide_6_outro(im_factory):
    img = Image.new("RGB", (W, H), C_SHOWCASE)
    paste_masked_right(img, im_factory, x0=880, mask_ratio=0.38)
    draw = ImageDraw.Draw(img)

    draw_kicker(draw, 84, 190, "06  /  OPEN SOURCE · MIT LICENSE", dark=False)
    draw_mixed_line(draw, 84, 266, [("コード", "w8", 88, C_INK), ("から", "mincho", 78, C_INK)])
    draw_mixed_line(draw, 84, 384, [("物理世界", "w8", 92, C_ACCENT), ("へ。", "mincho", 82, C_INK)])

    draw.text((84, 536), "solv3d — AIエージェントとフィジカルAIのための次世代3Dエンジン", fill=C_INK, font=font_sans(28, 7))
    bullets = [
        "926 KB 単一ネイティブバイナリ（Apple Silicon Metal / 外部依存ゼロ）",
        "CLI ＋ ゼロ依存 MCP サーバー ＋ リアルタイムブラウザスタジオ内蔵",
        "出力：GLB 2.0 / 水密 STL / OBJ / MuJoCo MJCF / ROS2・Isaac Lab URDF",
    ]
    by = 602
    for b in bullets:
        draw.rectangle([84, by + 11, 98, by + 25], fill=C_ACCENT)
        draw.text((116, by), b, fill=C_MUTED, font=font_sans(23, 5))
        by += 48

    # Pill button (.button style)
    draw.rounded_rectangle([84, 772, 718, 838], radius=33, fill=C_ACCENT)
    draw.text((126, 791), "github.com/physical-ai-topics/solv3d", fill=C_WHITE, font=font_arial(24, bold=True))
    draw.text((88, 862), "Created by Issei Kuwatani (inovie.inc)  ·  https://physical-ai.media/", fill=C_INK, font=font_arial(21, bold=True))

    draw_slide_footer(draw, 6, dark=False)
    return img


def main():
    print("Loading images & video clips...")
    im_turbine = Image.open(os.path.join(IMG_DIR, "jet_turbine.png")).convert("RGB")
    im_factory = Image.open(os.path.join(IMG_DIR, "gigafactory.png")).convert("RGB")
    im_turbine_sheet = Image.open(os.path.join(IMG_DIR, "jet_turbine_sheet.png")).convert("RGB")
    im_factory_sheet = Image.open(os.path.join(IMG_DIR, "gigafactory_sheet.png")).convert("RGB")
    im_cat_mugs = Image.open(os.path.join(IMG_DIR, "dataset_mugs_catalog.png")).convert("RGB")
    im_cat_bots = Image.open(os.path.join(IMG_DIR, "dataset_bottles_catalog.png")).convert("RGB")

    # 1. Save static 6-slide PNG deck
    slides = [
        ("slide_01_hero.png", render_slide_1(im_turbine, 1.0)),
        ("slide_02_scaling_101x.png", render_slide_2_scaling(1.0)),
        ("slide_03_fair_benchmark.png", render_slide_3_fair(1.0)),
        ("slide_04_agent_vision.png", render_slide_4_vision(im_turbine_sheet, im_factory_sheet)),
        ("slide_05_physical_ai_factory.png", render_slide_5_physical_ai(im_cat_mugs, im_cat_bots)),
        ("slide_06_outro.png", render_slide_6_outro(im_factory)),
    ]
    for fname, sim in slides:
        p = os.path.join(SLIDE_DIR, fname)
        sim.save(p)
        print(f"Saved slide: {p}")

    # 2. Render matching 1920x1080 30fps editorial showcase video!
    v_turbine = load_video_frames(os.path.join(MED_DIR, "jet_turbine_orbit.mp4"), 580, 420)
    v_factory = load_video_frames(os.path.join(MED_DIR, "gigafactory_orbit.mp4"), 580, 420)
    v_city = load_video_frames(os.path.join(MED_DIR, "megacity_orbit.mp4"), 580, 420)
    v_mujoco = load_video_frames(os.path.join(MED_DIR, "mujoco_drop_demo.mp4"), 1220, 686)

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

    def write_frame(im):
        proc.stdin.write(im.tobytes())

    def crossfade(im_a, im_b, n=12):
        for k in range(n):
            a = ease_out((k + 1) / (n + 1))
            write_frame(Image.blend(im_a, im_b, a))

    # Scene 1: Hero (3.2s = 96f)
    for f in range(96):
        write_frame(render_slide_1(im_turbine, prog=min(1.0, f / 24.0)))
    s1_end = slides[0][1]

    # Scene 2: O(1) Scaling 16 -> 1,024 Parts (5.5s = 165f)
    s2_first = render_slide_2_scaling(0.05)
    crossfade(s1_end, s2_first, 10)
    for f in range(155):
        write_frame(render_slide_2_scaling(prog=min(1.0, (f + 4) / 48.0)))
    s2_end = slides[1][1]

    # Scene 3: Fair Benchmark incl. Blender EEVEE & Metal GPU (5.5s = 165f)
    s3_first = render_slide_3_fair(0.05)
    crossfade(s2_end, s3_first, 10)
    for f in range(155):
        write_frame(render_slide_3_fair(prog=min(1.0, (f + 4) / 45.0)))
    s3_end = slides[2][1]

    # Scene 4: Live 3-Column 360-deg Mega-Scale GPU Showcase on #080F1D Navy (.news style, 5.5s = 165f)
    def make_showcase_frame(fi):
        im = Image.new("RGB", (W, H), C_NAVY)
        d = ImageDraw.Draw(im)
        draw_kicker(d, 84, 72, "04  /  MEGA-SCALE ASSEMBLIES ON METAL GPU", dark=True)
        d.text((84, 126), "大規模・超精密な構造物をコードから数百msで生成", fill=C_WHITE, font=font_sans(46, 8))
        d.text((84, 192), "O(1) 空間ルール配列 ＋ GGX物理シェーディング ＋ 1バウンス反射を Apple M4 GPU で直接描画", fill=C_NAVY_MUTED, font=font_sans(22, 4))

        cards = [
            (v_turbine, "TURBOFAN CUTAWAY", "ジェットタービン断面（180部品超）", "6面シート 258 ms"),
            (v_factory, "PHYSICAL AI FACTORY", "自律ロボット巨大スマート工場", "6面シート 294 ms"),
            (v_city, "MEGACITY SKYLINE", "70棟超の夜景メガシティ", "1280×720 968 ms"),
        ]
        for idx, (frames, cat, title, stat) in enumerate(cards):
            x = 84 + idx * 596
            y = 268
            fr = frames[int(fi * 0.65) % len(frames)]
            im.paste(fr, (x, y))
            d.rectangle([x, y, x + 580, y + 420], outline=C_NAVY_LINE, width=2)
            # Round arrow badge (.news .frame i) drawn as crisp vector arrow
            cx, cy = x + 545, y + 385
            d.ellipse([cx - 21, cy - 21, cx + 21, cy + 21], fill=(7, 22, 51), outline=(120, 145, 180), width=1)
            d.line([(cx - 6, cy + 6), (cx + 6, cy - 6)], fill=C_WHITE, width=2)
            d.line([(cx - 2, cy - 6), (cx + 6, cy - 6), (cx + 6, cy + 2)], fill=C_WHITE, width=2)
            d.text((x, y + 440), cat, fill=C_SKY, font=font_arial(17, bold=True))
            d.text((x, y + 472), title, fill=C_WHITE, font=font_sans(27, 7))
            d.text((x, y + 516), stat, fill=C_NAVY_MUTED, font=font_sans(20, 5))
        draw_slide_footer(d, 4, dark=True)
        return im

    crossfade(s3_end, make_showcase_frame(0), 10)
    for f in range(155):
        write_frame(make_showcase_frame(f))
    s4_end = make_showcase_frame(154)

    # Scene 5: 6-View Blueprint & Contracts Slide (3.5s = 105f)
    s4_slide = slides[3][1]
    crossfade(s4_end, s4_slide, 10)
    for _ in range(95):
        write_frame(s4_slide)

    # Scene 6: Physical AI Factory + Live MuJoCo 4.2 Drop-Test (6.5s = 195f)
    s5_slide = slides[4][1]
    crossfade(s4_slide, s5_slide, 10)
    for _ in range(60):
        write_frame(s5_slide)

    def make_mujoco_frame(fi):
        im = Image.new("RGB", (W, H), C_NAVY)
        d = ImageDraw.Draw(im)
        draw_kicker(d, 84, 58, "05  /  LIVE MUJOCO 4.2.0 PHYSICS VERIFICATION", dark=True)
        d.text((84, 106), "本家 MuJoCo 物理エンジンでの落下テスト：16 / 16（100%）自立着地", fill=C_WHITE, font=font_sans(40, 8))
        d.text((84, 162), "契約ゲート（ensures）が不良品を事前排除するため、転倒・吹っ飛びゼロ（最大傾き 0.051°）", fill=C_NAVY_MUTED, font=font_sans(21, 4))

        mfr = v_mujoco[min(len(v_mujoco) - 1, fi)]
        mx = 84
        my = 224
        im.paste(mfr, (mx, my))
        d.rectangle([mx, my, mx + 1220, my + 686], outline=C_SKY, width=2)

        # Right telemetry panel
        tx = 1344
        d.rounded_rectangle([tx, my, 1836, my + 686], radius=6, fill=C_NAVY_CARD, outline=C_NAVY_LINE, width=2)
        d.text((tx + 30, my + 30), "SIM2REAL METRICS", fill=C_SKY, font=font_arial(18, bold=True))
        stats = [
            ([("16 / 16", "black", 44, C_WHITE)], "自立着地（100%）"),
            ([("0.051°", "black", 44, C_WHITE)], "着地後の最大傾き"),
            ([("1.28", "black", 44, C_WHITE), ("秒", "w7", 28, C_WHITE)], "32種フルセット生成"),
            ([("8", "black", 44, C_WHITE), ("個", "w7", 28, C_WHITE)], "欠陥候補を自動排除"),
        ]
        sy = my + 86
        for parts, lbl in stats:
            draw_mixed_line(d, tx + 30, sy, parts, dark=True)
            d.text((tx + 30, sy + 60), lbl, fill=C_NAVY_MUTED, font=font_sans(20, 5))
            d.line([(tx + 30, sy + 106), (1806, sy + 106)], fill=C_NAVY_LINE, width=1)
            sy += 136
        draw_slide_footer(d, 5, dark=True)
        return im

    crossfade(s5_slide, make_mujoco_frame(0), 10)
    for f in range(135):
        write_frame(make_mujoco_frame(int(f * len(v_mujoco) / 135)))
    m_end = make_mujoco_frame(len(v_mujoco) - 1)

    # Scene 7: Outro (3.5s = 105f)
    s6_slide = slides[5][1]
    crossfade(m_end, s6_slide, 12)
    for _ in range(93):
        write_frame(s6_slide)

    proc.stdin.close()
    proc.wait()
    assert proc.returncode == 0
    print(f"Editorial reel rendered: {OUT_MP4}")


if __name__ == "__main__":
    main()
