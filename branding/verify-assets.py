#!/usr/bin/env python3
"""Verify the approved Lean Memo exports with Python's standard library."""

import hashlib
import json
from pathlib import Path
import re
import struct
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parent
APP = Path("approved/crt-family/lean-memo")
MENU = Path("approved/menubar")
DIST = Path("approved/distribution")
ONBOARDING = Path("approved/onboarding")
SIZES = (16, 32, 48, 64, 128, 180, 192, 256, 512)
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def require(condition, detail):
    if not condition:
        raise SystemExit(f"Branding verification failed: {detail}")


def png_size(data):
    require(data[:8] == PNG_SIGNATURE and data[12:16] == b"IHDR", "invalid PNG data")
    return struct.unpack(">II", data[16:24])


def expected_files():
    png_sizes = {APP / "app-icon-1024.png": (1024, 1024)}
    png_sizes.update({APP / f"icon-{size}.png": (size, size) for size in SIZES})
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            suffix = "@2x" if scale == 2 else ""
            png_sizes[APP / "AppIcon.iconset" / f"icon_{size}x{size}{suffix}.png"] = (size * scale,) * 2
    for size in (16, 32):
        png_sizes[APP / f"favicon-{size}x{size}.png"] = (size, size)
    png_sizes[APP / "apple-touch-icon.png"] = (180, 180)
    outlines = json.loads((ROOT / "sources/wordmark-outlines.json").read_text())["Lean Memo"]
    for mode in ("light", "dark"):
        png_sizes[APP / f"wordmark-on-{mode}@2x.png"] = (2 * int(78 + outlines["width"] + 4), 128)
    for name, size in {
        "dmg-background.png": (660, 400),
        "dmg-background@2x.png": (1320, 800),
        "og-image.png": (1200, 630),
        "github-social-preview.png": (1280, 640),
        "polar-product.png": (1600, 900),
        "avatar-512.png": (512, 512),
    }.items():
        png_sizes[DIST / name] = size

    menu_stems = {
        "idle", "detected", "recording", "paused", "muted", "processing", "attention", "disabled",
        "detected-glyph", "detected-ring", "recording-on-dark", "paused-on-dark", "muted-on-dark",
        *(f"processing-{n}" for n in range(1, 7)),
    }
    app_files = {
        APP / name
        for name in (
            "LeanMemo.icns", "logo-mark.svg", "wordmark-on-light.svg", "wordmark-on-dark.svg",
            "symbol.svg", "symbol-monochrome.svg", "safari-pinned-tab.svg",
            "favicon.svg", "favicon.ico", "site.webmanifest", "LeanMemo.icon/icon.json",
            "LeanMemo.icon/Assets/Casing.png", "LeanMemo.icon/Assets/Screen.png",
            "LeanMemo.icon/Assets/Phosphor-Glow.png", "LeanMemo.icon/Assets/Spoken-Note.svg",
        )
    }
    onboarding = {
        ONBOARDING / f"{stem}-{mode}.svg"
        for stem in ("call-to-note", "local-only", "permissions", "privacy-defaults", "telling-others")
        for mode in ("light", "dark")
    }
    status = {MENU / f"{name}.{ext}" for name in menu_stems for ext in ("svg", "pdf")}
    return png_sizes, set(png_sizes) | app_files | onboarding | status


def relative_luminance(color):
    channels = [int(color[n:n+2], 16) / 255 for n in (1, 3, 5)]
    linear = [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in channels]
    return sum(value * weight for value, weight in zip(linear, (0.2126, 0.7152, 0.0722)))


def contrast(first, second):
    low, high = sorted((relative_luminance(first), relative_luminance(second)))
    return (high + 0.05) / (low + 0.05)


def verify_tokens():
    tokens = json.loads((ROOT / "tokens.json").read_text())
    roles = {
        "brand": {"accent", "accentInk"},
        "state": {"recording", "paused", "attention", "processing"},
        "web": {"page", "ink", "muted", "line", "soft", "deep"},
    }
    require(set(tokens) == set(roles), "token groups")
    for group, names in roles.items():
        require(set(tokens[group]) == names, f"{group} roles")
        for name in names:
            pair = tokens[group][name]
            require(set(pair) == {"light", "dark"}, f"{group}.{name} must cover two appearances")
            for color in pair.values():
                require(re.fullmatch(r"#[\dA-Fa-f]{6}", color), f"invalid sRGB token {color}")
    for mode in ("light", "dark"):
        accent = tokens["brand"]["accent"][mode]
        pairs = (tokens["web"]["page"][mode], tokens["brand"]["accentInk"][mode])
        require(all(contrast(accent, background) >= 4.5 for background in pairs), f"{mode} accent contrast")


def verify_layered_icon():
    directory = ROOT / APP / "LeanMemo.icon"
    icon = json.loads((directory / "icon.json").read_text())
    layers = [layer for group in icon["groups"] for layer in group["layers"]]
    require({"CRT screen", "Violet casing", "Spoken note"} <= {layer["name"] for layer in layers}, "missing CRT layers")
    found = {layer["image-name"] for layer in layers}
    require(found == {asset.name for asset in (directory / "Assets").iterdir()}, "missing or unused Icon Composer layers")


def verify_web_manifest():
    data = json.loads((ROOT / APP / "site.webmanifest").read_text())
    require(data["name"] == "Lean Memo" and data["short_name"] == "Lean Memo", "web manifest product name")
    require({icon["src"] for icon in data["icons"]} == {"icon-192.png", "icon-512.png"}, "web manifest icon list")
    for icon in data["icons"]:
        actual = png_size((ROOT / APP / icon["src"]).read_bytes())
        require(icon["sizes"] == f"{actual[0]}x{actual[1]}", f"web manifest size for {icon['src']}")


def verify_svg(path, data):
    root = ET.fromstring(data)
    require(root.tag == "{http://www.w3.org/2000/svg}svg", str(path))
    if path.name.startswith("wordmark-on-"):
        require(any(node.tag.endswith("}path") for node in root), f"{path} lacks outlines")
        require(not any(node.tag.endswith("}text") for node in root.iter()), f"{path} needs outlined type")
    if path.parent in (MENU, ONBOARDING):
        viewbox = "0 0 18 18" if path.parent == MENU else "0 0 480 320"
        require(root.attrib.get("viewBox") == viewbox, f"{path} canvas")
        require(not any(node.tag.endswith(("}text", "}image")) for node in root.iter()), f"{path} must be vector artwork")
    if path == MENU / "detected.svg":
        require({node.get("id") for node in root if node.get("id")} == {"countdown-ring", "detected-glyph"},
                "countdown shapes must be independently addressable")
    if path == MENU / "muted.svg":
        require({node.get("id") for node in root if node.get("id")} == {"muted-capture-dot", "muted-glyph"},
                "muted capture cue must be independently addressable")


def main():
    manifest = json.loads((ROOT / "manifest.json").read_text())
    require((manifest["version"], manifest["product"]) == (1, "Lean Memo"), "manifest schema and product")
    png_sizes, required = expected_files()
    paths = {Path(relative) for relative in manifest["files"]}
    actual = {file.relative_to(ROOT) for file in (ROOT / "approved").rglob("*") if file.is_file()}
    require(required == paths, f"manifest coverage, missing {sorted(required - paths)}, unexpected {sorted(paths - required)}")
    require(actual == paths, "approved files and the manifest differ")

    for path in sorted(paths):
        data = (ROOT / path).read_bytes()
        record = manifest["files"][path.as_posix()]
        require(len(data) == record["bytes"], f"{path} byte count")
        require(hashlib.sha256(data).hexdigest() == record["sha256"], f"{path} SHA-256")
        if path.suffix == ".png":
            size = png_size(data)
            require(path not in png_sizes or size == png_sizes[path], f"{path} PNG dimensions")
        elif path.suffix == ".svg":
            verify_svg(path, data)
        elif path.suffix == ".icns":
            require(data[:4] == b"icns" and struct.unpack(">I", data[4:8])[0] == len(data), f"{path} ICNS header")
        elif path.suffix == ".ico":
            require(struct.unpack("<HHH", data[:6]) == (0, 1, 3), "favicon.ico must contain three icon sizes")
        elif path.suffix == ".pdf":
            require(data.startswith(b"%PDF-") and b"/MediaBox [0 0 18 18]" in data
                    and b"/Subtype /Image" not in data, f"{path} must be a vector 18 pt PDF")

    master = (ROOT / APP / "app-icon-1024.png").read_bytes()
    require(master[25] == 6 and (b"iCCP" in master or b"sRGB" in master), "master alpha and sRGB")
    require(master == (ROOT / "sources/app-icon-1024.png").read_bytes(), "master and exported artwork differ")
    verify_tokens()
    verify_layered_icon()
    verify_web_manifest()
    print(f"Verified {len(paths)} Lean Memo assets, color tokens and manifest coverage.")


if __name__ == "__main__":
    main()
