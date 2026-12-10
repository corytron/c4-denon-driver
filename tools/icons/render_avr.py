#!/usr/bin/env python3
"""Render RealAVR's icons on the GPU: the Denon AVR-X2600H as a crisp low-poly figure (docs/icons-design.md, #38).

The model is numbers (icons-design §4.2): Denon's published size and the front panel's layout as read off the line
drawing of Denon's online manual. Each size is its own build of the model (§4.4). It is projected and flat-shaded in
numpy, and every polygon is rasterized on the GPU by gpu_toolkit.render (supersampled, box-averaged), under
gpu_toolkit.gpu.acquire(); on the CPU only when the card is busy. Four proxies x seven sizes = 28 PNGs, committed
under src/realavr_x2600h/www/icons/ and checked by tools/tests/test_icons.py; tools/build.sh only packages them.

Run with the gpu-toolkit's venv (numpy, torch, Pillow), by hand, when the art changes:

    ~/projects/gpu-toolkit/.venv/bin/python tools/icons/render_avr.py            render all 28 files
    ~/projects/gpu-toolkit/.venv/bin/python tools/icons/render_avr.py --check    write nothing; exit 1 if any differs
    ~/projects/gpu-toolkit/.venv/bin/python tools/icons/render_avr.py --sheet build/icons-sheet.png
"""
import argparse
import math
import os
import struct
import sys
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
WWW = ROOT / "src" / "realavr_x2600h" / "www"
GPU_TOOLKIT = Path(os.environ.get("GPU_TOOLKIT", "~/projects/gpu-toolkit")).expanduser()
JOBS = int(os.environ.get("JOBS", os.cpu_count() or 8))
NEED_MB = 2000

PAIR = (16, 32)
NAV = (70, 90, 300, 512, 1024)
SIZES = PAIR + NAV
# proxy -> (pair file stem, Navigator folder); icons-design §2
PROXIES = {
    "receiver": ("realavr_x2600h", "device"),
    "tuner": ("realavr_tuner", "tuner"),
    "heos": ("realavr_heos", "heos"),
    "bluetooth": ("realavr_bluetooth", "bluetooth"),
}


def rel_path(proxy, size):
    stem, folder = PROXIES[proxy]
    if size == 16:
        return f"icons/devices_sm/{stem}_16.png"
    if size == 32:
        return f"icons/devices_lg/{stem}_32.png"
    return f"icons/{folder}/experience_{size}.png"


# ---------------------------------------------------------------- the receiver (mm), icons-design §4.2
W, D = 434.0, 339.0
BODY_H, FOOT_H = 147.0, 20.0
CHAMFER = 4.0
SOURCE_KNOB = (53.0, 53.0, 29.0, 25.5, 22.0)  # x, y, collar r, knob r, proud
VOLUME_KNOB = (386.0, 54.0, 35.5, 31.5, 26.0)
POWER = (53.0, 126.0, 7.5, 3.0)
LED = (53.0, 107.0, 1.6)
PANEL = (99.0, 23.0, 338.0, 147.0)
DISPLAY = (133.0, 32.0, 305.0, 62.0)
SENSOR = (115.0, 46.0, 8.0)
BUTTONS = (100.0, 71.0, 336.0, 79.0, 10, 0.8, 1.5)
PHONES = (124.0, 126.0, 6.0)
MIC = (149.0, 126.0, 3.2)
HDMI = (287.0, 126.0, 16.5, 5.5)
USB = (312.0, 126.0, 14.5, 6.0)
FEET_X = ((14.0, 76.0), (358.0, 420.0))
FEET_Z = ((-14.0, -84.0), (-239.0, -309.0))

# levels of detail, icons-design §4.4
LEVELS = {
    16: dict(view="front", pitch=6, segs=8, knob=1.6, tall=1.3, detail=0, ss=16),
    32: dict(view="front", pitch=8, segs=10, knob=1.3, tall=1.2, detail=1, ss=16),
    70: dict(view="3q", segs=12, knob=1.12, tall=1.0, detail=2, lattice=(4, 2, 0, 0), ss=16),
    90: dict(view="3q", segs=12, knob=1.08, tall=1.0, detail=2, lattice=(4, 2, 0, 0), ss=16),
    300: dict(view="3q", segs=16, knob=1.0, tall=1.0, detail=3, lattice=(8, 4, 4, 2), ss=16),
    512: dict(view="3q", segs=20, knob=1.0, tall=1.0, detail=3, lattice=(8, 4, 4, 2), ss=16),
    1024: dict(view="3q", segs=24, knob=1.0, tall=1.0, detail=3, lattice=(8, 4, 4, 2), ss=8),
}
YAW, PITCH, CAM_DIST = 16.0, 13.0, 2200.0

# materials: ramps between two sRGB colours (§4.3), or a fixed colour
RAMPS = {
    "body": ("#303338", "#767b84"),
    "face": ("#1c1e21", "#41454b"),
    # the knobs of the pair only: lifted, so two round shapes still read at 3 px across (icons-design §4.4)
    "knob": ("#4a4e56", "#a3a8b1"),
}
FIXED = {
    "glass": "#0b0e12", "hole": "#08090a", "seg": "#bfe6ff", "seg_dim": "#6fa8cc", "led": "#46d36a",
    "badge_rim": "#1d2024", "badge": "#eef0f3", "glyph": "#1d2024",
}


def _norm(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


KEY = _norm((-0.60, 0.76, 0.18))
FILL = _norm((0.95, 0.30, -0.05))
SKY = np.array([0.0, 1.0, 0.0])


def _hex(c):
    c = c.lstrip("#")
    return np.array([int(c[i:i + 2], 16) for i in (0, 2, 4)], float)


def _shade(material, n_cam, lift=0.0):
    if material in FIXED:
        return FIXED[material]
    t = 0.06 + 0.92 * max(0.0, n_cam @ KEY) + 0.14 * max(0.0, n_cam @ FILL) + 0.04 * max(0.0, n_cam @ SKY)
    t = min(1.0, max(0.0, t + lift))
    lo, hi = (_hex(c) for c in RAMPS[material])
    return "#%02x%02x%02x" % tuple(int(round(v)) for v in lo + (hi - lo) * t)


# ---------------------------------------------------------------- geometry
class Model:
    """Faces grouped into objects; each object is drawn after the ones before it (painter's order by object),
    and inside an object its visible faces far to near. Every object is convex or a flat decal, so back-face
    culling plus that order is exact for this model."""

    def __init__(self, lv):
        self.lv = lv
        self.tall = lv["tall"]
        self.objects = []  # list of (faces, cull); face = (pts3 [N,3], material, shading normal or None)

    # front coordinates: x from the left edge, y down from the top of the front panel -> world
    def fx(self, x):
        return x - W / 2

    def fy(self, y):
        return FOOT_H + (BODY_H - y) * self.tall

    def add(self, faces, cull=True):
        """A convex object: its faces back-face culled and drawn far to near. cull=False: a flat decal, drawn
        in the order given (its pieces lie in one plane, so depth says nothing about which is on top)."""
        self.objects.append((faces, cull))


def _ngon(cx, cy, r, n, phase=0.5):
    a = (np.arange(n) + phase) * 2 * math.pi / n
    return np.column_stack([cx + r * np.cos(a), cy + r * np.sin(a)])


def _prism(outline_xy, z0, z1, material):
    """A convex prism along z from the 2D outline (world x, y): front cap at z1, sides."""
    pts = np.asarray(outline_xy, float)
    if _area(pts) < 0:
        pts = pts[::-1]
    n = len(pts)
    faces = [(np.column_stack([pts, np.full(n, z1)]), material, None)]
    for i in range(n):
        a, b = pts[i], pts[(i + 1) % n]
        faces.append((np.array([[a[0], a[1], z0], [b[0], b[1], z0], [b[0], b[1], z1], [a[0], a[1], z1]]),
            material, None))
    return faces


def _area(p):
    return 0.5 * np.sum(p[:, 0] * np.roll(p[:, 1], -1) - np.roll(p[:, 0], -1) * p[:, 1])


def _decal(outline_xy, z, material, normal=(0, 0, 1)):
    pts = np.asarray(outline_xy, float)
    return [(np.column_stack([pts, np.full(len(pts), z)]), material, np.asarray(normal, float))]


def _rect(x0, y0, x1, y1):
    return np.array([[x0, y0], [x1, y0], [x1, y1], [x0, y1]], float)


def _lattice(corner, u, v, nu, nv, material, crown, out):
    """A planar face (corner + s*u + t*v, s, t in [0, 1]) cut into nu x nv cells of two triangles each, the cut
    mirrored about the face's middle in u (AWOL R22). Shading normals come from a pillow of height CROWN along
    OUT, so neighbouring triangles differ like a cut stone's (AWOL R25); the geometry itself stays flat."""
    corner, u, v, out = (np.asarray(a, float) for a in (corner, u, v, out))
    faces = []

    def P(i, j):
        return corner + u * (i / nu) + v * (j / nv)

    def bump(i, j):
        s, t = i / nu, j / nv
        return crown * (1 - (2 * s - 1) ** 2) * (1 - (2 * t - 1) ** 2) * (1.0 + 0.35 * ((i + j) % 2))

    def shading_normal(tri):
        q = [P(i, j) + out * bump(i, j) for i, j in tri]
        n = np.cross(q[1] - q[0], q[2] - q[0])
        n = _norm(n)
        return n if n @ out > 0 else -n

    for i in range(nu):
        for j in range(nv):
            left = i < nu / 2
            if (left and (j % 2 == 0)) or (not left and (j % 2 == 1)):
                tris = [((i, j), (i + 1, j), (i + 1, j + 1)), ((i, j), (i + 1, j + 1), (i, j + 1))]
            else:
                tris = [((i, j), (i + 1, j), (i, j + 1)), ((i + 1, j), (i + 1, j + 1), (i, j + 1))]
            for tri in tris:
                faces.append((np.array([P(*k) for k in tri]), material, shading_normal(tri)))
    return faces


def build(proxy, size):
    lv = LEVELS[size]
    m = Model(lv)
    hb = BODY_H * m.tall
    x0, x1 = -W / 2, W / 2
    y0, y1 = FOOT_H, FOOT_H + hb
    c = CHAMFER if lv["detail"] >= 2 else 0.0
    zb = -D
    # feet (drawn first: the chassis covers what it hides)
    for fx0, fx1 in FEET_X:
        for fz0, fz1 in FEET_Z:
            if lv["detail"] < 1 and fz0 < -100:
                continue
            m.add(_box(m.fx(fx0), m.fx(fx1), 0.0, FOOT_H + 1, fz1, fz0, "body"))
    # chassis: a box with a mitred bevel round the front face; top and right side as lattices. Every face carries
    # its outward normal, which orients it for culling (project)
    body = []
    lat = lv.get("lattice", (1, 1, 1, 1))
    body += _lattice((x0, y1, -c), (W, 0, 0), (0, 0, zb + c), lat[0], lat[1], "body",
        14.0 if lat[0] > 1 else 0.0, (0, 1, 0))  # top, front edge to back
    body += _lattice((x1, y0, -c), (0, hb, 0), (0, 0, zb + c), max(lat[2], 1), max(lat[3], 1), "body",
        9.0 if lat[2] > 1 else 0.0, (1, 0, 0))  # right side
    flat = [
        ([[x0, y0, -c], [x0, y1, -c], [x0, y1, zb], [x0, y0, zb]], (-1, 0, 0)),
        ([[x0, y0, -c], [x1, y0, -c], [x1, y0, zb], [x0, y0, zb]], (0, -1, 0)),
        ([[x0, y0, zb], [x1, y0, zb], [x1, y1, zb], [x0, y1, zb]], (0, 0, -1)),
    ]
    body += [(np.array(q, float), "body", np.array(n, float)) for q, n in flat]
    body.append((np.array([[x0 + c, y0 + c, 0], [x1 - c, y0 + c, 0], [x1 - c, y1 - c, 0], [x0 + c, y1 - c, 0]]),
        "face", np.array([0.0, 0.0, 1.0])))
    if c:
        bevel = [
            ([[x0 + c, y1 - c, 0], [x1 - c, y1 - c, 0], [x1, y1, -c], [x0, y1, -c]], (0, 1, 1)),
            ([[x1 - c, y0 + c, 0], [x1, y0, -c], [x1, y1, -c], [x1 - c, y1 - c, 0]], (1, 0, 1)),
            ([[x0 + c, y0 + c, 0], [x0 + c, y1 - c, 0], [x0, y1, -c], [x0, y0, -c]], (-1, 0, 1)),
            ([[x0, y0, -c], [x1, y0, -c], [x1 - c, y0 + c, 0], [x0 + c, y0 + c, 0]], (0, -1, 1)),
        ]
        body += [(np.array(q, float), "body", _norm(n)) for q, n in bevel]
    m.add(body)
    _front(m, lv)
    return m


def _box(x0, x1, y0, y1, z0, z1, material):
    return _prism(_rect(x0, y0, x1, y1), z0, z1, material) + [
        (np.array([[x0, y0, z0], [x0, y1, z0], [x1, y1, z0], [x1, y0, z0]]), material, None)]


def _front(m, lv):
    det = lv["detail"]
    segs = lv["segs"]
    eps = 0.05
    decals = []
    # the centre panel, recessed: drawn as a darker plane with a lit sill along its top and left edges
    px0, py0, px1, py1 = PANEL
    bottom = m.fy(py1) + (CHAMFER if det >= 2 else 0)
    decals += _decal(_rect(m.fx(px0), bottom, m.fx(px1), m.fy(py0)), eps, "face", (0, -0.25, 1))
    if det >= 2:
        sill = 1.6
        decals += _decal(_rect(m.fx(px0), m.fy(py0) - sill, m.fx(px1), m.fy(py0)), 2 * eps, "body", (0, -1, 0.35))
        decals += _decal(_rect(m.fx(px0), bottom, m.fx(px0) + sill, m.fy(py0)), 2 * eps, "body", (1, 0, 0.35))
    # display window and its lit segments
    dx0, dy0, dx1, dy1 = DISPLAY
    decals += _decal(_rect(m.fx(dx0), m.fy(dy1), m.fx(dx1), m.fy(dy0)), 3 * eps, "glass")
    decals += _segments(m, det, 4 * eps)
    if det >= 2:
        sx, sy, sr = SENSOR
        decals += _decal(_ngon(m.fx(sx), m.fy(sy), sr * m.tall, segs), 3 * eps, "glass")
    if det >= 2:
        for (hx, hy, hr) in (PHONES, MIC):
            decals += _decal(_ngon(m.fx(hx), m.fy(hy), hr, max(8, segs // 2)), 3 * eps, "hole")
        hx, hy, hw, hh = HDMI
        a, b = m.fx(hx), m.fy(hy)
        decals += _decal(np.array([[a - hw / 2, b + hh / 2], [a + hw / 2, b + hh / 2], [a + hw / 2, b - hh / 6],
            [a + hw / 2 - 2.2, b - hh / 2], [a - hw / 2 + 2.2, b - hh / 2], [a - hw / 2, b - hh / 6]]), 3 * eps, "hole")
        ux, uy, uw, uh = USB
        decals += _decal(_rect(m.fx(ux) - uw / 2, m.fy(uy) - uh / 2, m.fx(ux) + uw / 2, m.fy(uy) + uh / 2), 3 * eps,
            "hole")
    m.add(decals, cull=False)
    # the button row: ten raised keys (one band at 32 px)
    bx0, by0, bx1, by1, n, gap, proud = BUTTONS
    if det == 1:
        m.add(_prism(_rect(m.fx(bx0), m.fy(by1), m.fx(bx1), m.fy(by0)), 0, 1.0, "body"))
    elif det >= 2:
        w = (bx1 - bx0 - gap * (n - 1)) / n
        for i in range(n):
            a = bx0 + i * (w + gap)
            m.add(_prism(_rect(m.fx(a), m.fy(by1), m.fx(a + w), m.fy(by0)), 0, proud, "body"))
    # power button and indicator
    if det >= 1:
        px, py, pr, pp = POWER
        m.add(_prism(_ngon(m.fx(px), m.fy(py), pr * (1.25 if det == 1 else 1.0), max(8, segs // 2)), 0, pp, "body"))
    if det >= 2:
        lx, ly, lr = LED
        m.add(_decal(_ngon(m.fx(lx), m.fy(ly), lr, 8), eps, "led"), cull=False)
    # the knobs: a collar ring on the face, then the knob, a faceted cylinder with a dished cap
    for kx, ky, collar, kr, proud in (SOURCE_KNOB, VOLUME_KNOB):
        s = lv["knob"]
        cx, cy = m.fx(kx), m.fy(ky)
        m.add(_decal(_ngon(cx, cy, collar * s, segs), eps, "face", (0, 0.35, 1)), cull=False)
        material = "knob" if det <= 1 else "body"
        m.add(_prism(_ngon(cx, cy, kr * s, segs), 0, proud, material))
        if det >= 1:
            dish = _ngon(cx, cy, kr * s * 0.72, segs)
            m.add(_decal(dish, proud + eps, material, (0, -0.30, 1)), cull=False)


def _segments(m, det, z):
    """The display's lit segments: abstract bars, never characters (I6)."""
    dx0, dy0, dx1, dy1 = DISPLAY
    out = []
    if det <= 1:
        h = 28.0 if det == 0 else 14.0  # about one pixel at 16 and at 32 px
        cy = (dy0 + dy1) / 2
        x0, x1 = dx0 + 14, dx1 - 14
        return _decal(_rect(m.fx(x0), m.fy(cy + h / 2), m.fx(x1), m.fy(cy - h / 2)), z, "seg")
    if det == 2:
        out += _decal(_rect(m.fx(dx0 + 14), m.fy(dy0 + 13), m.fx(dx1 - 30), m.fy(dy0 + 7)), z, "seg")
        out += _decal(_rect(m.fx(dx0 + 14), m.fy(dy0 + 23), m.fx(dx0 + 100), m.fy(dy0 + 18)), z, "seg_dim")
        return out
    # two rows of blocks of a few fixed widths (a pattern, not text)
    widths = [9, 9, 9, 4, 9, 9, 9, 9, 4, 9, 9, 9]
    x = dx0 + 12
    for w in widths:
        if w > 4:
            out += _decal(_rect(m.fx(x), m.fy(dy0 + 14), m.fx(x + w - 2), m.fy(dy0 + 7)), z, "seg")
        x += w + 2.2
    x = dx0 + 12
    for w in (6, 6, 6, 6, 3, 6, 6, 6):
        if w > 3:
            out += _decal(_rect(m.fx(x), m.fy(dy0 + 23), m.fx(x + w - 1.5), m.fy(dy0 + 18.5)), z, "seg_dim")
        x += w + 1.8
    out += _decal(_rect(m.fx(dx1 - 48), m.fy(dy0 + 23), m.fx(dx1 - 14), m.fy(dy0 + 19.5)), z, "seg_dim")
    return out


# ---------------------------------------------------------------- camera, shading, framing
def _rotation(view, lv):
    if view == "front":
        yaw, pitch = 0.0, math.radians(lv["pitch"])
    else:
        yaw, pitch = math.radians(YAW), math.radians(PITCH)
    cy, sy, cp, sp = math.cos(yaw), math.sin(yaw), math.cos(pitch), math.sin(pitch)
    ry = np.array([[cy, 0, -sy], [0, 1, 0], [sy, 0, cy]])  # turns the right side toward the camera
    rx = np.array([[1, 0, 0], [0, cp, -sp], [0, sp, cp]])  # tips the top toward the camera
    return rx @ ry


def project(model, size):
    """Visible faces as 2D polygons (pixel units, y down) with colours, in drawing order, and the art's box."""
    lv = model.lv
    persp = lv["view"] != "front"
    R = _rotation(lv["view"], lv)
    centre = np.array([0.0, (FOOT_H + BODY_H * model.tall) / 2, -D / 2])
    polys = []
    for faces, cull in model.objects:
        items = []
        for pts, material, sn in faces:
            q = (pts - centre) @ R.T
            n_geo = np.cross(q[1] - q[0], q[2] - q[0])
            if np.linalg.norm(n_geo) < 1e-9:
                continue
            n_geo = _norm(n_geo)
            if sn is not None and n_geo @ (R @ sn) < 0:
                n_geo = -n_geo
            cen = q.mean(0)
            to_cam = (np.array([0, 0, CAM_DIST]) - cen) if persp else np.array([0, 0, 1.0])
            if cull and n_geo @ to_cam <= 1e-9:
                continue
            n_cam = _norm(R @ sn) if sn is not None else n_geo
            if persp:
                k = CAM_DIST / (CAM_DIST - q[:, 2])
                xy = np.column_stack([q[:, 0] * k, q[:, 1] * k])
            else:
                xy = q[:, :2].copy()
            items.append((cen[2], xy, _shade(material, n_cam)))
        if cull:
            items.sort(key=lambda it: it[0])
        polys += [(xy, col) for _, xy, col in items]
    allxy = np.vstack([xy for xy, _ in polys])
    shade = []
    if persp:
        # the contact shadow (AWOL R17): rounded footprints on the ground, black, each wider and fainter
        for grow, op in SHADOW:
            # widest at the front, where the feet stand; sideways it grows by under a third as much, so the 96 %
            # frame keeps the border clear (AWOL R18)
            ring = _rounded_rect(-W / 2 + 8 - grow * 0.3, -D + 20 - grow, W / 2 - 8 + grow * 0.3, -10 + grow * 1.6,
                6 + grow * 0.3)
            q = (np.column_stack([ring[:, 0], np.full(len(ring), 0.0), ring[:, 1]]) - centre) @ R.T
            k = CAM_DIST / (CAM_DIST - q[:, 2])
            shade.append((np.column_stack([q[:, 0] * k, q[:, 1] * k]), op))
    return polys, shade, (allxy[:, 0].min(), allxy[:, 1].min(), allxy[:, 0].max(), allxy[:, 1].max())


SHADOW = ((0.0, 0.30), (5.0, 0.16), (10.0, 0.09), (16.0, 0.05))


def _rounded_rect(x0, z0, x1, z1, r, n=4):
    pts = []
    for cx, cz, a0 in ((x1 - r, z1 - r, 0), (x0 + r, z1 - r, 90), (x0 + r, z0 + r, 180), (x1 - r, z0 + r, 270)):
        for i in range(n + 1):
            a = math.radians(a0 + 90 * i / n)
            pts.append([cx + r * math.cos(a), cz + r * math.sin(a)])
    return np.array(pts)


def frame(polys, shade, box, size, pair):
    """Model units -> pixels. The pair fills the canvas's width, its silhouette's top and bottom on whole pixels;
    the Navigator set spans 96 % of the width with its middle row at 476/1024 (AWOL R28)."""
    bx0, by0, bx1, by1 = box
    bw, bh = bx1 - bx0, by1 - by0
    if pair:
        s = size / bw
        hpx = max(1, round(bh * s))
        sy = hpx / bh
        top = round(size * 0.5 - hpx / 2 + (1 if size == 16 else 2))
        top = min(top, size - hpx)
        tx = lambda x: (x - bx0) * s  # noqa: E731
        ty = lambda y: top + (by1 - y) * sy  # noqa: E731
    else:
        s = size * 0.96 / bw
        mid = size * 476 / 1024
        tx = lambda x: size / 2 + (x - (bx0 + bx1) / 2) * s  # noqa: E731
        ty = lambda y: mid - (y - (by0 + by1) / 2) * s  # noqa: E731
    out = [{"points": [[float(tx(x)), float(ty(y))] for x, y in xy], "color": "#000000", "opacity": op}
        for xy, op in shade]
    for xy, col in polys:
        out.append({"points": [[float(tx(x)), float(ty(y))] for x, y in xy], "color": col, "opacity": 1.0})
    return out


# ---------------------------------------------------------------- badges (icons-design §4.5)
def _circle(cx, cy, r, n=48):
    a = np.arange(n) * 2 * math.pi / n
    return [[cx + r * math.cos(t), cy + r * math.sin(t)] for t in a]


def _arc(cx, cy, r0, r1, a0, a1, n=8):
    outer = [[cx + r1 * math.cos(math.radians(a)), cy - r1 * math.sin(math.radians(a))]
        for a in np.linspace(a0, a1, n)]
    inner = [[cx + r0 * math.cos(math.radians(a)), cy - r0 * math.sin(math.radians(a))]
        for a in np.linspace(a1, a0, n)]
    return outer + inner


def glyph(kind, small):
    """The glyph's polygons in unit coordinates (-1..1, y down)."""
    g = []
    if kind == "tuner":
        g.append(_rect_l(-0.85, -0.30, 0.85, 0.70))
        g.append(("hole", _rect_l(-0.62, -0.10, 0.62, 0.22)))
        g.append(_rect_l(0.05, -0.10, 0.20, 0.22))
        if not small:
            g.append(_rect_l(-0.62, 0.38, -0.30, 0.52))
            g.append(_rect_l(0.30, 0.38, 0.62, 0.52))
        g.append([[-0.55, -0.30], [-0.40, -0.30], [0.55, -0.92], [0.42, -0.97]])
    elif kind == "heos":
        a = np.radians(-22)
        head = [[-0.22 + 0.34 * math.cos(t) * math.cos(a) - 0.24 * math.sin(t) * math.sin(a),
            0.50 + 0.34 * math.cos(t) * math.sin(a) + 0.24 * math.sin(t) * math.cos(a)]
            for t in np.linspace(0, 2 * math.pi, 24, endpoint=False)]
        g.append(head)
        g.append(_rect_l(0.00, -0.80, 0.15, 0.50))
        g.append([[0.15, -0.80], [0.62, -0.42], [0.62, -0.10], [0.15, -0.46]])
    elif kind == "bluetooth":
        g.append(_circle(0, 0, 0.17, 16))
        g.append(_arc(0, 0, 0.38, 0.54, -42, 42))
        g.append(_arc(0, 0, 0.38, 0.54, 138, 222))
        if not small:
            g.append(_arc(0, 0, 0.72, 0.88, -40, 40))
            g.append(_arc(0, 0, 0.72, 0.88, 140, 220))
    return g


def _rect_l(x0, y0, x1, y1):
    return [[x0, y0], [x1, y0], [x1, y1], [x0, y1]]


def badge(kind, size, pair):
    cx, cy, r = ((0.75, 0.69, 0.31) if size == 16 else (0.77, 0.69, 0.27)) if pair else (0.83, 0.80, 0.14)
    cx, cy, r = cx * size, cy * size, r * size
    out = [{"points": _circle(cx, cy, r), "color": FIXED["badge_rim"], "opacity": 1.0},
        {"points": _circle(cx, cy, r * 0.84), "color": FIXED["badge"], "opacity": 1.0}]
    k = r * 0.84 * (0.80 if size == 16 else 0.66)
    for item in glyph(kind, size <= 32):
        colour = FIXED["glyph"]
        if isinstance(item, tuple):
            colour, item = FIXED["badge"], item[1]
        out.append({"points": [[cx + x * k, cy + y * k] for x, y in item], "color": colour, "opacity": 1.0})
    return out


def scene(proxy, size):
    pair = size in PAIR
    model = build(proxy, size)
    polys, shade, box = project(model, size)
    layers = frame(polys, shade, box, size, pair)
    if proxy != "receiver":
        layers += badge(proxy, size, pair)
    return {"viewBox": [0, 0, size, size], "polygons": layers}


# ---------------------------------------------------------------- PNG (icons-design §5: IHDR, pHYs, IDAT, IEND)
def encode_png(rgba):
    h, w, _ = rgba.shape
    rgba = rgba.copy()
    rgba[rgba[..., 3] == 0] = 0
    raw = b"".join(b"\x00" + rgba[y].tobytes() for y in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
        + chunk(b"pHYs", struct.pack(">IIB", 3780, 3780, 1)) + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b""))


def firm(rgba):
    """The pair's body coverage firmed a little (AWOL R2): crisp at 1x, nothing added outside the edge."""
    a = rgba[..., 3].astype(float) / 255
    a = np.clip((a - 0.18) / 0.64, 0, 1)
    out = rgba.copy()
    out[..., 3] = np.round(a * 255).astype(np.uint8)
    return out


# ---------------------------------------------------------------- main
def render_all(jobs):
    sys.path.insert(0, str(GPU_TOOLKIT))
    from gpu_toolkit import gpu
    from gpu_toolkit import render as gr

    keys = [(p, s) for p in PROXIES for s in SIZES]
    with ThreadPoolExecutor(jobs) as pool:
        scenes = dict(zip(keys, pool.map(lambda k: scene(*k), keys), strict=True))
    device = gpu.acquire(NEED_MB)
    try:
        images = {k: gr.render(scenes[k], k[1], ss=LEVELS[k[1]]["ss"], device=device) for k in keys}
    finally:
        if device == "cuda":
            import torch
            torch.cuda.empty_cache()
        gpu.release()
    print(f"rendered {len(images)} icons on {device}")
    with ThreadPoolExecutor(jobs) as pool:
        pngs = dict(zip(keys, pool.map(lambda k: encode_png(firm(images[k]) if k[1] in PAIR else images[k]), keys),
            strict=True))
    return pngs


def contact_sheet(pngs, path):
    """Every file on the dark Navigator wallpaper, white and #f0f0f0: 16 to 512 px at 100 %, 1024 px at 50 %, and
    the pair again at 8x (nearest neighbour). One row per proxy and background. Never tracked."""
    from io import BytesIO

    from PIL import Image
    bgs = [(24, 30, 44), (255, 255, 255), (240, 240, 240)]
    pad = 24
    row_h = 512 + 2 * pad
    cols = list(SIZES[:-1]) + [512, 128, 256]
    width = sum(cols) + pad * (len(cols) + 1)
    sheet = Image.new("RGB", (width, row_h * len(PROXIES) * len(bgs)))
    y = 0
    for bg in bgs:
        for proxy in PROXIES:
            sheet.paste(bg, (0, y, width, y + row_h))
            ims = [Image.open(BytesIO(pngs[(proxy, s)])) for s in SIZES]
            ims[-1] = ims[-1].resize((512, 512), Image.LANCZOS)
            ims += [ims[0].resize((128, 128), Image.NEAREST), ims[1].resize((256, 256), Image.NEAREST)]
            x = pad
            for im in ims:
                sheet.paste(im, (x, y + (row_h - im.height) // 2), im)
                x += im.width + pad
            y += row_h
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    sheet.save(path)
    print(f"contact sheet {path}")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="write nothing; exit 1 if a committed file differs")
    ap.add_argument("--sheet", metavar="PATH", help="also write the contact sheet (never tracked)")
    ap.add_argument("--out", metavar="DIR", default=str(WWW), help="the www/ folder to write into")
    args = ap.parse_args(argv)
    pngs = render_all(JOBS)
    out = Path(args.out)
    differ = []
    for (proxy, size), data in sorted(pngs.items()):
        path = out / rel_path(proxy, size)
        if args.check:
            if not path.is_file() or path.read_bytes() != data:
                differ.append(str(path))
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    if args.sheet:
        contact_sheet(pngs, args.sheet)
    if differ:
        print("differs from the render:\n  " + "\n  ".join(differ))
        return 1
    if not args.check:
        print(f"wrote {len(pngs)} files under {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
