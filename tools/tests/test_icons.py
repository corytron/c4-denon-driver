"""The driver's icons (docs/icons-design.md section 5, #38): every slot driver.xml declares has its file, of the
right size and format, and every committed file keeps the rules that make it read on Composer's and Navigator's
backgrounds. Standard library only: CI has no numpy. The files are decoded once, in parallel (one process each)."""
import struct
import unittest
import xml.etree.ElementTree as ET
import zlib
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

DRIVER = Path(__file__).resolve().parents[2] / "src" / "realavr_x2600h"
XML = DRIVER / "driver.xml"
WWW = DRIVER / "www"
PREFIX = "controller://driver/realavr_x2600h/"
NAV_SIZES = [70, 90, 300, 512, 1024]
DARK = (24, 30, 44)


def read_png(path):
    """(width, height, chunk tags, pHYs, rows of RGBA bytes) of an 8-bit RGBA PNG with filter 0 rows."""
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path}: not a PNG")
    pos, tags, idat, phys, ihdr = 8, [], b"", None, None
    while pos < len(data):
        n, tag = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        tags.append(tag.decode())
        if tag == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", body)
        elif tag == b"pHYs":
            phys = struct.unpack(">IIB", body)
        elif tag == b"IDAT":
            idat += body
        pos += 12 + n
    w, h, depth, ctype, _comp, _filt, interlace = ihdr
    if (depth, ctype, interlace) != (8, 6, 0):
        raise ValueError(f"{path}: not 8-bit RGBA non-interlaced ({depth}, {ctype}, {interlace})")
    raw = zlib.decompress(idat)
    stride = w * 4 + 1
    rows = []
    for y in range(h):
        line = raw[y * stride:(y + 1) * stride]
        if line[0] != 0:
            raise ValueError(f"{path}: row {y} uses filter {line[0]}, not 0")
        rows.append(line[1:])
    return w, h, tags, phys, rows


def _lin(c):
    c /= 255
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def luminance(rgb):
    r, g, b = (_lin(float(v)) for v in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def measure(path):
    """Everything the rules need from one file, computed in a worker process."""
    w, h, tags, phys, rows = read_png(path)
    alpha = [row[3::4] for row in rows]
    opaque = transparent = 0
    dirty_clear = 0
    sums = [0, 0, 0]
    lums = []
    for row, al in zip(rows, alpha, strict=True):
        for x, a in enumerate(al):
            if a == 255:
                opaque += 1
                px = row[4 * x:4 * x + 3]
                sums[0] += px[0]
                sums[1] += px[1]
                sums[2] += px[2]
                lums.append((luminance(px), tuple(px)))
            elif a == 0:
                transparent += 1
                if row[4 * x:4 * x + 3] != b"\x00\x00\x00":
                    dirty_clear += 1
    occupied = [y for y in range(h) if alpha[y].count(0) != w]
    solid_rows = [y for y in range(h) if 255 in alpha[y]]
    cols = [x for x in range(w) if any(alpha[y][x] == 255 for y in solid_rows)]
    mean = tuple(s / max(1, opaque) for s in sums)
    lums.sort()
    top = lums[-max(1, len(lums) // 10):]
    lit = tuple(sum(p[1][i] for p in top) / len(top) for i in range(3))
    flat = None
    if w >= 300:
        same = 0
        for y in range(1, h - 1):
            row, up, down, al = rows[y], rows[y - 1], rows[y + 1], alpha[y]
            for x in range(1, w - 1):
                if al[x] == 255:
                    p = row[4 * x:4 * x + 4]
                    if (p == row[4 * x - 4:4 * x] and p == row[4 * x + 4:4 * x + 8] and p == up[4 * x:4 * x + 4]
                            and p == down[4 * x:4 * x + 4]):
                        same += 1
        flat = same / max(1, opaque)
    # one object: the opaque pixels form one 4-connected region
    seen, regions = set(), 0
    for y in solid_rows:
        for x, a in enumerate(alpha[y]):
            if a == 255 and (x, y) not in seen:
                regions += 1
                stack = [(x, y)]
                seen.add((x, y))
                while stack:
                    cx, cy = stack.pop()
                    for nx, ny in ((cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)):
                        if 0 <= nx < w and 0 <= ny < h and (nx, ny) not in seen and alpha[ny][nx] == 255:
                            seen.add((nx, ny))
                            stack.append((nx, ny))
    border = (any(alpha[0]) or any(alpha[h - 1]) or any(alpha[y][0] or alpha[y][w - 1] for y in range(h)))
    return {
        "size": (w, h), "tags": tags, "phys": phys, "opaque": opaque / (w * h), "transparent": transparent / (w * h),
        "dirty_clear": dirty_clear, "corners": (alpha[0][0], alpha[0][w - 1]), "border": border,
        "box": (cols[0], solid_rows[0], cols[-1], solid_rows[-1]) if cols else None,
        "occupied": (occupied[0], occupied[-1]) if occupied else None,
        "mean": mean, "lit": lit, "flat": flat, "regions": regions,
    }


class IconsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        root = ET.parse(XML).getroot()
        cls.pairs = {}  # path -> size
        for tag, size in (("small", 16), ("large", 32)):
            el = root.find(tag)
            cls.assert_c4z = el is not None and el.get("image_source") == "c4z"
            cls.pairs[el.text.strip()] = size
        cls.proxies = {p.get("proxybindingid"): p for p in root.find("proxies")}
        for p in cls.proxies.values():
            cls.pairs[p.get("small_image")] = 16
            cls.pairs[p.get("large_image")] = 32
        cls.nav = {}  # binding -> {size: path}
        for opt in root.find("capabilities").findall("navigator_display_option"):
            icons = {}
            for icon in opt.find("display_icons").findall("Icon"):
                icons[int(icon.get("width"))] = (int(icon.get("height")), icon.text.strip())
            cls.nav[opt.get("proxybindingid")] = icons
        files = set(cls.pairs) | {
            rel[len(PREFIX):] for icons in cls.nav.values() for _h, rel in icons.values() if rel.startswith(PREFIX)}
        cls.missing = sorted(f for f in files if f is None or not (WWW / f).is_file())
        present = sorted(f for f in files if f is not None and (WWW / f).is_file())
        with ProcessPoolExecutor() as pool:
            cls.m = dict(zip(present, pool.map(measure, [WWW / f for f in present]), strict=True))

    # R1, R4: every slot filled, every file present and of its declared size
    def test_every_declared_file_exists(self):
        self.assertEqual([], self.missing)

    def test_every_proxy_has_its_pair_and_navigator_set(self):
        for pid, p in self.proxies.items():
            self.assertEqual("c4z", p.get("image_source"), pid)
            self.assertTrue(p.get("small_image") and p.get("large_image"), pid)
            self.assertIn(pid, self.nav, f"proxy {pid} has no navigator_display_option")
            self.assertEqual(NAV_SIZES, sorted(self.nav[pid]), pid)
        self.assertTrue(self.assert_c4z, "<small>/<large> need image_source=\"c4z\"")

    def test_navigator_addresses_name_this_driver(self):
        for icons in self.nav.values():
            for size, (height, rel) in icons.items():
                self.assertTrue(rel.startswith(PREFIX), rel)
                self.assertEqual(size, height, rel)

    def test_sizes(self):
        for rel, size in self.pairs.items():
            self.assertEqual((size, size), self.m[rel]["size"], rel)
        for icons in self.nav.values():
            for size, (_h, rel) in icons.items():
                self.assertEqual((size, size), self.m[rel[len(PREFIX):]]["size"], rel)

    def test_no_undeclared_png(self):
        shipped = {str(p.relative_to(WWW)) for p in (WWW / "icons").rglob("*.png")}
        self.assertEqual(set(), shipped - set(self.m))

    # R2, R3: format
    def test_format(self):
        for rel, m in self.m.items():
            self.assertEqual(["IHDR", "pHYs", "IDAT", "IEND"], m["tags"], rel)
            self.assertEqual((3780, 3780, 1), m["phys"], rel)
            self.assertEqual(0, m["dirty_clear"], rel)

    # R5: the pair
    def test_pair_fills_its_canvas(self):
        for rel, size in self.pairs.items():
            m = self.m[rel]
            self.assertGreaterEqual(m["opaque"], 0.25, rel)
            self.assertGreaterEqual(m["transparent"], 0.10, rel)
            self.assertEqual((0, 0), m["corners"], rel)
            x0, y0, x1, y1 = m["box"]
            self.assertGreaterEqual(x1 - x0 + 1, size * 7 / 8, rel)
            self.assertGreaterEqual(y1 - y0 + 1, size / 2, rel)

    # R6: the Navigator set's frame
    def test_navigator_frame(self):
        for pid, icons in self.nav.items():
            for size, (_h, rel) in icons.items():
                m = self.m[rel[len(PREFIX):]]
                self.assertFalse(m["border"], f"{rel}: something touches the border")
                x0, y0, x1, y1 = m["box"]
                span = (x1 - x0 + 1) / size
                self.assertTrue(0.88 <= span <= 0.97, f"{rel}: spans {span:.3f}")
                self.assertLessEqual(abs((x0 + x1 + 1) / 2 - size / 2), max(1, size * 0.01), rel)
                if pid == "5001":  # the badge sets draw the same receiver; their badge lowers the box's middle
                    self.assertLessEqual(abs((y0 + y1 + 1) / 2 - size * 476 / 1024), size * 0.04, rel)
                self.assertGreater(y1, size / 2, f"{rel}: base above the centre")
                self.assertGreater(m["occupied"][1], y1, f"{rel}: no shadow below the art")

    # R7: contrast on every background
    def test_contrast(self):
        for rel, m in self.m.items():
            self.assertGreaterEqual(contrast(m["mean"], (255, 255, 255)), 3.0, rel)
            self.assertGreaterEqual(contrast(m["mean"], (240, 240, 240)), 3.0, rel)
            self.assertGreaterEqual(contrast(m["mean"], DARK), 1.5, rel)
            self.assertGreaterEqual(contrast(m["lit"], DARK), 3.0, rel)

    # R8, R9
    def test_flat_facets_from_300(self):
        for rel, m in self.m.items():
            if m["flat"] is not None:
                self.assertGreaterEqual(m["flat"], 0.50, rel)

    def test_one_object(self):
        for rel, m in self.m.items():
            self.assertEqual(1, m["regions"], rel)


if __name__ == "__main__":
    unittest.main()
