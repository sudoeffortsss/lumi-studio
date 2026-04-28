"""Resize a 1024×1024 source PNG into the full iOS + Android app-icon set.

Usage:
    # Drop the source at one of these expected locations, then:
    python scripts/generate_app_icons.py path/to/lumi_icon_1024.png

    # Or, if no path given, looks for:
    #   - assets/branding/app_icon_1024.png
    #   - assets/images/app_icon_1024.png

The source must be 1024×1024 RGBA PNG. iOS icons must NOT have an alpha
channel — App Store Connect rejects translucent icons — so we composite
onto opaque white before exporting iOS variants. Android adaptive icons
keep the alpha (the launcher applies its own mask).

Generated files overwrite existing slots in:
    ios/Runner/Assets.xcassets/AppIcon.appiconset/
    android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent

# (filename, size_in_px). Apple's 1024 marketing icon must be opaque RGB.
IOS_SLOTS: list[tuple[str, int]] = [
    ("Icon-App-20x20@1x.png", 20),
    ("Icon-App-20x20@2x.png", 40),
    ("Icon-App-20x20@3x.png", 60),
    ("Icon-App-29x29@1x.png", 29),
    ("Icon-App-29x29@2x.png", 58),
    ("Icon-App-29x29@3x.png", 87),
    ("Icon-App-40x40@1x.png", 40),
    ("Icon-App-40x40@2x.png", 80),
    ("Icon-App-40x40@3x.png", 120),
    ("Icon-App-60x60@2x.png", 120),
    ("Icon-App-60x60@3x.png", 180),
    ("Icon-App-76x76@1x.png", 76),
    ("Icon-App-76x76@2x.png", 152),
    ("Icon-App-83.5x83.5@2x.png", 167),
    ("Icon-App-1024x1024@1x.png", 1024),
]

# Android launcher icons. Material guidelines say 48dp icon → these px sizes.
ANDROID_SLOTS: list[tuple[str, int]] = [
    ("mipmap-mdpi", 48),
    ("mipmap-hdpi", 72),
    ("mipmap-xhdpi", 96),
    ("mipmap-xxhdpi", 144),
    ("mipmap-xxxhdpi", 192),
]


def resolve_source(arg: str | None) -> Path:
    if arg:
        p = Path(arg).expanduser().resolve()
        if not p.exists():
            sys.exit(f"source not found: {p}")
        return p
    for candidate in [
        ROOT / "assets" / "branding" / "app_icon_1024.png",
        ROOT / "assets" / "images" / "app_icon_1024.png",
    ]:
        if candidate.exists():
            return candidate
    sys.exit(
        "no source image. Pass a path, or drop a 1024x1024 PNG at "
        "assets/branding/app_icon_1024.png"
    )


def main() -> None:
    src_path = resolve_source(sys.argv[1] if len(sys.argv) > 1 else None)
    src = Image.open(src_path).convert("RGBA")
    if src.size != (1024, 1024):
        print(f"⚠️  source is {src.size}, expected (1024, 1024). Resizing first.")
        src = src.resize((1024, 1024), Image.Resampling.LANCZOS)

    # iOS: composite onto white because Apple rejects alpha icons.
    white_bg = Image.new("RGB", src.size, (255, 255, 255))
    ios_src = white_bg.copy()
    ios_src.paste(src, mask=src.split()[3])

    ios_dir = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    print(f"→ writing {len(IOS_SLOTS)} iOS variants to {ios_dir.relative_to(ROOT)}")
    for name, size in IOS_SLOTS:
        out = ios_src.resize((size, size), Image.Resampling.LANCZOS)
        out.save(ios_dir / name, format="PNG", optimize=True)
        print(f"  {name:30s} ({size}×{size})")

    print(f"→ writing {len(ANDROID_SLOTS)} Android variants")
    android_res = ROOT / "android" / "app" / "src" / "main" / "res"
    for folder, size in ANDROID_SLOTS:
        out_dir = android_res / folder
        out_dir.mkdir(parents=True, exist_ok=True)
        # Android keeps alpha — launcher applies its own corner mask.
        out = src.resize((size, size), Image.Resampling.LANCZOS)
        out.save(out_dir / "ic_launcher.png", format="PNG", optimize=True)
        print(f"  {folder}/ic_launcher.png ({size}×{size})")

    print("\ndone. Stop the app + `flutter clean && flutter run` to pick up.")


if __name__ == "__main__":
    main()
