#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Start the next release: turn the changelog's Unreleased notes into a new version's section and write VERSION.

Patch and minor bumps are the default. A major bump needs the owner's explicit request: pass --yes-major.
This changes two files and does not commit.
"""

from __future__ import annotations

import argparse
import datetime
import os
import re
import sys
from pathlib import Path

import changelog

ROOT = Path(__file__).resolve().parents[1]
VERSION_PATTERN = re.compile(r"\d+\.\d+\.\d+\Z")


class BumpError(RuntimeError):
    pass


def next_version(current: str, part: str) -> str:
    if not VERSION_PATTERN.fullmatch(current):
        raise BumpError("VERSION must be a three-part numeric version such as 0.1.1")
    major, minor, patch = (int(number) for number in current.split("."))
    if part == "major":
        return f"{major + 1}.0.0"
    if part == "minor":
        return f"{major}.{minor + 1}.0"
    return f"{major}.{minor}.{patch + 1}"


def bump(current: str, part: str, text: str, today: datetime.date, *, yes_major: bool = False) -> tuple[str, str]:
    """The new version and the new changelog text. Raises BumpError instead of producing a half-made release."""
    if part not in ("patch", "minor", "major"):
        raise BumpError("The part to bump is patch, minor or major")
    if part == "major" and not yes_major:
        raise BumpError("A major version needs the owner's explicit request: pass --yes-major")
    version = next_version(current, part)
    if not changelog.unreleased(text):
        raise BumpError("CHANGELOG.md has no notes under '## Unreleased'; write what changed for users first")
    if any(heading.startswith(f"{version} ") or heading == version for heading, _ in changelog.sections(text)):
        raise BumpError(f"CHANGELOG.md already has a section for {version}")
    heading = f"## {changelog.UNRELEASED}"
    replacement = f"{heading}\n\n## {changelog.release_heading(version, today.isoformat())}"
    return version, re.sub(rf"^{re.escape(heading)}[ \t]*$", lambda _: replacement, text, count=1, flags=re.MULTILINE)


def write_atomically(path: Path, content: str) -> None:
    temporary = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    temporary.write_text(content, encoding="utf-8")
    os.replace(temporary, path)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("part", choices=("patch", "minor", "major"))
    parser.add_argument("--yes-major", action="store_true", help="confirm a major bump the owner asked for")
    args = parser.parse_args()
    try:
        current = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
        text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
        version, new_text = bump(current, args.part, text, datetime.date.today(), yes_major=args.yes_major)
        write_atomically(ROOT / "CHANGELOG.md", new_text)
        write_atomically(ROOT / "VERSION", version + "\n")
    except (BumpError, OSError) as error:
        print(f"bump_version: {error}", file=sys.stderr)
        return 1
    print(f"Version {current} -> {version}. Review CHANGELOG.md and VERSION, then commit them.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
