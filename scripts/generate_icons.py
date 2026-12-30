#!/usr/bin/env python3
"""Generate every platform icon from code.

The repository intentionally contains no binary icon files: CI runs this
script before building, and local developers can run it once after cloning.

    pip install pillow
    python scripts/generate_icons.py
"""

import json
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "app"
MASTER = 1024


def draw_master() -> Image.Image:
    """Blue rounded square, white play triangle, small star dot."""
    img = Image.new("RGBA", (MASTER, MASTER), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # Vertical gradient background clipped to a rounded square.
    top, bottom = (61, 123, 255), (18, 38, 110)
    gradient = Image.new("RGBA", (MASTER, MASTER))
    gd = ImageDraw.Draw(gradient)
    for y in range(MASTER):
        t = y / MASTER
        gd.line(
            [(0, y), (MASTER, y)],
            fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
            + (255,),
        )
    mask = Image.new("L", (MASTER, MASTER), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, MASTER - 1, MASTER - 1], radius=220, fill=255
    )
    img.paste(gradient, (0, 0), mask)
    d = ImageDraw.Draw(img)
    # Play triangle.
    d.polygon([(400, 300), (400, 724), (760, 512)], fill=(255, 255, 255, 255))
    # Star dot (the "nova").
    d.ellipse([716, 216, 796, 296], fill=(255, 209, 102, 255))
    return img


def save(img: Image.Image, path: Path, size: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.resize((size, size), Image.LANCZOS).save(path, "PNG")
    print("wrote", path.relative_to(ROOT), f"{size}x{size}")


def from_contents_json(img: Image.Image, iconset: Path) -> None:
    data = json.loads((iconset / "Contents.json").read_text(encoding="utf-8"))
    for item in data["images"]:
        filename = item.get("filename")
        if not filename:
            continue
        points = float(item["size"].split("x")[0])
        scale = float(item.get("scale", "1x").rstrip("x"))
        save(img, iconset / filename, round(points * scale))


def main() -> None:
    img = draw_master()

    # Android launcher mipmaps.
    for folder, size in [
        ("mipmap-mdpi", 48),
        ("mipmap-hdpi", 72),
        ("mipmap-xhdpi", 96),
        ("mipmap-xxhdpi", 144),
        ("mipmap-xxxhdpi", 192),
    ]:
        save(img, APP / f"android/app/src/main/res/{folder}/ic_launcher.png", size)

    # iOS / macOS asset catalogs (sizes come from Contents.json).
    from_contents_json(
        img, APP / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    )
    from_contents_json(
        img, APP / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    )

    # iOS launch images: 1x1 transparent, as in the Flutter template.
    launch = APP / "ios/Runner/Assets.xcassets/LaunchImage.imageset"
    for name in ["LaunchImage.png", "LaunchImage@2x.png", "LaunchImage@3x.png"]:
        path = launch / name
        path.parent.mkdir(parents=True, exist_ok=True)
        Image.new("RGBA", (1, 1), (0, 0, 0, 0)).save(path, "PNG")
        print("wrote", path.relative_to(ROOT), "1x1")

    # Web.
    save(img, APP / "web/favicon.png", 32)
    for name, size in [
        ("Icon-192.png", 192),
        ("Icon-512.png", 512),
        ("Icon-maskable-192.png", 192),
        ("Icon-maskable-512.png", 512),
    ]:
        save(img, APP / f"web/icons/{name}", size)

    # Windows .ico with multiple sizes.
    ico = APP / "windows/runner/resources/app_icon.ico"
    ico.parent.mkdir(parents=True, exist_ok=True)
    img.save(
        ico,
        "ICO",
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )
    print("wrote", ico.relative_to(ROOT), "ico")


if __name__ == "__main__":
    main()
