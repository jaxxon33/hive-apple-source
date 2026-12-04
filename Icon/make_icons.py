#!/usr/bin/env python3
"""Draw the Hive mark and write the iOS and tvOS icon assets.

A cluster of seven rounded, pointy-top hexagons (the same shape as the hive
cells): a gold centre for "needs you", ringed by cyan "in flight" and muted
gold "backlog" cells on a dark background. Needs Pillow.

    python3 Icon/make_icons.py           # original Hive
    python3 Icon/make_icons.py --hive2   # Hive 2 desktop-palette icons
"""
import argparse
import json
import math
import os

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RESOURCES = os.path.join(ROOT, "Resources")
SVG_NAME = "HiveMark.svg"
FLAT_TOP = False  # Hive 2 rotates the motif clockwise by 90 degrees.
SS = 4  # supersampling factor for smooth edges

BG_TOP = (30, 34, 48)
BG_BOTTOM = (14, 15, 22)
GOLD = (250, 227, 176)       # Tone.fresh
CYAN = (138, 219, 235)       # Tone.inFlight hue
MUTED = (120, 110, 90)       # backlog gold over the dark background
DIM = (32, 36, 48)           # quiet cells in the top shelf pattern

# Ring order: right, then anticlockwise.
RING = [CYAN, MUTED, CYAN, MUTED, CYAN, MUTED]


def hex_points(cx, cy, r, corner=0.18, steps=8):
    """Hexagon of circumradius r with rounded corners."""
    phase = 0 if FLAT_TOP else 90
    corners = [(cx + r * math.cos(math.radians(phase + 60 * i)),
                cy - r * math.sin(math.radians(phase + 60 * i))) for i in range(6)]
    cut = r * corner
    pts = []
    for i, (x, y) in enumerate(corners):
        px, py = corners[i - 1]
        nx, ny = corners[(i + 1) % 6]
        # Points `cut` along each edge from the corner, joined by a quadratic curve.
        a = (x + (px - x) * cut / r, y + (py - y) * cut / r)
        b = (x + (nx - x) * cut / r, y + (ny - y) * cut / r)
        for s in range(steps + 1):
            t = s / steps
            pts.append(((1 - t) ** 2 * a[0] + 2 * (1 - t) * t * x + t ** 2 * b[0],
                        (1 - t) ** 2 * a[1] + 2 * (1 - t) * t * y + t ** 2 * b[1]))
    return pts


def cluster(cx, cy, r, gap):
    """Centre cell plus its six neighbours: (x, y, colour)."""
    step = math.sqrt(3) * r + gap
    cells = [(cx, cy, GOLD)]
    for i, colour in enumerate(RING):
        angle = math.radians(60 * i - (90 if FLAT_TOP else 0))
        cells.append((cx + step * math.cos(angle), cy - step * math.sin(angle), colour))
    return cells


def gradient(w, h):
    img = Image.new("RGBA", (w, h))
    draw = ImageDraw.Draw(img)
    for y in range(h):
        t = y / max(1, h - 1)
        draw.line([(0, y), (w, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(BG_TOP, BG_BOTTOM)) + (255,))
    return img


def render(w, h, cells, r, background):
    """Draw cells at SS x scale, then downsample."""
    img = gradient(w * SS, h * SS) if background else Image.new("RGBA", (w * SS, h * SS), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    for x, y, colour in cells:
        draw.polygon(hex_points(x * SS, y * SS, r * SS), fill=colour + (255,))
    return img.resize((w, h), Image.LANCZOS)


def mark_cells(w, h, fill=0.62):
    """Cluster sized so its height is `fill` of the shorter side."""
    r = min(w, h) * fill / (2 * (1.5 + 1))  # cluster height is about 5r
    return cluster(w / 2, h / 2, r, gap=r * 0.12), r


def shelf_cells(w, h):
    """A dim honeycomb across the banner with the mark picked out on the left."""
    r = h / 7
    gap = r * 0.12
    cx, cy = w * 0.22, h / 2
    step = math.sqrt(3) * r + gap
    step_x = step * math.sqrt(3) / 2 if FLAT_TOP else step
    step_y = step if FLAT_TOP else step * math.sqrt(3) / 2
    rows = int(h / step_y / (1 if FLAT_TOP else 2)) + 2
    cols = int(w / step_x) + 2
    cells = []
    for row in range(-rows, rows + 1):
        for col in range(-cols, cols + 1):
            x = cx + col * step_x + (step_x / 2 if not FLAT_TOP and row % 2 else 0)
            y = cy + row * step_y + (step_y / 2 if FLAT_TOP and col % 2 else 0)
            if math.hypot(x - cx, y - cy) > step * 1.5:
                cells.append((x, y, DIM))
    return cells + cluster(cx, cy, r, gap), r


def save(img, path, opaque=False):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    (img.convert("RGB") if opaque else img).save(path, optimize=True)


def write_json(path, data):
    os.makedirs(path, exist_ok=True)
    with open(os.path.join(path, "Contents.json"), "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")


INFO = {"author": "xcode", "version": 1}


def svg():
    cells, r = mark_cells(1024, 1024)
    paths = "\n".join(
        '  <path fill="#%02x%02x%02x" d="M%s Z"/>' % (*c, " L".join("%.1f %.1f" % p for p in hex_points(x, y, r)))
        for x, y, c in cells)
    with open(os.path.join(ROOT, "Icon", SVG_NAME), "w") as f:
        f.write(f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
  <defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#{"%02x%02x%02x" % BG_TOP}"/><stop offset="1" stop-color="#{"%02x%02x%02x" % BG_BOTTOM}"/>
  </linearGradient></defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>
{paths}
</svg>
''')


def ios():
    base = os.path.join(RESOURCES, "iOS", "Assets.xcassets")
    write_json(base, {"info": INFO})
    icon = os.path.join(base, "AppIcon.appiconset")
    cells, r = mark_cells(1024, 1024)
    save(render(1024, 1024, cells, r, background=True), os.path.join(icon, "AppIcon.png"), opaque=True)
    write_json(icon, {"images": [{"filename": "AppIcon.png", "idiom": "universal", "platform": "ios",
                                  "size": "1024x1024"}], "info": INFO})


def imageset(path, name, w, h, scales, idiom, draw):
    images = []
    for scale in scales:
        filename = f"{name}.png" if scale == 1 else f"{name}@{scale}x.png"
        save(draw(w * scale, h * scale), os.path.join(path, filename), opaque=draw.opaque)
        images.append({"filename": filename, "idiom": idiom, "scale": f"{scale}x"})
    write_json(path, {"images": images, "info": INFO})


class Layer:
    def __init__(self, background, opaque):
        self.background, self.opaque = background, opaque

    def __call__(self, w, h):
        if self.background:
            return gradient(w, h)
        cells, r = mark_cells(w, h, fill=0.66)
        return render(w, h, cells, r, background=False)


class Shelf:
    opaque = True

    def __call__(self, w, h):
        cells, r = shelf_cells(w, h)
        return render(w, h, cells, r, background=True)


def tvos():
    base = os.path.join(RESOURCES, "tvOS", "Assets.xcassets")
    write_json(base, {"info": INFO})
    brand = os.path.join(base, "App Icon & Top Shelf Image.brandassets")
    stacks = [("App Icon - App Store", 1280, 768, [1], "tv-marketing"), ("App Icon", 400, 240, [1, 2], "tv")]
    for name, w, h, scales, idiom in stacks:
        stack = os.path.join(brand, f"{name}.imagestack")
        write_json(stack, {"info": INFO, "layers": [{"filename": "Front.imagestacklayer"},
                                                    {"filename": "Back.imagestacklayer"}]})
        for layer, draw in [("Front", Layer(False, False)), ("Back", Layer(True, True))]:
            path = os.path.join(stack, f"{layer}.imagestacklayer")
            write_json(path, {"info": INFO})
            imageset(os.path.join(path, "Content.imageset"), layer, w, h, scales, idiom, draw)
    for name, w, h in [("Top Shelf Image", 1920, 720), ("Top Shelf Image Wide", 2320, 720)]:
        imageset(os.path.join(brand, f"{name}.imageset"), name.replace(" ", ""), w, h, [1, 2], "tv", Shelf())
    write_json(brand, {"assets": [
        {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
        {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
        {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
        {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
    ], "info": INFO})


def macos():
    base = os.path.join(RESOURCES, "macOS", "Assets.xcassets")
    write_json(base, {"info": INFO})
    icon = os.path.join(base, "AppIcon.appiconset")
    images = []
    for size in [16, 32, 128, 256, 512]:
        for scale in [1, 2]:
            pixels = size * scale
            cells, r = mark_cells(pixels, pixels)
            image = render(pixels, pixels, cells, r, background=True)
            # macOS does not mask icons like iOS: retain transparent margins
            # and rounded corners so the Dock icon has the normal visual size.
            inset = round(pixels * 0.10)
            edge = pixels - inset * 2
            mask = Image.new("L", (edge * SS, edge * SS), 0)
            ImageDraw.Draw(mask).rounded_rectangle((0, 0, edge * SS - 1, edge * SS - 1),
                                                   radius=edge * SS * 0.22, fill=255)
            tile = image.resize((edge, edge), Image.LANCZOS)
            tile.putalpha(mask.resize((edge, edge), Image.LANCZOS))
            canvas = Image.new("RGBA", (pixels, pixels), (0, 0, 0, 0))
            canvas.alpha_composite(tile, (inset, inset))
            filename = f"icon_{size}x{size}@{scale}x.png"
            save(canvas, os.path.join(icon, filename))
            images.append({"filename": filename, "idiom": "mac", "size": f"{size}x{size}",
                           "scale": f"{scale}x"})
    write_json(icon, {"images": images, "info": INFO})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hive2", action="store_true", help="Generate Hive 2's separate pastel icons")
    args = parser.parse_args()
    if args.hive2:
        FLAT_TOP = True
        RESOURCES = os.path.join(ROOT, "Resources", "Hive2")
        SVG_NAME = "Hive2Mark.svg"
        BG_TOP, BG_BOTTOM = (30, 30, 46), (17, 17, 27)
        GOLD, CYAN, MUTED = (243, 139, 168), (249, 226, 175), (166, 227, 161)
        DIM = (49, 50, 68)
        RING = [CYAN, MUTED, CYAN, MUTED, CYAN, MUTED]
    svg()
    ios()
    tvos()
    if args.hive2:
        macos()
