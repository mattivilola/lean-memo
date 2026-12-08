# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Read CHANGELOG.md: an `## Unreleased` section, then `## 1.2.3 - 2026-12-08` sections of bullet points."""

from __future__ import annotations

import re

UNRELEASED = "Unreleased"
_HEADING = re.compile(r"^## (.+?)[ \t]*$", re.MULTILINE)


def release_heading(version: str, date: str) -> str:
    return f"{version} - {date}"


def sections(text: str) -> list[tuple[str, str]]:
    """Every `## ` section as (heading, body); the body has its surrounding blank lines removed."""
    headings = list(_HEADING.finditer(text))
    result = []
    for index, match in enumerate(headings):
        end = headings[index + 1].start() if index + 1 < len(headings) else len(text)
        result.append((match.group(1), text[match.end():end].strip()))
    return result


def unreleased(text: str) -> str:
    """The notes waiting for the next release; empty when there are none or the section is missing."""
    return next((body for heading, body in sections(text) if heading == UNRELEASED), "")


def release_notes(text: str, version: str) -> str:
    """The notes of `version`; empty when it has no section or the section is empty."""
    pattern = re.compile(rf"{re.escape(version)} - \d{{4}}-\d{{2}}-\d{{2}}")
    return next((body for heading, body in sections(text) if pattern.fullmatch(heading)), "")
