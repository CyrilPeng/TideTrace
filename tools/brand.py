#!/usr/bin/env python3
"""Deterministically generate and validate TideTrace brand resources."""

from __future__ import annotations

import argparse
import json
import xml.etree.ElementTree as ElementTree
from pathlib import Path

from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[1]
APP_DIR = ROOT / "apps" / "tidetrace"
BRAND_DIR = APP_DIR / "assets" / "brand"
ANDROID_DIR = APP_DIR / "android" / "app" / "src" / "main" / "res"
IOS_DIR = APP_DIR / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
MACOS_DIR = APP_DIR / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
WINDOWS_ICON = APP_DIR / "windows" / "runner" / "resources" / "app_icon.ico"

MASTER_SIZE = 1024
SUPERSAMPLE = 4
TEAL = (0x00, 0x6D, 0x67, 0xFF)
WHITE = (0xFF, 0xFF, 0xFF, 0xFF)
ANDROID_SIZES = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}
WINDOWS_SIZES = (16, 24, 32, 48, 64, 128, 256)

SVG_SOURCE = """<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 40 40">
  <rect width="40" height="40" rx="13" fill="#006D67"/>
  <g fill="none" stroke="#FFFFFF" stroke-width="3.1" stroke-linecap="round" stroke-linejoin="round">
    <path d="M7 19 C15 19 16 8 23 14 Q28 19 33 14"/>
    <path d="M7 26 C15 26 16 15 23 21 Q28 26 33 21"/>
  </g>
</svg>
"""


def cubic_points(start, control_a, control_b, end, steps=64):
    points = []
    for index in range(steps + 1):
        amount = index / steps
        inverse = 1.0 - amount
        points.append(
            (
                inverse**3 * start[0]
                + 3 * inverse**2 * amount * control_a[0]
                + 3 * inverse * amount**2 * control_b[0]
                + amount**3 * end[0],
                inverse**3 * start[1]
                + 3 * inverse**2 * amount * control_a[1]
                + 3 * inverse * amount**2 * control_b[1]
                + amount**3 * end[1],
            )
        )
    return points


def quadratic_points(start, control, end, steps=32):
    points = []
    for index in range(1, steps + 1):
        amount = index / steps
        inverse = 1.0 - amount
        points.append(
            (
                inverse**2 * start[0]
                + 2 * inverse * amount * control[0]
                + amount**2 * end[0],
                inverse**2 * start[1]
                + 2 * inverse * amount * control[1]
                + amount**2 * end[1],
            )
        )
    return points


def tide_points(offset):
    start = (7.0, 19.0 + offset)
    crest = (23.0, 14.0 + offset)
    end = (33.0, 14.0 + offset)
    return cubic_points(
        start,
        (15.0, 19.0 + offset),
        (16.0, 8.0 + offset),
        crest,
    ) + quadratic_points(crest, (28.0, 19.0 + offset), end)


def draw_line(draw, points, scale, stroke_width):
    scaled_points = [(x * scale, y * scale) for x, y in points]
    draw.line(
        scaled_points,
        fill=WHITE,
        width=stroke_width,
        joint="curve",
    )
    radius = stroke_width / 2
    for x, y in (scaled_points[0], scaled_points[-1]):
        draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=WHITE)


def render_master():
    canvas_size = MASTER_SIZE * SUPERSAMPLE
    scale = canvas_size / 40
    image = Image.new("RGBA", (canvas_size, canvas_size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle(
        (0, 0, canvas_size, canvas_size),
        radius=13 * scale,
        fill=TEAL,
    )
    stroke_width = round(3.1 * scale)
    for offset in (0.0, 7.0):
        draw_line(draw, tide_points(offset), scale, stroke_width)
    return image.resize((MASTER_SIZE, MASTER_SIZE), Image.Resampling.LANCZOS)


def contents_sizes(directory):
    contents = json.loads((directory / "Contents.json").read_text(encoding="utf-8"))
    expected = {}
    for entry in contents["images"]:
        points = float(entry["size"].split("x", maxsplit=1)[0])
        scale = int(entry["scale"].rstrip("x"))
        pixels = round(points * scale)
        filename = entry["filename"]
        size = (pixels, pixels)
        if filename in expected and expected[filename] != size:
            raise ValueError(f"Conflicting sizes for {filename}")
        expected[filename] = size
    return expected


def save_png(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, format="PNG")


def generate():
    BRAND_DIR.mkdir(parents=True, exist_ok=True)
    master = render_master()
    master_path = BRAND_DIR / "tidetrace_icon_1024.png"
    svg_path = BRAND_DIR / "tidetrace_icon.svg"
    save_png(master, master_path)
    svg_path.write_text(SVG_SOURCE, encoding="utf-8", newline="\n")
    generated = [master_path, svg_path]

    for density, size in ANDROID_SIZES.items():
        path = ANDROID_DIR / density / "ic_launcher.png"
        save_png(master.resize((size, size), Image.Resampling.LANCZOS), path)
        generated.append(path)

    opaque_master = Image.new("RGBA", master.size, TEAL)
    opaque_master.alpha_composite(master)
    opaque_master = opaque_master.convert("RGB")
    for directory, source in ((IOS_DIR, opaque_master), (MACOS_DIR, master)):
        for filename, size in sorted(contents_sizes(directory).items()):
            path = directory / filename
            save_png(source.resize(size, Image.Resampling.LANCZOS), path)
            generated.append(path)

    WINDOWS_ICON.parent.mkdir(parents=True, exist_ok=True)
    master.save(
        WINDOWS_ICON,
        format="ICO",
        sizes=[(size, size) for size in WINDOWS_SIZES],
    )
    generated.append(WINDOWS_ICON)
    return generated


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate_png(path, expected_size, opaque):
    require(path.is_file(), f"Missing {path}")
    with Image.open(path) as image:
        image.load()
        require(image.format == "PNG", f"Not PNG: {path}")
        require(image.size == expected_size, f"Wrong size for {path}: {image.size}")
        if opaque:
            require(image.mode == "RGB", f"iOS icon must be opaque RGB: {path}")
        else:
            require(image.mode == "RGBA", f"Expected RGBA: {path}")
            require(image.getchannel("A").getextrema() == (0, 255), f"Bad alpha: {path}")
            require(
                all(image.getpixel(point)[3] == 0 for point in ((0, 0), (expected_size[0] - 1, 0), (0, expected_size[1] - 1), (expected_size[0] - 1, expected_size[1] - 1))),
                f"Rounded corners are not transparent: {path}",
            )


def validate():
    validate_png(BRAND_DIR / "tidetrace_icon_1024.png", (MASTER_SIZE, MASTER_SIZE), False)
    svg_root = ElementTree.parse(BRAND_DIR / "tidetrace_icon.svg").getroot()
    require(svg_root.attrib.get("viewBox") == "0 0 40 40", "Wrong SVG viewBox")
    require(len(svg_root.findall(".//{http://www.w3.org/2000/svg}path")) == 2, "SVG must contain two tide paths")
    require(not svg_root.findall(".//{http://www.w3.org/2000/svg}text"), "SVG must not contain text")

    for density, size in ANDROID_SIZES.items():
        validate_png(ANDROID_DIR / density / "ic_launcher.png", (size, size), False)
    for directory, opaque in ((IOS_DIR, True), (MACOS_DIR, False)):
        expected = contents_sizes(directory)
        actual = {path.name for path in directory.glob("*.png")}
        require(actual == set(expected), f"PNG file set mismatch in {directory}")
        for filename, size in expected.items():
            validate_png(directory / filename, size, opaque)

    with Image.open(WINDOWS_ICON) as icon:
        require(icon.format == "ICO", "Windows icon is not ICO")
        actual_sizes = set(icon.ico.sizes())
        expected_sizes = {(size, size) for size in WINDOWS_SIZES}
        require(actual_sizes == expected_sizes, f"Wrong ICO frames: {sorted(actual_sizes)}")
        for size in sorted(expected_sizes):
            frame = icon.ico.getimage(size).convert("RGBA")
            require(frame.getchannel("A").getextrema() == (0, 255), f"Bad ICO alpha at {size}")
    return 1 + 1 + len(ANDROID_SIZES) + len(contents_sizes(IOS_DIR)) + len(contents_sizes(MACOS_DIR)) + 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="validate existing resources without writing")
    arguments = parser.parse_args()
    if not arguments.check:
        generated = generate()
        for path in generated:
            print(path.relative_to(ROOT))
    count = validate()
    print(f"Validated {count} brand resources, including {len(WINDOWS_SIZES)} ICO frames.")


if __name__ == "__main__":
    main()
