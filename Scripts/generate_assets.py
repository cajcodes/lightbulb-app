import math
import os
import struct
import zlib


ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ICON_DIR = os.path.join(ROOT, "Lightbulb", "Resources", "Assets.xcassets", "AppIcon.appiconset")
HERO_DIR = os.path.join(ROOT, "Lightbulb", "Resources", "Assets.xcassets", "HeroGlow.imageset")


def write_png(path, width, height, pixel_fn):
    rows = []
    for y in range(height):
        row = bytearray([0])
        for x in range(width):
            row.extend(pixel_fn(x, y, width, height))
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(kind, data):
        return (
            struct.pack(">I", len(data))
            + kind
            + data
            + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
        )

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def blend(a, b, t):
    return tuple(int(a[i] * (1 - t) + b[i] * t) for i in range(4))


def icon_pixel(x, y, w, h):
    nx = (x + 0.5) / w
    ny = (y + 0.5) / h
    cx, cy = 0.50, 0.42
    d = math.hypot(nx - cx, ny - cy)
    bg1 = (19, 23, 34, 255)
    bg2 = (43, 30, 20, 255)
    glow = (255, 178, 74, 255)
    base = blend(bg1, bg2, min(1, ny * 0.9))
    halo = max(0, 1 - d / 0.62)
    color = blend(base, glow, halo * halo * 0.55)

    bulb = math.hypot((nx - cx) / 0.18, (ny - cy) / 0.22) <= 1
    stem = abs(nx - cx) < 0.075 and 0.58 < ny < 0.72
    spark = abs((nx - 0.68) + (ny - 0.26)) < 0.018 and abs((nx - 0.68) - (ny - 0.26)) < 0.12
    spark2 = abs((nx - 0.32) - (ny - 0.30)) < 0.016 and abs((nx - 0.32) + (ny - 0.30)) < 0.10
    if bulb:
        edge = math.hypot((nx - cx) / 0.18, (ny - cy) / 0.22)
        inner = blend((255, 226, 157, 255), (255, 138, 58, 255), edge)
        color = blend(color, inner, 0.92)
    if stem:
        color = blend(color, (255, 207, 122, 255), 0.85)
    if spark or spark2:
        color = (255, 245, 199, 255)
    return color


def hero_pixel(x, y, w, h):
    nx = (x + 0.5) / w
    ny = (y + 0.5) / h
    d1 = math.hypot(nx - 0.32, ny - 0.44)
    d2 = math.hypot(nx - 0.68, ny - 0.38)
    d3 = math.hypot(nx - 0.50, ny - 0.78)
    base = blend((255, 249, 234, 255), (20, 25, 34, 255), ny * 0.18)
    amber = max(0, 1 - d1 / 0.56)
    blue = max(0, 1 - d2 / 0.52)
    green = max(0, 1 - d3 / 0.46)
    color = base
    color = blend(color, (255, 180, 71, 255), amber * 0.48)
    color = blend(color, (75, 142, 255, 255), blue * 0.22)
    color = blend(color, (69, 178, 143, 255), green * 0.18)
    for px, py in [(0.27, 0.35), (0.42, 0.60), (0.63, 0.33), (0.72, 0.56)]:
        dot = max(0, 1 - math.hypot(nx - px, ny - py) / 0.035)
        color = blend(color, (255, 255, 244, 255), dot)
    return color


def main():
    os.makedirs(ICON_DIR, exist_ok=True)
    os.makedirs(HERO_DIR, exist_ok=True)
    for size in [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]:
        write_png(os.path.join(ICON_DIR, f"AppIcon-{size}.png"), size, size, icon_pixel)
    write_png(os.path.join(HERO_DIR, "HeroGlow.png"), 1000, 640, hero_pixel)


if __name__ == "__main__":
    main()
