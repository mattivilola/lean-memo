#!/usr/bin/env python3
"""Regenerate the derived Lean Memo branding exports on macOS."""

import base64
import hashlib
from html import escape
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parent
SOURCES = ROOT / "sources"
APPROVED = ROOT / "approved"
APP_ICON = APPROVED / "crt-family" / "lean-memo"
MENUBAR = APPROVED / "menubar"
DISTRIBUTION = APPROVED / "distribution"
PRODUCT = "Lean Memo"
WEB_SIZES = (16, 32, 48, 64, 128, 180, 192, 256, 512)
MAC_SIZES = (16, 32, 128, 256, 512)
MENUBAR_TITLES = {
    "idle": "Idle",
    "detected": "Detected",
    "recording": "Recording",
    "paused": "Paused",
    "muted": "Microphone muted",
    "processing": "Processing",
    "attention": "Needs attention",
    "disabled": "Disabled",
}


def run(*arguments):
    subprocess.run(arguments, check=True)


def png_uri(file):
    return "data:image/png;base64," + base64.b64encode(file.read_bytes()).decode("ascii")


def svg(width, height, art, title):
    label = escape(title, quote=True)
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
        f'width="{width}" height="{height}" viewBox="0 0 {width} {height}" '
        f'role="img" aria-label="{label}"><title>{label}</title>{art}</svg>\n'
    )


def image(file, x, y, size):
    return (
        f'<image x="{x}" y="{y}" width="{size}" height="{size}" '
        f'xlink:href="{png_uri(file)}"/>'
    )


def wordmark_path(outlines, x, baseline, scale, ink):
    return (
        f'<path fill="{ink}" transform="translate({x:g} {baseline:g}) scale({scale:g} {-scale:g})" '
        f'd="{outlines["path"]}"/>'
    )


def export_app_icon(magick, iconutil, tokens, outlines):
    master = APP_ICON / "app-icon-1024.png"
    shutil.copyfile(SOURCES / master.name, master)
    for size in WEB_SIZES:
        run(magick, master, "-filter", "Lanczos", "-resize", f"{size}x{size}",
            "-define", "png:exclude-chunks=date,time", f"PNG32:{APP_ICON / f'icon-{size}.png'}")

    iconset = APP_ICON / "AppIcon.iconset"
    iconset.mkdir(exist_ok=True)
    for size in MAC_SIZES:
        for scale in (1, 2):
            suffix = "@2x" if scale == 2 else ""
            file = master if size * scale == 1024 else APP_ICON / f"icon-{size * scale}.png"
            shutil.copyfile(file, iconset / f"icon_{size}x{size}{suffix}.png")
    run(iconutil, "--convert", "icns", iconset, "--output", APP_ICON / "LeanMemo.icns")

    run(magick, *(APP_ICON / f"icon-{size}.png" for size in (16, 32, 48)), APP_ICON / "favicon.ico")
    for size in (16, 32):
        shutil.copyfile(APP_ICON / f"icon-{size}.png", APP_ICON / f"favicon-{size}x{size}.png")
    run(magick, APP_ICON / "icon-180.png", "-background", tokens["web"]["deep"]["light"],
        "-alpha", "remove", "-alpha", "off", "-define", "png:exclude-chunks=date,time",
        f"PNG24:{APP_ICON / 'apple-touch-icon.png'}")

    for name, size in (("logo-mark", 128), ("favicon", 64)):
        art = image(APP_ICON / f"icon-{size}.png", 0, 0, 96)
        (APP_ICON / f"{name}.svg").write_text(svg(96, 96, art, PRODUCT), encoding="utf-8")

    layered_glyph = APP_ICON / "LeanMemo.icon" / "Assets" / "Spoken-Note.svg"
    path = ET.parse(layered_glyph).getroot().find("{http://www.w3.org/2000/svg}path").attrib["d"]
    for name, fill in (
        ("symbol", tokens["brand"]["accent"]["light"]),
        ("symbol-monochrome", "currentColor"),
        ("safari-pinned-tab", "#000000"),
    ):
        art = f'<path fill="{fill}" fill-rule="evenodd" transform="translate(1 1)" d="{path}"/>'
        (APP_ICON / f"{name}.svg").write_text(svg(18, 18, art, PRODUCT), encoding="utf-8")

    width = int(78 + outlines["width"] + 4)
    for mode in ("light", "dark"):
        art = image(APP_ICON / "icon-128.png", 0, 0, 64)
        art += wordmark_path(outlines, 78, 44, 1, tokens["web"]["ink"][mode])
        logo = APP_ICON / f"wordmark-on-{mode}.svg"
        logo.write_text(svg(width, 64, art, PRODUCT), encoding="utf-8")
        run(magick, "-background", "none", "-density", "192", f"MSVG:{logo}", "-resize",
            f"{width * 2}x128!", "-define", "png:exclude-chunks=date,time",
            f"PNG32:{APP_ICON / f'wordmark-on-{mode}@2x.png'}")

    webmanifest = {
        "name": PRODUCT,
        "short_name": PRODUCT,
        "start_url": "/",
        "display": "browser",
        "background_color": tokens["web"]["page"]["light"],
        "theme_color": tokens["web"]["deep"]["light"],
        "icons": [
            {"src": f"icon-{size}.png", "sizes": f"{size}x{size}", "type": "image/png", "purpose": "any"}
            for size in (192, 512)
        ],
    }
    write_json(APP_ICON / "site.webmanifest", webmanifest)


def outline_svg(shape):
    paths = []
    for polygon in shape.get("polygons", ()):
        paths.append("M" + "L".join(f"{x:g} {y:g}" for x, y in polygon) + "Z")
    for x, y, w, h in shape.get("rectangles", ()):
        paths.append(f"M{x:g} {y:g}h{w:g}v{h:g}h{-w:g}Z")
    for x, y, radius in shape.get("circles", ()):
        paths.append(
            f"M{x-radius:g} {y:g}a{radius:g} {radius:g} 0 1 0 {radius*2:g} 0"
            f"a{radius:g} {radius:g} 0 1 0 {-radius*2:g} 0Z"
        )
    return "".join(paths)


def outline_pdf(shape):
    commands = []
    for polygon in shape.get("polygons", ()):
        first, *rest = polygon
        commands.append(f"{first[0]:g} {first[1]:g} m")
        commands.extend(f"{x:g} {y:g} l" for x, y in rest)
        commands.append("h")
    for x, y, w, h in shape.get("rectangles", ()):
        commands.append(f"{x:g} {y:g} {w:g} {h:g} re")
    for x, y, radius in shape.get("circles", ()):
        tangent = radius * 0.5522847498
        commands.extend((
            f"{x+radius:g} {y:g} m",
            f"{x+radius:g} {y+tangent:g} {x+tangent:g} {y+radius:g} {x:g} {y+radius:g} c",
            f"{x-tangent:g} {y+radius:g} {x-radius:g} {y+tangent:g} {x-radius:g} {y:g} c",
            f"{x-radius:g} {y-tangent:g} {x-tangent:g} {y-radius:g} {x:g} {y-radius:g} c",
            f"{x+tangent:g} {y-radius:g} {x+radius:g} {y-tangent:g} {x+radius:g} {y:g} c",
            "h",
        ))
    return "\n".join(commands)


def status_pdf(art, opacity):
    """Emit one 18 pt page of native PDF path operators."""
    stream = ("q\n1 0 0 -1 0 18 cm\n" + "\n".join(art) + "\nQ\n").encode("ascii")
    resources = f"/ExtGState << /Dim << /ca {opacity:g} >> >>" if opacity < 1 else ""
    objects = (
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 18 18] /Resources << {resources} >> "
        "/Contents 4 0 R >>".encode(),
        f"<< /Length {len(stream)} >>\nstream\n".encode() + stream + b"endstream",
    )
    document = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for index, obj in enumerate(objects, 1):
        offsets.append(len(document))
        document.extend(f"{index} 0 obj\n".encode() + obj + b"\nendobj\n")
    xref = len(document)
    document.extend(f"xref\n0 {len(objects)+1}\n0000000000 65535 f \n".encode())
    document.extend("".join(f"{offset:010d} 00000 n \n" for offset in offsets).encode())
    document.extend(f"trailer\n<< /Size {len(objects)+1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode())
    return document


def export_menubar(tokens):
    statuses = json.loads((SOURCES / "menubar.json").read_text())
    variants = [(state, "light", art) for state, art in statuses.items()]
    variants += [(f"{state}-on-dark", "dark", statuses[state]) for state in ("recording", "paused", "muted")]
    ring, glyph = statuses["detected"]
    variants += [("detected-ring", "light", [ring]), ("detected-glyph", "light", [glyph])]

    for name, mode, shapes in variants:
        svg_art, pdf_art = [], []
        opacity = min(shape.get("opacity", 1) for shape in shapes)
        for shape in shapes:
            color_role = shape["color"]
            if color_role == "template":
                color = "#FFFFFF" if mode == "dark" else "#000000"
            else:
                color = tokens["state"][color_role][mode]
            component = f' id="{shape["id"]}"' if "id" in shape else ""
            alpha = f' opacity="{shape["opacity"]:g}"' if "opacity" in shape else ""
            svg_art.append(f'<path{component}{alpha} fill="{color}" fill-rule="evenodd" d="{outline_svg(shape)}"/>')
            channels = (int(color[n:n+2], 16) / 255 for n in (1, 3, 5))
            fill = " ".join(f"{channel:.6f}" for channel in channels)
            alpha_pdf = "/Dim gs\n" if "opacity" in shape else ""
            pdf_art.append(f"q\n{alpha_pdf}{fill} rg\n{outline_pdf(shape)}\nf*\nQ")
        title = MENUBAR_TITLES.get(name.removesuffix("-on-dark"), name.replace("-", " ").capitalize())
        (MENUBAR / f"{name}.svg").write_text(svg(18, 18, "".join(svg_art), title), encoding="utf-8")
        (MENUBAR / f"{name}.pdf").write_bytes(status_pdf(pdf_art, opacity))


def render_distribution(magick, temporary, name, width, height, art, title=PRODUCT):
    file = temporary / (name + ".svg")
    file.write_text(svg(width, height, art, title))
    run(magick, file, "-alpha", "off", "-define", "png:exclude-chunks=date,time",
        f"PNG24:{DISTRIBUTION / (name + '.png')}")


def export_distribution(magick, temporary, tokens, outlines):
    master = SOURCES / "app-icon-1024.png"
    for scale, suffix in ((1, ""), (2, "@2x")):
        arrow = '<path fill="#CCADFF" d="M288 195H350V181H361V188H368V195H375V205H368V212H361V219H350V205H288Z"/>'
        art = '<rect width="660" height="400" fill="#171023"/>'
        art += image(master, 108, 128, 144) + arrow
        render_distribution(
            magick, temporary, "dmg-background" + suffix, 660 * scale, 400 * scale,
            f'<g transform="scale({scale})">{art}</g>',
        )

    for name, width, height in (
        ("og-image", 1200, 630), ("github-social-preview", 1280, 640), ("polar-product", 1600, 900),
    ):
        scale = width / 440
        icon_size = 70 * scale
        logo_width = icon_size + (14 + outlines["width"]) * scale
        left = (width - logo_width) / 2
        top = (height - icon_size) / 2
        background = tokens["web"]["deep"]["dark"]
        art = f'<rect width="{width}" height="{height}" fill="{background}"/>'
        art += image(master, left, top, icon_size)
        art += wordmark_path(
            outlines, left + icon_size + 14 * scale, top + 46 * scale, scale, tokens["web"]["ink"]["dark"],
        )
        render_distribution(magick, temporary, name, width, height, art)

    art = '<rect width="512" height="512" fill="#1B1428"/>' + image(master, 18, 18, 476)
    render_distribution(magick, temporary, "avatar-512", 512, 512, art)


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def write_manifest():
    records = {}
    for path in sorted(APPROVED.rglob("*")):
        if path.is_file():
            records[path.relative_to(ROOT).as_posix()] = {
                "bytes": path.stat().st_size,
                "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            }
    write_json(ROOT / "manifest.json", {"version": 1, "product": PRODUCT, "files": records})
    print(f"Packaged {len(records)} Lean Memo assets.")


def main():
    magick = shutil.which("magick")
    iconutil = shutil.which("iconutil")
    if not magick or not iconutil:
        raise SystemExit("Regeneration needs ImageMagick and the macOS iconutil.")
    tokens = json.loads((ROOT / "tokens.json").read_text())
    outlines = json.loads((SOURCES / "wordmark-outlines.json").read_text())[PRODUCT]

    for directory in (APP_ICON, MENUBAR, DISTRIBUTION):
        directory.mkdir(parents=True, exist_ok=True)
    export_app_icon(magick, iconutil, tokens, outlines)
    export_menubar(tokens)
    with tempfile.TemporaryDirectory(prefix="leanmemo-branding-") as directory:
        export_distribution(magick, Path(directory), tokens, outlines)
    write_manifest()


if __name__ == "__main__":
    main()
