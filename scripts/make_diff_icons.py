import math
"""生成 gsExpandedLegacy 新增三档遗产难度的选单图标（GSELEGDF.BAM，BAM V1/BAMC）。

三帧 64x64（cycle 0 内含 3 帧，帧号 0/1/2 = 班恩 / 米尔寇 / 耶格）：
  0 班恩   —— 黑色铁手套 + 掌心赤色符文 + 背后赤红芒（班恩圣徽：黑手 / 红底）
  1 米尔寇 —— 黑色三角中的白骨骷髅（米尔寇圣徽：白颅嵌黑三角）
  2 耶格   —— 咬住卷轴的白骨骷髅 + 红蜡封（耶格圣徽：咬卷轴的骷髅）

用法：python scripts/make_diff_icons.py [--preview out.png]
只依赖 Pillow；产出写入 gsExpandedLegacy/bam/GSELEGDF.BAM。
"""
import os
import struct
import sys
import zlib
from PIL import Image, ImageDraw, ImageFilter

W = H = 64
S = 8
SS = W * S

INK = (8, 8, 9)
BONE = (232, 228, 216)
BONE_D = (156, 151, 139)
BONE_DD = (88, 84, 76)
HILITE = (252, 250, 242)
GRAY_M = (128, 126, 120)
GRAY_D = (64, 63, 60)
STEEL = (190, 188, 180)
RED_D = (78, 8, 10)
RED = (158, 18, 18)
RED_L = (222, 38, 28)
RED_H = (255, 92, 58)


def mix(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def shade(c, t):
    if t <= 1:
        return tuple(int(round(v * t)) for v in c)
    return mix(c, (255, 255, 255), t - 1)


def P(*pts):
    return [(x * S, y * S) for x, y in pts]


def outline_mask(mask, px=0.9):
    k = max(1, int(round(px * S)))
    size = 2 * k + 1
    out = mask
    # MaxFilter supports limited sizes; chain if large
    while size > 9:
        out = out.filter(ImageFilter.MaxFilter(9))
        size -= 8
    if size > 1:
        out = out.filter(ImageFilter.MaxFilter(size))
    return out


def paste_grad(img, mask, c0, c1, horizontal=True, c2=None):
    grad = Image.new("RGBA", (SS, SS))
    gd = ImageDraw.Draw(grad)
    span = W if horizontal else H
    for i in range(span * S):
        t = i / max(1, span * S - 1)
        if c2 is None:
            c = mix(c0, c1, t)
        else:
            c = mix(c0, c1, t * 2) if t < 0.5 else mix(c1, c2, (t - 0.5) * 2)
        if horizontal:
            gd.line([(i, 0), (i, SS)], fill=c + (255,))
        else:
            gd.line([(0, i), (SS, i)], fill=c + (255,))
    img.paste(grad, (0, 0), mask)
    return grad


def new_layer():
    return Image.new("L", (SS, SS), 0)


def paste_color(img, mask, color):
    img.paste(Image.new("RGBA", (SS, SS), color + (255,)), (0, 0), mask)


def draw_layer(draw_fn):
    m = new_layer()
    draw_fn(ImageDraw.Draw(m))
    return m


# ---------------------------------------------------------------- Bane
def make_bane():
    img = Image.new("RGBA", (SS, SS), (0, 0, 0, 0))
    # red sunburst behind the black hand
    rays = new_layer()
    rd = ImageDraw.Draw(rays)
    cx, cy = 32.0, 32.5
    n = 12
    for k in range(n):
        ang = math.radians(k * (360.0 / n) - 90)
        long = (k % 2 == 0)
        r_out = 29.5 if long else 25.0
        half = math.radians(7.0 if long else 5.0)
        pts = []
        for a, r in ((ang - half, 15.5), (ang, r_out), (ang + half, 15.5)):
            pts.append(((cx + math.cos(a) * r) * S, (cy + math.sin(a) * r) * S))
        rd.polygon(pts, fill=255)
    # slightly soft red glow ring behind hand
    rd.ellipse([(cx - 21) * S, (cy - 21) * S, (cx + 21) * S, (cy + 21) * S], fill=255)
    paste_color(img, rays, RED_D)
    # inner brighter rays
    rays2 = new_layer()
    r2 = ImageDraw.Draw(rays2)
    for k in range(n):
        ang = math.radians(k * (360.0 / n) - 90)
        long = (k % 2 == 0)
        r_out = (28.0 if long else 23.5)
        half = math.radians(2.6 if long else 1.8)
        pts = []
        for a, r in ((ang - half, 16.5), (ang, r_out), (ang + half, 16.5)):
            pts.append(((cx + math.cos(a) * r) * S, (cy + math.sin(a) * r) * S))
        r2.polygon(pts, fill=255)
    # mask inner rays to outside hand center
    r2d = ImageDraw.Draw(rays2)
    r2d.ellipse([(cx - 16) * S, (cy - 16) * S, (cx + 16) * S, (cy + 16) * S], fill=0)
    paste_color(img, rays2, RED)
    # even brighter core streaks
    rays3 = new_layer()
    r3 = ImageDraw.Draw(rays3)
    for k in range(n):
        ang = math.radians(k * (360.0 / n) - 90)
        if k % 2 == 0:
            half = math.radians(0.9)
            pts = []
            for a, r in ((ang - half, 19), (ang, 27.0), (ang + half, 19)):
                pts.append(((cx + math.cos(a) * r) * S, (cy + math.sin(a) * r) * S))
            r3.polygon(pts, fill=255)
    r3d = ImageDraw.Draw(rays3)
    r3d.ellipse([(cx - 17) * S, (cy - 17) * S, (cx + 17) * S, (cy + 17) * S], fill=0)
    paste_color(img, rays3, RED_L)

    # ---- hand silhouette mask
    hand = new_layer()
    hd = ImageDraw.Draw(hand)
    # forearm / cuff
    hd.polygon(P((26, 64), (38, 64), (42, 50), (22, 50)), fill=255)
    # flared cuff plate
    hd.polygon(P((20.5, 54), (43.5, 54), (41.5, 49), (22.5, 49)), fill=255)
    # palm
    hd.rounded_rectangle([22.0 * S, 31.5 * S, 42.0 * S, 52.0 * S], radius=3.2 * S, fill=255)
    # thumb (right hand palm out -> thumb on viewer's left)
    hd.line([(24.0 * S, 45.0 * S), (18.8 * S, 37.5 * S)], fill=255, width=int(5.4 * S))
    hd.ellipse([16.2 * S, 32.5 * S, 22.6 * S, 40.2 * S], fill=255)
    # four fingers together
    fingers = [
        (23.0, 27.2, 15.2, 33.0),  # index
        (27.2, 31.6, 11.8, 33.0),  # middle
        (31.6, 36.0, 12.8, 33.0),  # ring
        (36.0, 40.4, 16.4, 33.0),  # pinky
    ]
    for x0, x1, top, bot in fingers:
        hd.rounded_rectangle([x0 * S, top * S, x1 * S, bot * S], radius=2.1 * S, fill=255)
    # outline / backing
    om = outline_mask(hand, 1.15)
    paste_color(img, om, INK)
    # dark iron base gradient
    paste_grad(img, hand, (54, 54, 58), (18, 18, 21), horizontal=True)
    # re-mask the cuff/wrist slightly darker
    cuff = draw_layer(lambda d: (
        d.polygon(P((26, 64), (38, 64), (42, 50), (22, 50)), fill=255)
    ))
    # hand outline black is already there; add internal rim lights & details
    dr = ImageDraw.Draw(img)

    def lw(pts, color, width, alpha=255):
        dr.line(P(*pts), fill=color + (alpha,), width=max(1, int(round(width * S))), joint="curve")

    # left/top rim lights on fingers
    lw([(23.6, 30.5), (23.6, 17.0)], (176, 173, 164), 1.15)
    lw([(27.7, 30.5), (27.7, 14.0)], (150, 147, 140), 0.95)
    lw([(32.1, 30.5), (32.1, 15.0)], (132, 130, 124), 0.9)
    lw([(36.5, 30.5), (36.5, 18.6)], (104, 102, 98), 0.85)
    # fingertips highlights
    for x0, x1, top, bot in fingers:
        xm = (x0 + x1) / 2
        lw([(x0 + 0.9, top + 2.2), (xm, top + 0.4), (x1 - 0.8, top + 2.0)], (214, 211, 202), 1.0)
    # finger grooves
    for gx in (27.2, 31.6, 36.0):
        lw([(gx, 13.6 if abs(gx - 29.4) < 1 else 15.4), (gx, 31.5)], (6, 6, 7), 0.95)
    # knuckle crease arcs
    for gx in (25.1, 29.4, 33.8, 38.2):
        lw([(gx - 1.1, 25.8), (gx, 26.6), (gx + 1.1, 25.8)], (86, 85, 84), 0.75)
    # thumb rim
    lw([(18.4, 36.4), (17.4, 39.5), (19.0, 42.8), (21.4, 45.4)], (202, 198, 188), 1.05)
    lw([(20.8, 37.9), (23.4, 42.4)], (64, 64, 66), 0.8)
    # palm left highlight
    lw([(23.0, 32.5), (22.9, 46.5)], (156, 153, 145), 1.0)
    # cuff plates
    dr.polygon(P((20.5, 54), (43.5, 54), (41.5, 49), (22.5, 49)), fill=(47, 47, 51, 255))
    lw([(20.8, 53.6), (43.2, 53.6)], (172, 169, 160), 0.9)
    lw([(22.8, 49.6), (41.2, 49.6)], (24, 24, 27), 1.0)
    lw([(24.2, 50.5), (21.0, 54.0)], (130, 128, 122), 0.8)
    # cuff studs
    for sx in (26.0, 32.0, 38.0):
        dr.ellipse([(sx - 1.05) * S, (51.2 - 1.05) * S, (sx + 1.05) * S, (51.2 + 1.05) * S],
                   fill=(178, 175, 166, 255))
        dr.ellipse([(sx - 0.45) * S, (51.0 - 0.45) * S, (sx + 0.45) * S, (51.0 + 0.45) * S],
                   fill=(60, 60, 64, 255))
    # palm rift / bane rune: crimson slit
    dr.polygon(P((32, 34.2), (35.2, 39.4), (32, 46.0), (28.8, 39.4)), fill=(40, 4, 6, 255))
    dr.polygon(P((32, 35.4), (34.2, 39.4), (32, 44.4), (29.8, 39.4)), fill=(166, 16, 16, 255))
    dr.polygon(P((32, 36.8), (33.3, 39.4), (32, 42.6), (30.7, 39.4)), fill=(245, 58, 38, 255))
    dr.line(P((32, 37.3), (32, 42.0)), fill=(255, 145, 92, 255), width=int(1.3 * S))
    # glow halo around rune
    glow = Image.new("RGBA", (SS, SS), (0, 0, 0, 0))
    gdr = ImageDraw.Draw(glow)
    gdr.ellipse([27.5 * S, 35.0 * S, 36.5 * S, 43.8 * S], fill=(220, 30, 22, 38))
    img.alpha_composite(glow)
    return img.resize((W, H), Image.LANCZOS)


# ---------------------------------------------------------------- Myrkul
def make_myrkul():
    img = Image.new("RGBA", (SS, SS), (0, 0, 0, 0))

    # black triangle with beveled edge
    tri_pts = [(32, 4.0), (58.0, 56.0), (6.0, 56.0)]
    tri = new_layer()
    td = ImageDraw.Draw(tri)
    td.polygon(P(*tri_pts), fill=255)
    # round vertices a bit
    for x, y in tri_pts:
        td.ellipse([(x - 2.2) * S, (y - 2.2) * S, (x + 2.2) * S, (y + 2.2) * S], fill=255)
    paste_color(img, outline_mask(tri, 1.0), INK)
    paste_color(img, tri, (112, 110, 104))
    # inner black triangle
    inner_pts = [(32, 8.1), (53.1, 52.6), (10.9, 52.6)]
    inner = new_layer()
    idr = ImageDraw.Draw(inner)
    idr.polygon(P(*inner_pts), fill=255)
    for x, y in inner_pts:
        idr.ellipse([(x - 1.6) * S, (y - 1.6) * S, (x + 1.6) * S, (y + 1.6) * S], fill=255)
    paste_grad(img, inner, (39, 39, 43), (13, 13, 15), horizontal=False)

    # bevel highlights on triangle edges
    dr = ImageDraw.Draw(img)

    def lw(pts, color, width):
        dr.line(P(*pts), fill=color + (255,), width=max(1, int(round(width * S))), joint="curve")

    lw([(32, 5.3), (8.0, 54.6)], (206, 203, 194), 0.85)
    lw([(32, 5.3), (56.0, 54.6)], (88, 86, 82), 0.8)
    lw([(8.0, 55.1), (56.0, 55.1)], (142, 139, 132), 0.7)
    # corner rivets
    for rx, ry in ((32, 8.8), (51.0, 52.1), (13.0, 52.1)):
        dr.ellipse([(rx - 1.25) * S, (ry - 1.25) * S, (rx + 1.25) * S, (ry + 1.25) * S],
                   fill=(188, 185, 176, 255))
        dr.ellipse([(rx - 0.55) * S, (ry - 0.65) * S, (rx + 0.55) * S, (ry + 0.45) * S],
                   fill=(42, 42, 45, 255))

    # ---- skull mask (cranium + jaw)
    skull = new_layer()
    sd = ImageDraw.Draw(skull)
    sd.ellipse([21.5 * S, 17.2 * S, 42.5 * S, 39.4 * S], fill=255)
    # cheekbones / temples
    sd.ellipse([22.6 * S, 28.0 * S, 30.4 * S, 36.8 * S], fill=255)
    sd.ellipse([33.6 * S, 28.0 * S, 41.4 * S, 36.8 * S], fill=255)
    # jaw
    sd.rounded_rectangle([26.0 * S, 34.0 * S, 38.0 * S, 47.8 * S], radius=3.0 * S, fill=255)
    sd.ellipse([27.4 * S, 41.6 * S, 36.6 * S, 49.3 * S], fill=255)

    paste_color(img, outline_mask(skull, 1.05), INK)
    paste_grad(img, skull, (247, 244, 234), (190, 185, 174), horizontal=True, c2=(112, 108, 100))
    # subtle form shading clipped to skull
    sh = Image.new("RGBA", (SS, SS), (0, 0, 0, 0))
    shd = ImageDraw.Draw(sh)
    shd.ellipse([31.0 * S, 19.5 * S, 43.0 * S, 39.0 * S], fill=(80, 77, 71, 72))
    shd.ellipse([25.0 * S, 34.5 * S, 39.5 * S, 48.5 * S], fill=(70, 67, 62, 58))
    sh.alpha_composite(Image.composite(sh, Image.new("RGBA", (SS, SS), (0, 0, 0, 0)), skull))
    img.alpha_composite(sh)

    dr = ImageDraw.Draw(img)

    def ell(cx, cy, rx, ry, color):
        dr.ellipse([(cx - rx) * S, (cy - ry) * S, (cx + rx) * S, (cy + ry) * S], fill=color + (255,))

    # eye sockets
    ell(27.9, 30.8, 3.25, 3.75, (12, 12, 13))
    ell(36.1, 30.8, 3.25, 3.75, (12, 12, 13))
    # socket upper rims (brow shadow)
    lw([(24.1, 28.5), (27.8, 27.2), (31.4, 28.7)], (76, 73, 68), 0.9)
    lw([(32.6, 28.7), (36.2, 27.2), (39.9, 28.5)], (76, 73, 68), 0.9)
    # tiny cold crimson embers deep in sockets
    ell(27.9, 31.6, 1.15, 1.0, (120, 16, 16))
    ell(36.1, 31.6, 1.15, 1.0, (120, 16, 16))
    ell(27.9, 31.8, 0.5, 0.5, (226, 62, 40))
    ell(36.1, 31.8, 0.5, 0.5, (226, 62, 40))
    # nasal cavity
    dr.polygon(P((32, 33.2), (34.5, 37.4), (32.2, 38.0), (31.9, 36.8), (29.6, 37.4)),
               fill=(14, 14, 15, 255))
    # cheek hollows
    lw([(24.0, 33.8), (26.2, 36.0), (27.6, 37.8)], (126, 122, 113), 0.85)
    lw([(40.0, 33.8), (37.8, 36.0), (36.4, 37.8)], (126, 122, 113), 0.85)
    # mouth line and teeth
    lw([(28.0, 42.2), (32.0, 42.8), (36.0, 42.2)], (36, 34, 31), 1.0)
    for tx in (29.6, 32.0, 34.4):
        lw([(tx, 42.6), (tx, 47.0)], (72, 69, 64), 0.7)
    lw([(28.0, 46.8), (32.0, 47.3), (36.0, 46.8)], (96, 92, 85), 0.75)
    # brow / cranium highlight
    lw([(23.8, 24.0), (26.6, 20.4), (31.0, 18.5)], (255, 253, 245), 1.25)
    # hairline cracks
    lw([(34.6, 18.6), (35.6, 21.6), (34.8, 23.8), (36.4, 26.2)], (106, 102, 94), 0.7)
    lw([(31.2, 22.6), (32.2, 24.7), (31.4, 26.3)], (122, 118, 109), 0.6)
    lw([(27.0, 38.4), (28.3, 40.8)], (150, 146, 136), 0.6)
    return img.resize((W, H), Image.LANCZOS)


# ---------------------------------------------------------------- Jergal
def make_jergal():
    img = Image.new("RGBA", (SS, SS), (0, 0, 0, 0))
    dr = ImageDraw.Draw(img)

    # ---- skull (behind scroll)
    skull = new_layer()
    sd = ImageDraw.Draw(skull)
    sd.ellipse([20.8 * S, 6.6 * S, 43.2 * S, 31.4 * S], fill=255)
    sd.ellipse([22.4 * S, 20.0 * S, 29.8 * S, 32.0 * S], fill=255)
    sd.ellipse([34.2 * S, 20.0 * S, 41.6 * S, 32.0 * S], fill=255)
    # jaw / chin (will be partly covered by scroll)
    sd.rounded_rectangle([24.2 * S, 28.0 * S, 39.8 * S, 50.0 * S], radius=3.6 * S, fill=255)
    sd.ellipse([26.2 * S, 43.0 * S, 37.8 * S, 53.0 * S], fill=255)
    paste_color(img, outline_mask(skull, 1.05), INK)
    paste_grad(img, skull, (250, 247, 238), (192, 187, 175), horizontal=True, c2=(110, 106, 98))
    sh = Image.new("RGBA", (SS, SS), (0, 0, 0, 0))
    shd = ImageDraw.Draw(sh)
    shd.ellipse([31.5 * S, 9.0 * S, 44.0 * S, 31.0 * S], fill=(78, 75, 69, 70))
    shd.ellipse([26.0 * S, 40.0 * S, 40.0 * S, 53.0 * S], fill=(66, 63, 58, 62))
    sh.alpha_composite(Image.composite(sh, Image.new("RGBA", (SS, SS), (0, 0, 0, 0)), skull))
    img.alpha_composite(sh)
    dr = ImageDraw.Draw(img)

    def ell(cx, cy, rx, ry, color):
        dr.ellipse([(cx - rx) * S, (cy - ry) * S, (cx + rx) * S, (cy + ry) * S], fill=color + (255,))

    def lw(pts, color, width):
        dr.line(P(*pts), fill=color + (255,), width=max(1, int(round(width * S))), joint="curve")

    # eye sockets
    ell(27.5, 20.4, 3.15, 3.65, (11, 11, 12))
    ell(36.5, 20.4, 3.15, 3.65, (11, 11, 12))
    # brow shadows
    lw([(23.6, 18.2), (27.4, 16.8), (31.0, 18.4)], (74, 71, 66), 0.85)
    lw([(33.0, 18.4), (36.6, 16.8), (40.4, 18.2)], (74, 71, 66), 0.85)
    # very faint ember in eyes
    ell(27.5, 21.1, 1.0, 0.85, (104, 14, 14))
    ell(36.5, 21.1, 1.0, 0.85, (104, 14, 14))
    ell(27.5, 21.2, 0.42, 0.42, (214, 54, 34))
    ell(36.5, 21.2, 0.42, 0.42, (214, 54, 34))
    # nasal cavity
    dr.polygon(P((32, 22.6), (34.4, 26.8), (32.2, 27.4), (31.9, 26.2), (29.6, 26.8)),
               fill=(14, 14, 15, 255))
    # cranium highlight & cracks
    lw([(23.4, 14.0), (26.2, 10.6), (30.6, 8.6)], (255, 253, 245), 1.2)
    lw([(34.2, 8.8), (35.3, 11.7), (34.5, 14.0), (36.0, 16.2)], (108, 104, 96), 0.65)
    lw([(25.2, 27.0), (26.6, 29.4)], (144, 140, 130), 0.55)

    # ---- scroll across the mouth
    # back rolled ends
    for cx0, flip in ((10.0, False), (54.0, True)):
        sc_roll = new_layer()
        rd = ImageDraw.Draw(sc_roll)
        rd.rounded_rectangle([(cx0 - 3.4) * S, 33.8 * S, (cx0 + 3.4) * S, 48.0 * S],
                             radius=3.1 * S, fill=255)
        paste_color(img, outline_mask(sc_roll, 0.95), INK)
        paste_grad(img, sc_roll, (245, 241, 228), (196, 190, 173), horizontal=(not flip))
        # curl spiral
        dr.arc([(cx0 - 2.4) * S, 35.2 * S, (cx0 + 2.4) * S, 40.4 * S], 180, 360,
               fill=(103, 98, 88, 255), width=int(0.85 * S))
        dr.arc([(cx0 - 1.2) * S, 36.5 * S, (cx0 + 1.4) * S, 39.7 * S], 200, 400,
               fill=(103, 98, 88, 255), width=int(0.7 * S))
        dr.line([((cx0 + (-1.7 if not flip else 1.7)) * S, 36.3 * S),
                 ((cx0 + (-1.7 if not flip else 1.7)) * S, 46.8 * S)],
                fill=(130, 125, 113, 255), width=int(0.7 * S))
    # main sheet
    sheet = new_layer()
    shd = ImageDraw.Draw(sheet)
    shd.rounded_rectangle([9.6 * S, 36.2 * S, 54.4 * S, 46.4 * S], radius=1.6 * S, fill=255)
    paste_color(img, outline_mask(sheet, 0.95), INK)
    paste_grad(img, sheet, (242, 238, 224), (213, 207, 190), horizontal=False, c2=(154, 148, 132))
    # sheet edge lines
    dr = ImageDraw.Draw(img)
    lw([(11.4, 37.4), (53.0, 37.4)], (252, 249, 238), 0.7)
    lw([(11.4, 45.6), (53.0, 45.6)], (122, 116, 103), 0.65)
    # faint script scratches
    for i, ly in enumerate((39.0, 40.5, 42.0, 43.5)):
        x0 = 14.0 + (i % 2) * 0.8
        x1 = 41.5 - (i % 2) * 2.2
        lw([(x0, ly), (x0 + 4.0, ly - 0.25), (x0 + 8.2, ly + 0.15), (x0 + 12.0, ly - 0.15),
            (x0 + 16.2, ly + 0.1), (x0 + 20.2, ly - 0.2), (x1, ly)], (112, 107, 96), 0.5)
    # ---- upper teeth biting over scroll top
    for i in range(6):
        tx = 25.6 + i * 2.12
        tooth = new_layer()
        td = ImageDraw.Draw(tooth)
        td.rounded_rectangle([tx * S, 32.3 * S, (tx + 1.86) * S, 38.0 * S],
                             radius=0.8 * S, fill=255)
        paste_color(img, outline_mask(tooth, 0.6), (24, 23, 22))
        paste_grad(img, tooth, (252, 249, 238), (196, 191, 177), horizontal=True)
    # ---- lower jaw / chin visible below scroll
    jaw = new_layer()
    jd = ImageDraw.Draw(jaw)
    jd.ellipse([24.6 * S, 45.8 * S, 39.4 * S, 54.0 * S], fill=255)
    paste_color(img, outline_mask(jaw, 0.95), INK)
    paste_grad(img, jaw, (232, 228, 215), (146, 141, 130), horizontal=True, c2=(96, 92, 84))
    # lower teeth biting over scroll bottom
    for i in range(6):
        tx = 26.4 + i * 1.95
        tooth = new_layer()
        td = ImageDraw.Draw(tooth)
        td.rounded_rectangle([tx * S, 43.4 * S, (tx + 1.7) * S, 48.9 * S],
                             radius=0.5 * S, fill=255)
        paste_color(img, outline_mask(tooth, 0.55), (24, 23, 22))
        paste_grad(img, tooth, (242, 238, 225), (172, 167, 154), horizontal=True)
    # chin highlight
    dr = ImageDraw.Draw(img)
    lw([(27.4, 50.0), (31.8, 51.0), (36.4, 50.0)], (245, 241, 229), 0.8)

    # ---- red wax seal + ribbons on right of scroll
    # ribbons hanging down
    rib = new_layer()
    rd = ImageDraw.Draw(rib)
    rd.polygon(P((45.8, 46.8), (49.2, 46.8), (50.0, 57.0), (47.4, 54.6), (45.0, 57.2)), fill=255)
    paste_color(img, outline_mask(rib, 0.65), (34, 4, 6))
    paste_grad(img, rib, (128, 14, 16), (86, 8, 10), horizontal=False)
    # seal disc
    seal = new_layer()
    sdw = ImageDraw.Draw(seal)
    sdw.ellipse([42.2 * S, 38.8 * S, 52.0 * S, 48.6 * S], fill=255)
    paste_color(img, outline_mask(seal, 0.85), (30, 4, 5))
    paste_color(img, seal, (154, 18, 18))
    dr = ImageDraw.Draw(img)
    dr.ellipse([43.4 * S, 40.0 * S, 50.8 * S, 47.4 * S], fill=(186, 26, 22, 255))
    dr.arc([43.4 * S, 40.0 * S, 50.8 * S, 47.4 * S], 195, 310, fill=(246, 78, 54, 255), width=int(0.9 * S))
    dr.arc([43.4 * S, 40.0 * S, 50.8 * S, 47.4 * S], 20, 140, fill=(90, 8, 10, 255), width=int(0.8 * S))
    # small skull/jergal seal emblem: tiny quill-like rune
    dr.line(P((46.2, 45.8), (48.4, 42.2)), fill=(252, 222, 190, 255), width=int(1.0 * S))
    dr.polygon(P((48.0, 42.0), (49.8, 41.2), (48.9, 43.1)), fill=(252, 222, 190, 255))
    dr.ellipse([45.0 * S, 45.0 * S, 46.2 * S, 46.2 * S], fill=(252, 222, 190, 255))
    return img.resize((W, H), Image.LANCZOS)


def quantize_frames(icons):
    """多帧共用一张 256 色调色板；索引 0 保留为透明。"""
    n = len(icons)
    sheet = Image.new("RGB", (W, H * n))
    alphas = []
    for i, img in enumerate(icons):
        rgba = img.convert("RGBA")
        alphas.append(rgba.getchannel("A").point(lambda v: 255 if v >= 110 else 0))
        sheet.paste(rgba.convert("RGB"), (0, i * H))
    q = sheet.quantize(colors=255, method=Image.MEDIANCUT, dither=Image.NONE)
    qpal = q.getpalette()
    if len(qpal) < 768:
        qpal = qpal + [0] * (768 - len(qpal))
    idx = list(q.getdata())
    out = []
    for i in range(n):
        amask = list(alphas[i].getdata())
        base = i * W * H
        out.append([0 if amask[k] == 0 else idx[base + k] + 1 for k in range(W * H)])
    pal = [(0, 0, 0)]
    for i in range(255):
        pal.append((qpal[i * 3], qpal[i * 3 + 1], qpal[i * 3 + 2]))
    return out, pal


def write_bam_multi(path, icons):
    n = len(icons)
    frames_px, pal = quantize_frames(icons)
    frame_off = 0x18
    cycle_off = frame_off + n * 12
    pal_off = cycle_off + 4
    lut_off = pal_off + 1024
    data_off = lut_off + n * 2

    buf = bytearray()
    buf += b"BAM " + b"V1  "
    buf += struct.pack("<HBB", n, 1, 0)
    buf += struct.pack("<III", frame_off, pal_off, lut_off)
    for i in range(n):
        # 与原版 GUIDIFFS / 其他 UI 图标 BAM 一致：frame center 填 0,0
        buf += struct.pack("<HHhhI", W, H, 0, 0,
                           0x80000000 | (data_off + i * W * H))
    buf += struct.pack("<HH", n, 0)
    for r, g, b in pal:
        buf += bytes((b, g, r, 0 if (r, g, b) == (0, 0, 0) else 255))
    for i in range(n):
        buf += struct.pack("<H", i)
    for px in frames_px:
        buf += bytes(px)

    body = zlib.compress(bytes(buf), 9)
    blob = b"BAMC" + b"V1  " + struct.pack("<I", len(buf)) + body
    with open(path, "wb") as f:
        f.write(blob)
    return len(blob), len(buf)


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out_path = os.path.join(root, "gsExpandedLegacy", "bam", "GSELEGDF.BAM")
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    preview = None
    if "--preview" in sys.argv:
        preview = sys.argv[sys.argv.index("--preview") + 1]

    icons = [make_bane(), make_myrkul(), make_jergal()]
    size, raw = write_bam_multi(out_path, icons)
    print("%s: %d -> %d bytes" % (out_path, raw, size))

    if preview:
        sheet = Image.new("RGBA", (W * len(icons) * 4 + 32, H * 4 + 32), (45, 38, 30, 255))
        for i, im in enumerate(icons):
            sheet.alpha_composite(im.resize((W * 4, H * 4), Image.NEAREST), (i * W * 4 + 8, 8))
        sheet.save(preview)
        print("wrote preview", preview)


if __name__ == "__main__":
    main()
