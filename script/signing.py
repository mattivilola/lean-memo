# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Sign an app bundle inside out: every nested Mach-O and bundle first, the app itself last."""

from __future__ import annotations

import os
import plistlib
import subprocess
from pathlib import Path

NESTED_BUNDLE_SUFFIXES = (".app", ".xpc", ".framework")
MACH_O_MAGIC = {
    bytes.fromhex(magic)
    for magic in ("feedface", "feedfacf", "cefaedfe", "cffaedfe", "cafebabe", "bebafeca", "cafebabf", "bfbafeca")
}


def is_mach_o(path: Path) -> bool:
    try:
        with path.open("rb") as source:
            return source.read(4) in MACH_O_MAGIC
    except OSError:
        return False


def _executable_name(info: Path) -> str | None:
    with info.open("rb") as source:
        name = plistlib.load(source).get("CFBundleExecutable")
    return name if isinstance(name, str) else None


def main_executables(bundle: Path) -> set[Path]:
    """The executables that signing `bundle` itself signs: the one its Info.plist names, in every framework version."""
    result = set()
    app_info = bundle / "Contents/Info.plist"
    if app_info.is_file() and (name := _executable_name(app_info)):
        result.add(bundle / "Contents/MacOS" / name)
    for info in bundle.glob("Versions/*/Resources/Info.plist"):
        if name := _executable_name(info):
            result.add(info.parent.parent / name)
    return result


def nested_code(app: Path) -> list[Path]:
    """Every nested bundle and every Mach-O that no bundle's signature covers, deepest first.

    Nothing is looked up by name: whatever the bundle contains is found, so a helper executable added to
    Contents/MacOS or Contents/Helpers is signed too. Symbolic links are never followed.
    """
    bundles: list[Path] = []
    executables: list[Path] = []
    for folder, directories, files in os.walk(app):
        for name in directories:
            path = Path(folder, name)
            if path.suffix in NESTED_BUNDLE_SUFFIXES and not path.is_symlink():
                bundles.append(path)
        for name in files:
            path = Path(folder, name)
            if not path.is_symlink() and is_mach_o(path):
                executables.append(path)
    covered = main_executables(app).union(*(main_executables(bundle) for bundle in bundles))
    units = bundles + [path for path in executables if path not in covered]
    return sorted(units, key=lambda path: (-len(path.parts), str(path)))


def sign_bundle(app: Path, identity: str, entitlements: Path, *, timestamp: bool) -> None:
    """Hardened-runtime signature for everything in `app`; nested code keeps its identifier and entitlements."""
    flags = ["codesign", "--force", "--options", "runtime", "--timestamp" if timestamp else "--timestamp=none", "--sign", identity]
    for code in nested_code(app):
        subprocess.run([*flags, "--preserve-metadata=identifier,entitlements", str(code)], check=True)
    subprocess.run([*flags, "--entitlements", str(entitlements), str(app)], check=True)
