#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Build, notarize, stage, publish, and install Lean Memo releases."""

from __future__ import annotations

import argparse
import base64
import contextlib
import fcntl
import hashlib
import html
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any, Callable, Iterator

import changelog
import signing

ROOT = Path(__file__).resolve().parents[1]
REPO = "mattivilola/lean-memo"
APP_NAME = "Lean Memo"
APP_ID = "com.mattivilola.leanmemo"
PRODUCT = "LeanMemo"
DMG_NAME = "Lean-Memo.dmg"
DMG_VOLUME_NAME = "Lean Memo"
CHECKSUM_NAME = f"{DMG_NAME}.sha256"
APPCAST_NAME = "appcast.xml"
RELEASE_FILES = (DMG_NAME, APPCAST_NAME, CHECKSUM_NAME)
VERSION_PATTERN = re.compile(r"\d+\.\d+\.\d+\Z")
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DEFAULT_IDENTITY = "Developer ID Application: Matti Vilola (MM233FKU38)"
DEFAULT_NOTARY_PROFILE = "lean-memo"
DEFAULT_SPARKLE_ACCOUNT = "LeanMemo"
PUBLIC_KEY_FILE = ROOT / "release/sparkle-public-key.txt"
CHANGELOG_FILE = ROOT / "CHANGELOG.md"
ENTITLEMENTS = ROOT / "script/LeanMemo.entitlements"
SPARKLE_BIN = ROOT / ".build/artifacts/sparkle/Sparkle/bin"
FEED_URL = f"https://github.com/{REPO}/releases/latest/download/{APPCAST_NAME}"
ASSET_BASE_URL = f"https://github.com/{REPO}/releases/download"
INSTALL_PATH = Path(f"/Applications/{APP_NAME}.app")
SYSTEM_REQUIREMENT = "Requires macOS 26 or later and Apple silicon."
# GitHub lists a draft release a moment after it is created.
DRAFT_READ_ATTEMPTS = 6
DRAFT_READ_PAUSE = 10.0


class ReleaseError(RuntimeError):
    pass


def command(
    args: list[str],
    *,
    cwd: Path = ROOT,
    env: dict[str, str] | None = None,
    capture: bool = False,
    check: bool = True,
) -> subprocess.CompletedProcess[str]:
    try:
        result = subprocess.run(
            args,
            cwd=cwd,
            env=env,
            text=True,
            stdout=subprocess.PIPE if capture else None,
            stderr=subprocess.PIPE if capture else None,
            check=False,
        )
    except FileNotFoundError as error:
        raise ReleaseError(f"Required command was not found: {args[0]}") from error
    if check and result.returncode:
        detail = (result.stderr or result.stdout or "").strip()
        if len(detail) > 1800:
            detail = detail[-1800:]
        message = f"{Path(args[0]).name} exited with status {result.returncode}"
        if detail:
            message += f": {detail}"
        raise ReleaseError(message)
    return result


def current_version() -> str:
    path = ROOT / "VERSION"
    if not path.is_file():
        raise ReleaseError("VERSION is missing")
    value = path.read_text(encoding="utf-8").strip()
    if not VERSION_PATTERN.fullmatch(value):
        raise ReleaseError("VERSION must be a three-part numeric version such as 0.1.1")
    return value


def check_version(value: str) -> str:
    expected = current_version()
    if value != expected:
        raise ReleaseError(f"Requested version {value} does not match VERSION ({expected})")
    return value


def sparkle_account() -> str:
    return os.environ.get("SPARKLE_KEYCHAIN_ACCOUNT", DEFAULT_SPARKLE_ACCOUNT)


def versioned_download_url(version: str) -> str:
    return f"{ASSET_BASE_URL}/v{version}/{DMG_NAME}"


def appcast_download_url(version: str) -> str:
    return f"{ASSET_BASE_URL}/v{version}/{APPCAST_NAME}"


def stage_path(version: str) -> Path:
    return ROOT / "dist" / "releases" / f"v{version}"


def app_path(stage: Path) -> Path:
    return stage / f"{APP_NAME}.app"


def validate_source_revision(info: dict[str, Any], source_sha: str) -> None:
    if info.get("LeanMemoSourceRevision") != source_sha:
        raise ReleaseError("Release app source revision does not match the clean HEAD commit")


def digest(path: Path) -> str:
    hasher = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            hasher.update(block)
    return hasher.hexdigest()


# MARK: Release notes

def release_notes(version: str) -> str:
    """The user-facing notes of `version` from CHANGELOG.md; a release without them is refused."""
    if not CHANGELOG_FILE.is_file():
        raise ReleaseError("CHANGELOG.md is missing")
    notes = changelog.release_notes(CHANGELOG_FILE.read_text(encoding="utf-8"), version)
    if not notes:
        raise ReleaseError(
            f"CHANGELOG.md has no notes for {version}. Write what changed for users under '## Unreleased' "
            "and run: make bump PART=patch"
        )
    return notes


_LINK = re.compile(r"\[([^\]]+)\]\((https?://[^\s)]+)\)")
_BOLD = re.compile(r"\*\*(.+?)\*\*")


def _inline_html(text: str) -> str:
    escaped = html.escape(text, quote=True)
    return _BOLD.sub(r"<strong>\1</strong>", _LINK.sub(r'<a href="\2">\1</a>', escaped))


def notes_html(markdown: str) -> str:
    """HTML for the Markdown subset the changelog uses: paragraphs, bullet lists, bold text and links.

    Everything else is escaped text. The result has no document or body tags, which makes Sparkle embed it in the appcast.
    """
    blocks: list[str] = []
    for block in re.split(r"\n\s*\n", markdown.strip()):
        lines = [line.rstrip() for line in block.splitlines()]
        if lines[0].startswith("- "):
            items: list[str] = []
            for line in lines:
                if line.startswith("- "):
                    items.append(line[2:].strip())
                elif items:
                    items[-1] += " " + line.strip()
            blocks.append("<ul>\n" + "\n".join(f"<li>{_inline_html(item)}</li>" for item in items) + "\n</ul>")
        else:
            blocks.append(f"<p>{_inline_html(' '.join(line.strip() for line in lines))}</p>")
    return "\n".join(blocks) + "\n"


def github_release_body(version: str) -> str:
    return release_notes(version) + "\n\n" + SYSTEM_REQUIREMENT + "\n"


# MARK: Bundle checks

def public_key() -> str:
    if not PUBLIC_KEY_FILE.is_file():
        raise ReleaseError(f"Missing {PUBLIC_KEY_FILE.relative_to(ROOT)}")
    value = PUBLIC_KEY_FILE.read_text(encoding="utf-8").strip()
    try:
        decoded = base64.b64decode(value, validate=True)
    except (ValueError, base64.binascii.Error) as error:
        raise ReleaseError("Sparkle public key is not valid base64") from error
    if len(decoded) != 32:
        raise ReleaseError("Sparkle EdDSA public key must decode to 32 bytes")
    return value


def check_app_metadata(
    path: Path,
    version: str,
    *,
    release_build: bool,
    source_sha: str | None = None,
) -> dict[str, Any]:
    info_path = path / "Contents/Info.plist"
    if not info_path.is_file():
        raise ReleaseError(f"App bundle is missing {info_path.relative_to(path)}")
    with info_path.open("rb") as source:
        info = plistlib.load(source)
    expected = {
        "CFBundleIdentifier": APP_ID,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": version,
    }
    for key, value in expected.items():
        if info.get(key) != value:
            raise ReleaseError(f"{path.name} has {key}={info.get(key)!r}; expected {value!r}")
    if release_build:
        # Only the official build carries the update feed and key, so these also prove the flavour.
        release_expected = {
            "SUFeedURL": FEED_URL,
            "SUPublicEDKey": public_key(),
            "SUEnableAutomaticChecks": True,
            "SUAutomaticallyUpdate": True,
            "SUScheduledCheckInterval": 86400,
            "SUEnableSystemProfiling": False,
            "SUVerifyUpdateBeforeExtraction": True,
            "SURequireSignedFeed": True,
        }
        for key, value in release_expected.items():
            if info.get(key) != value:
                raise ReleaseError(f"Release app has unexpected {key} value; build it with OFFICIAL=1")
        if source_sha is not None:
            validate_source_revision(info, source_sha)
        if not (path / "Contents/Frameworks/Sparkle.framework").is_dir():
            raise ReleaseError("Release app does not contain Sparkle.framework")
        bundled_changelog = path / "Contents/Resources/CHANGELOG.md"
        if not bundled_changelog.is_file() or not changelog.release_notes(bundled_changelog.read_text(encoding="utf-8"), version):
            raise ReleaseError("Release app does not carry release notes for this version in Contents/Resources/CHANGELOG.md")
    executable = path / "Contents/MacOS" / str(info.get("CFBundleExecutable", PRODUCT))
    if not executable.is_file():
        raise ReleaseError(f"App bundle executable is missing: {executable}")
    if release_build:
        architectures = command(["lipo", "-archs", str(executable)], capture=True).stdout or ""
        if architectures.strip() != "arm64":
            raise ReleaseError(f"Release is for Apple silicon; executable architectures are {architectures.strip()!r}")
    return info


@contextlib.contextmanager
def exclusive_bundle_lock(bundle: Path, *, require_lock_file: bool = True) -> Iterator[None]:
    lock_path = bundle / "Contents/Resources/Build.lock"
    if not lock_path.is_file():
        if require_lock_file:
            raise ReleaseError(f"{bundle} has no Build.lock; refusing an unsafe replacement")
        yield
        return
    with lock_path.open("rb") as lock:
        try:
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ReleaseError(f"{bundle} is running; quit Lean Memo before continuing") from error
        try:
            yield
        finally:
            fcntl.flock(lock.fileno(), fcntl.LOCK_UN)


def load_state(stage: Path, version: str, source_sha: str) -> dict[str, Any]:
    path = stage / "release-state.json"
    if not path.exists():
        return {
            "version": version,
            "tag": f"v{version}",
            "repo": REPO,
            "source_sha": source_sha,
            "bundle_identifier": APP_ID,
            "artifacts": {},
        }
    try:
        state = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ReleaseError(f"Cannot read staged release state {path}") from error
    expected = {
        "version": version,
        "tag": f"v{version}",
        "repo": REPO,
        "source_sha": source_sha,
        "bundle_identifier": APP_ID,
    }
    for key, value in expected.items():
        if state.get(key) != value:
            raise ReleaseError(f"Existing staging state has a different {key}; preserving it at {path}")
    if not isinstance(state.get("artifacts"), dict):
        raise ReleaseError("Staged release state has an invalid artifact map")
    return state


def save_state(stage: Path, state: dict[str, Any]) -> None:
    path = stage / "release-state.json"
    temporary = stage / f".release-state.{os.getpid()}.tmp"
    temporary.write_text(json.dumps(state, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(temporary, path)


# MARK: GitHub

def repo_status() -> tuple[str, str]:
    status = command(["git", "status", "--porcelain", "--untracked-files=normal"], capture=True).stdout or ""
    if status.strip():
        raise ReleaseError("Release requires a clean working tree. Commit the intended source first.\n" + status.rstrip())
    sha = (command(["git", "rev-parse", "HEAD^{commit}"], capture=True).stdout or "").strip()
    if not re.fullmatch(r"[0-9a-f]{40,64}", sha):
        raise ReleaseError("Could not resolve the current source commit")
    return sha, status


def gh_api(path: str) -> dict[str, Any] | list[Any] | None:
    result = command(["gh", "api", f"repos/{REPO}/{path}"], capture=True, check=False)
    if result.returncode:
        error = (result.stderr or "").lower()
        if "http 404" in error or "not found" in error or (
            path.startswith("commits/") and "http 422" in error and "no commit found for sha" in error
        ):
            # GitHub's tag endpoint excludes unpublished drafts. Query the
            # authenticated release list rather than creating a second draft.
            if path.startswith("releases/tags/"):
                tag = path.removeprefix("releases/tags/")
                page = 1
                while True:
                    releases = gh_api(f"releases?per_page=100&page={page}")
                    if not isinstance(releases, list):
                        raise ReleaseError("Cannot enumerate GitHub draft releases")
                    matches = [r for r in releases if isinstance(r, dict) and r.get("tag_name") == tag]
                    if len(matches) > 1:
                        raise ReleaseError(f"Multiple GitHub releases use {tag}; inspect them before continuing")
                    if matches:
                        return matches[0]
                    if len(releases) < 100:
                        break
                    page += 1
            return None
        detail = (result.stderr or result.stdout or "").strip()
        raise ReleaseError(f"GitHub API request failed for {path}: {detail}")
    try:
        return json.loads(result.stdout or "null")
    except json.JSONDecodeError as error:
        raise ReleaseError(f"GitHub returned invalid JSON for {path}") from error


def created_draft(tag: str) -> dict[str, Any] | list[Any] | None:
    """Reads the draft release just created, waiting for GitHub to list it."""
    for attempt in range(DRAFT_READ_ATTEMPTS):
        if attempt:
            time.sleep(DRAFT_READ_PAUSE)
        draft = gh_api(f"releases/tags/{tag}")
        if draft is not None:
            return draft
    return None


def remote_release_state(version: str, source_sha: str) -> dict[str, Any] | None:
    tag = f"v{version}"
    release = gh_api(f"releases/tags/{tag}")
    commit = gh_api(f"commits/{tag}")
    tag_sha = commit.get("sha") if isinstance(commit, dict) else None
    if tag_sha and tag_sha != source_sha:
        raise ReleaseError(f"GitHub tag {tag} points at {tag_sha}, not source HEAD {source_sha}")
    if isinstance(release, dict):
        if tag_sha != source_sha and not (
            tag_sha is None and release.get("draft") and release.get("target_commitish") == source_sha
        ):
            raise ReleaseError(f"Could not verify that GitHub release {tag} targets {source_sha}")
        if not release.get("draft", False):
            raise ReleaseError(f"GitHub release {tag} is already published and will not be replaced")
        return release
    if tag_sha and tag_sha != source_sha:
        raise ReleaseError(f"GitHub tag {tag} already exists at a different source commit")
    return None


def check_remote_source(source_sha: str) -> None:
    result = gh_api(f"commits/{source_sha}")
    if not isinstance(result, dict) or result.get("sha") != source_sha:
        raise ReleaseError(f"Source commit {source_sha} is not available in GitHub repository {REPO}; push it before publishing")


def require_forward_release(version: str) -> None:
    latest = gh_api("releases/latest")
    if latest is None:
        return
    tag = latest.get("tag_name", "") if isinstance(latest, dict) else ""
    previous = tag.removeprefix("v")
    if not VERSION_PATTERN.fullmatch(previous):
        raise ReleaseError("Latest GitHub release has an unrecognized version; inspect it before publishing")
    if tuple(map(int, version.split("."))) < tuple(map(int, previous.split("."))):
        raise ReleaseError(f"Refusing to make {version} latest over newer published version {previous}")


# MARK: Prerequisites

def check_local_tools() -> list[str]:
    required = ["python3", "swift", "xcrun", "codesign", "security", "spctl", "ditto", "lipo", "hdiutil", "gh", "pgrep"]
    missing = [name for name in required if shutil.which(name) is None]
    for name in ("generate_keys", "generate_appcast", "sign_update"):
        if not (SPARKLE_BIN / name).is_file():
            missing.append(str(SPARKLE_BIN.relative_to(ROOT) / name))
    return missing


def sparkle_key_instructions(account: str) -> str:
    tools = SPARKLE_BIN.relative_to(ROOT)
    return (
        "Create the Sparkle signing key once. The private key stays in your login Keychain; the public key is committed:\n"
        f"  {tools}/generate_keys --account {account}\n"
        f"  {tools}/generate_keys --account {account} -p > release/sparkle-public-key.txt\n"
        "Back the private key up in a password manager, then delete the exported file:\n"
        f"  {tools}/generate_keys --account {account} -x sparkle-private-key.txt\n"
        "(The tools exist after `swift package resolve`.)"
    )


def keychain_public_key(account: str) -> str:
    result = command([str(SPARKLE_BIN / "generate_keys"), "--account", account, "-p"], capture=True, check=False)
    key = (result.stdout or "").strip()
    if result.returncode or not key:
        raise ReleaseError(f"Sparkle signing key {account!r} is not in the login Keychain")
    return key


def verify_sparkle_key(account: str) -> str:
    key = keychain_public_key(account)
    if key != public_key():
        raise ReleaseError("Keychain Sparkle public key does not match release/sparkle-public-key.txt")
    return key


def verify_signing_identity(identity: str) -> None:
    identity_list = command(["security", "find-identity", "-v", "-p", "codesigning"], capture=True).stdout or ""
    if identity not in identity_list or "Developer ID Application" not in identity:
        raise ReleaseError(f"Signing identity is not available as a Developer ID Application: {identity}")


def verify_notary_profile(profile: str) -> None:
    result = command(
        ["xcrun", "notarytool", "history", "--keychain-profile", profile, "--output-format", "json"],
        capture=True,
        check=False,
    )
    if result.returncode:
        raise ReleaseError(f"Notary profile {profile!r} could not be read by notarytool")


def verify_github_auth() -> None:
    result = command(["gh", "auth", "status", "--hostname", "github.com"], capture=True, check=False)
    if result.returncode:
        raise ReleaseError("GitHub CLI is not authenticated for github.com; run: gh auth login")
    repository = command(["gh", "api", f"repos/{REPO}", "--jq", ".full_name"], capture=True, check=False)
    if repository.returncode or (repository.stdout or "").strip() != REPO:
        raise ReleaseError(f"GitHub repository {REPO} is not accessible with this login")


def doctor(version: str) -> None:
    """Checks every prerequisite and reports each one; fails when any is missing."""
    check_version(version)
    if platform.system() != "Darwin":
        raise ReleaseError("Release signing and notarization must run on macOS")
    identity = os.environ.get("CODESIGN_IDENTITY", DEFAULT_IDENTITY)
    profile = os.environ.get("NOTARY_KEYCHAIN_PROFILE", DEFAULT_NOTARY_PROFILE)
    account = sparkle_account()

    def tools() -> str:
        missing = check_local_tools()
        if missing:
            raise ReleaseError("missing " + ", ".join(missing) + " (the Sparkle tools come from `swift package resolve`)")
        return "present"

    def key_file() -> str:
        try:
            public_key()
        except ReleaseError as error:
            raise ReleaseError(f"{error}\n{sparkle_key_instructions(account)}") from error
        return str(PUBLIC_KEY_FILE.relative_to(ROOT))

    def keychain_key() -> str:
        try:
            verify_sparkle_key(account)
        except ReleaseError as error:
            raise ReleaseError(f"{error}\n{sparkle_key_instructions(account)}") from error
        return f"account {account}, matches the public key file"

    def reports(detail: str, verify: Callable[[], None]) -> Callable[[], str]:
        def run() -> str:
            verify()
            return detail
        return run

    checks: list[tuple[str, Callable[[], str]]] = [
        ("Release tools", tools),
        ("Developer ID identity", reports(identity, lambda: verify_signing_identity(identity))),
        ("Notary profile", reports(profile, lambda: verify_notary_profile(profile))),
        ("GitHub login and repository", reports(REPO, verify_github_auth)),
        ("Sparkle public key file", key_file),
        ("Sparkle signing key in the Keychain", keychain_key),
    ]
    failed = 0
    print(f"Lean Memo {version}")
    for label, check in checks:
        try:
            print(f"  ok       {label}: {check()}")
        except ReleaseError as error:
            failed += 1
            print(f"  MISSING  {label}: {error}")
    if failed:
        raise ReleaseError(f"{failed} release prerequisite{'s are' if failed != 1 else ' is'} missing")
    print("Every release prerequisite is in place.")


# MARK: Notarization

def notarize(stage: Path, state: dict[str, Any], profile: str, *, label: str, submission: Path) -> None:
    """Submits `submission` to Apple, or resumes the submission already made for `label`, and waits for Accepted."""
    id_key, status_key = f"{label}_notary_submission_id", f"{label}_notary_status"
    request_id = state.get(id_key)
    if not request_id:
        for previous_receipt in sorted(stage.glob(f"notary-{label}-submit-*.json"), reverse=True):
            try:
                previous = json.loads(previous_receipt.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                continue
            request_id = previous.get("id") or previous.get("submissionId")
            if request_id:
                state[id_key] = request_id
                save_state(stage, state)
                break
    if request_id:
        args = ["xcrun", "notarytool", "wait", str(request_id), "--keychain-profile", profile, "--output-format", "json"]
        receipt_name = f"notary-{label}-wait-{request_id}-{time.time_ns()}.json"
    else:
        args = [
            "xcrun", "notarytool", "submit", str(submission),
            "--keychain-profile", profile, "--wait", "--no-s3-acceleration", "--output-format", "json",
        ]
        receipt_name = f"notary-{label}-submit-{time.time_ns()}.json"
    result = command(args, capture=True, check=False)
    receipt_path = stage / receipt_name
    receipt_path.write_text(result.stdout or result.stderr or "{}\n", encoding="utf-8")
    try:
        receipt = json.loads(result.stdout or "{}")
    except json.JSONDecodeError as error:
        raise ReleaseError(f"Notary response was not JSON; retained at {receipt_path}") from error
    request_id = receipt.get("id") or receipt.get("submissionId") or request_id
    status = str(receipt.get("status", "")).lower().replace(" ", "")
    if request_id:
        state[id_key] = request_id
    state[status_key] = receipt.get("status")
    save_state(stage, state)
    if result.returncode and not request_id:
        raise ReleaseError(f"Notarization command failed; response retained at {receipt_path}")
    if status != "accepted":
        if request_id:
            log = command(
                ["xcrun", "notarytool", "log", str(request_id), "--keychain-profile", profile],
                capture=True,
                check=False,
            )
            if log.stdout:
                (stage / f"notary-{label}-log-{request_id}-{time.time_ns()}.json").write_text(log.stdout, encoding="utf-8")
        if status == "inprogress":
            raise ReleaseError(f"Notarization of the {label} is still in progress for {request_id}; rerun make release to resume")
        raise ReleaseError(f"Notarization of the {label} did not return Accepted (status: {receipt.get('status', 'unknown')}); receipt retained")
    if not request_id:
        raise ReleaseError("Notary accepted the submission but did not return a submission ID")
    state[status_key] = "Accepted"
    save_state(stage, state)


def notarize_app(stage: Path, state: dict[str, Any], profile: str) -> None:
    submission = stage / f"{APP_NAME.replace(' ', '-')}.pre-notary.zip"
    if not submission.exists():
        temporary = stage / f".pre-notary-{os.getpid()}.tmp.zip"
        command(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(app_path(stage)), str(temporary)])
        os.rename(temporary, submission)
    notarize(stage, state, profile, label="app", submission=submission)


# MARK: Signing and verification

def codesign_details(bundle: Path) -> str:
    result = command(["codesign", "-dv", "--verbose=4", str(bundle)], capture=True, check=False)
    return (result.stdout or "") + (result.stderr or "")


def has_secure_signature(details: str, identity: str, *, hardened: bool = True) -> bool:
    """`codesign -dv` output of code signed by `identity` with a secure timestamp, and the hardened runtime unless it is a disk image."""
    return identity in details and "Timestamp=" in details and (not hardened or "runtime" in details)


def sign_app(bundle: Path, identity: str) -> None:
    """Hardened-runtime signature with a secure timestamp, inside out: every nested Mach-O and bundle, then the app."""
    try:
        signing.sign_bundle(bundle, identity, ENTITLEMENTS, timestamp=True)
    except subprocess.CalledProcessError as error:
        raise ReleaseError(f"codesign exited with status {error.returncode} while signing {bundle.name}") from error


def verify_signed_app(bundle: Path, identity: str, version: str, source_sha: str | None = None) -> None:
    check_app_metadata(bundle, version, release_build=True, source_sha=source_sha)
    command(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(bundle)])
    details = codesign_details(bundle)
    if identity not in details:
        raise ReleaseError(f"App signature does not match the requested Developer ID identity: {identity}")
    if "flags=" not in details or "runtime" not in details:
        raise ReleaseError("App signature does not show hardened runtime")
    if "Timestamp=" not in details:
        raise ReleaseError("App signature is missing a secure timestamp")
    for code in signing.nested_code(bundle):
        if not has_secure_signature(codesign_details(code), identity):
            raise ReleaseError(f"{code.relative_to(bundle)} is not signed with the hardened runtime and a secure timestamp")
    entitlements = command(["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)], capture=True, check=False)
    if "com.apple.security.device.audio-input" not in ((entitlements.stdout or "") + (entitlements.stderr or "")):
        raise ReleaseError("App signature lost the audio-input entitlement")


def verify_gatekeeper_app(bundle: Path) -> None:
    command(["xcrun", "stapler", "validate", str(bundle)])
    command(["spctl", "--assess", "--type", "execute", "--verbose=4", str(bundle)])


def verify_signed_dmg(dmg: Path, identity: str) -> None:
    command(["codesign", "--verify", "--strict", "--verbose=2", str(dmg)])
    if not has_secure_signature(codesign_details(dmg), identity, hardened=False):
        raise ReleaseError(f"{dmg.name} is not signed by {identity} with a secure timestamp")


def verify_gatekeeper_dmg(dmg: Path) -> None:
    command(["xcrun", "stapler", "validate", str(dmg)])
    command(["spctl", "--assess", "--type", "open", "--context", "context:primary-signature", "--verbose=4", str(dmg)])


@contextlib.contextmanager
def mounted(dmg: Path) -> Iterator[Path]:
    """Mounts `dmg` read-only without Finder for the duration of the block."""
    with tempfile.TemporaryDirectory(prefix="leanmemo-dmg-") as parent:
        mountpoint = Path(parent) / "volume"
        mountpoint.mkdir()
        command(["hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-noverify", "-mountpoint", str(mountpoint), str(dmg)], capture=True)
        try:
            yield mountpoint
        finally:
            command(["hdiutil", "detach", str(mountpoint)], capture=True, check=False)


def verify_dmg_contents(dmg: Path, identity: str, version: str, source_sha: str | None) -> None:
    """The DMG holds exactly the notarized app and the Applications link."""
    with mounted(dmg) as volume:
        names = sorted(path.name for path in volume.iterdir() if not path.name.startswith("."))
        if names != ["Applications", f"{APP_NAME}.app"]:
            raise ReleaseError(f"{dmg.name} contains {names}; expected the app and an Applications link")
        link = volume / "Applications"
        if not link.is_symlink() or os.readlink(link) != "/Applications":
            raise ReleaseError(f"{dmg.name} has no Applications link to /Applications")
        bundle = volume / f"{APP_NAME}.app"
        verify_signed_app(bundle, identity, version, source_sha)
        verify_gatekeeper_app(bundle)


def build_dmg(app: Path, destination: Path, identity: str) -> None:
    """A compressed DMG with the app and an Applications link, signed, written to `destination` only when complete."""
    temporary = destination.parent / f".{destination.stem}.{os.getpid()}.tmp.dmg"
    with tempfile.TemporaryDirectory(dir=destination.parent, prefix=".dmg-source-") as source:
        command(["ditto", str(app), str(Path(source) / app.name)])
        os.symlink("/Applications", Path(source) / "Applications")
        command([
            "hdiutil", "create", "-volname", DMG_VOLUME_NAME, "-srcfolder", source,
            "-fs", "APFS", "-format", "UDZO", "-ov", str(temporary),
        ], capture=True)
    command(["codesign", "--force", "--timestamp", "--sign", identity, str(temporary)])
    os.rename(temporary, destination)


# MARK: Appcast

def validate_appcast(path: Path, version: str, archive_size: int, notes: str | None = None) -> None:
    try:
        root = ET.parse(path).getroot()
    except (ET.ParseError, OSError) as error:
        raise ReleaseError(f"Sparkle appcast is not valid XML: {path}") from error
    items = root.findall(".//item")
    if len(items) != 1:
        raise ReleaseError("A version release appcast must contain exactly one update item")
    item = items[0]
    enclosure = item.find("enclosure")
    if enclosure is None:
        raise ReleaseError("Sparkle appcast has no enclosure")
    if enclosure.get("url") != versioned_download_url(version):
        raise ReleaseError("Sparkle enclosure URL does not point at this version's GitHub asset")
    if enclosure.get("length") != str(archive_size):
        raise ReleaseError("Sparkle enclosure length does not match the release DMG")
    signed_version = (
        enclosure.get(f"{{{SPARKLE_NS}}}version")
        or item.get(f"{{{SPARKLE_NS}}}version")
        or item.findtext(f"{{{SPARKLE_NS}}}version")
    )
    if signed_version != version:
        raise ReleaseError(f"Sparkle appcast item version {signed_version!r} does not match {version}")
    if not enclosure.get(f"{{{SPARKLE_NS}}}edSignature"):
        raise ReleaseError("Sparkle appcast enclosure is missing its EdDSA update signature")
    if notes is not None and notes.strip() not in (item.findtext("description") or ""):
        raise ReleaseError("Sparkle appcast does not carry this version's release notes")


def verify_appcast_signature(path: Path) -> None:
    command([str(SPARKLE_BIN / "sign_update"), "--verify", "--account", sparkle_account(), str(path)])


def verify_archive_signature(archive: Path, appcast_path: Path) -> None:
    try:
        root = ET.parse(appcast_path).getroot()
    except (ET.ParseError, OSError) as error:
        raise ReleaseError(f"Sparkle appcast is not valid XML: {appcast_path}") from error
    item = root.find(".//item")
    enclosure = item.find("enclosure") if item is not None else None
    signature = enclosure.get(f"{{{SPARKLE_NS}}}edSignature") if enclosure is not None else None
    if not signature:
        raise ReleaseError("Sparkle appcast enclosure has no EdDSA signature for the DMG")
    command([str(SPARKLE_BIN / "sign_update"), "--verify", "--account", sparkle_account(), str(archive), signature])


def existing_artifact(stage: Path, name: str, state: dict[str, Any]) -> Path:
    path = stage / name
    if not path.is_file():
        raise ReleaseError(f"Staged release asset is missing: {path}")
    recorded = state["artifacts"].get(name)
    actual_sha = digest(path)
    actual_size = path.stat().st_size
    if recorded and (recorded.get("sha256") != actual_sha or recorded.get("size") != actual_size):
        raise ReleaseError(f"Staged release asset changed after it was recorded: {name}")
    state["artifacts"][name] = {"sha256": actual_sha, "size": actual_size}
    return path


def ensure_artifact(stage: Path, state: dict[str, Any], name: str) -> None:
    """Records a finished staged file, or checks that it is still what was recorded."""
    if name in state["artifacts"]:
        existing_artifact(stage, name, state)
        save_state(stage, state)
    else:
        record_artifact(stage, state, stage / name)


def generate_appcast(stage: Path, version: str, archive: Path, notes: str) -> Path:
    output = stage / APPCAST_NAME
    input_dir = stage / "appcast-input"
    input_dir.mkdir(exist_ok=True)
    input_archive = input_dir / DMG_NAME
    if not input_archive.exists():
        temporary_input = input_dir / f".{DMG_NAME}.copy-{os.getpid()}"
        try:
            os.link(archive, temporary_input)
        except OSError:
            shutil.copy2(archive, temporary_input)
        os.rename(temporary_input, input_archive)
    elif digest(input_archive) != digest(archive):
        raise ReleaseError("Existing Sparkle input archive does not match the notarized release DMG")
    # Sparkle takes the release notes from a file named like the archive and embeds HTML without document tags.
    (input_dir / f"{input_archive.stem}.html").write_text(notes_html(notes), encoding="utf-8")
    tool = SPARKLE_BIN / "generate_appcast"
    pending_output = stage / f".appcast-{os.getpid()}.pending.xml"
    command([
        str(tool), "--account", sparkle_account(),
        "--download-url-prefix", f"{ASSET_BASE_URL}/v{version}/",
        "--maximum-versions", "1", "--maximum-deltas", "0", "--versions", version,
        "-o", str(pending_output), str(input_dir),
    ])
    validate_appcast(pending_output, version, archive.stat().st_size, notes_html(notes))
    verify_appcast_signature(pending_output)
    os.rename(pending_output, output)
    return output


def record_artifact(stage: Path, state: dict[str, Any], path: Path) -> None:
    state["artifacts"][path.name] = {"sha256": digest(path), "size": path.stat().st_size}
    save_state(stage, state)


def checksum_text(archive: Path) -> str:
    return f"{digest(archive)}  {DMG_NAME}\n"


# MARK: Release

def release(version: str) -> None:
    check_version(version)
    if platform.system() != "Darwin":
        raise ReleaseError("Release signing and notarization must run on macOS")
    missing = check_local_tools()
    if missing:
        raise ReleaseError("Missing release tools: " + ", ".join(missing))
    notes = release_notes(version)
    source_sha, _ = repo_status()
    local_app = ROOT / "dist" / f"{APP_NAME}.app"
    stage = stage_path(version)
    staged_app = app_path(stage)
    state_path = stage / "release-state.json"
    if state_path.is_file():
        state = load_state(stage, version, source_sha)
        if staged_app.exists():
            check_app_metadata(staged_app, version, release_build=True, source_sha=source_sha)
    elif stage.exists() and any(stage.iterdir()):
        raise ReleaseError(f"Existing staging has no matching release state; preserving it at {stage}")
    else:
        state = None

    identity = os.environ.get("CODESIGN_IDENTITY", DEFAULT_IDENTITY)
    profile = os.environ.get("NOTARY_KEYCHAIN_PROFILE", DEFAULT_NOTARY_PROFILE)
    public_key()
    verify_sparkle_key(sparkle_account())
    verify_signing_identity(identity)
    verify_notary_profile(profile)
    verify_github_auth()
    check_remote_source(source_sha)
    remote_release_state(version, source_sha)
    stage.mkdir(parents=True, exist_ok=True)
    if state is None:
        state = load_state(stage, version, source_sha)
    save_state(stage, state)

    if not staged_app.exists():
        print(f"Building official Lean Memo {version} from {source_sha}…")
        build_env = os.environ.copy()
        build_env["LEANMEMO_OFFICIAL_BUILD"] = "1"
        command(["./script/build_and_run.sh", "--build-only"], env=build_env)
        check_app_metadata(local_app, version, release_build=True, source_sha=source_sha)
        temporary_app = stage / f".{APP_NAME}.app.copy-{os.getpid()}"
        if temporary_app.exists():
            raise ReleaseError(f"Copy staging path already exists and was preserved: {temporary_app}")
        with exclusive_bundle_lock(local_app):
            command(["ditto", str(local_app), str(temporary_app)])
        os.rename(temporary_app, staged_app)
        state["build_completed"] = True
        save_state(stage, state)
    check_app_metadata(staged_app, version, release_build=True, source_sha=source_sha)

    with exclusive_bundle_lock(staged_app):
        if not has_secure_signature(codesign_details(staged_app), identity):
            print(f"Signing {staged_app} with Developer ID and hardened runtime…")
            sign_app(staged_app, identity)
        verify_signed_app(staged_app, identity, version, source_sha)
        state["signature_verified"] = True
        save_state(stage, state)
        if command(["xcrun", "stapler", "validate", str(staged_app)], capture=True, check=False).returncode:
            notarize_app(stage, state, profile)
            command(["xcrun", "stapler", "staple", str(staged_app)])
        verify_gatekeeper_app(staged_app)
        state["app_stapled"] = True
        state["gatekeeper_verified"] = True
        save_state(stage, state)

        dmg = stage / DMG_NAME
        if not dmg.exists():
            print(f"Building {DMG_NAME}…")
            build_dmg(staged_app, dmg, identity)
        verify_signed_dmg(dmg, identity)
        state["dmg_signed"] = True
        save_state(stage, state)
        if command(["xcrun", "stapler", "validate", str(dmg)], capture=True, check=False).returncode:
            notarize(stage, state, profile, label="dmg", submission=dmg)
            command(["xcrun", "stapler", "staple", str(dmg)])
        verify_gatekeeper_dmg(dmg)
        verify_dmg_contents(dmg, identity, version, source_sha)
        state["dmg_stapled"] = True
        state["dmg_gatekeeper_verified"] = True
        ensure_artifact(stage, state, DMG_NAME)

        appcast = stage / APPCAST_NAME
        if appcast.exists():
            validate_appcast(appcast, version, dmg.stat().st_size, notes_html(notes))
            verify_appcast_signature(appcast)
        else:
            generate_appcast(stage, version, dmg, notes)
        verify_archive_signature(dmg, appcast)
        ensure_artifact(stage, state, APPCAST_NAME)

        checksum = stage / CHECKSUM_NAME
        if checksum.exists():
            if checksum.read_text(encoding="utf-8") != checksum_text(dmg):
                raise ReleaseError(f"Existing checksum file does not match {DMG_NAME}: {checksum}")
        else:
            temporary_checksum = stage / f".{checksum.name}.{os.getpid()}.tmp"
            temporary_checksum.write_text(checksum_text(dmg), encoding="utf-8")
            os.rename(temporary_checksum, checksum)
        ensure_artifact(stage, state, CHECKSUM_NAME)
        state["ready"] = True
        save_state(stage, state)

    print(f"Release artifacts are ready in {stage}")
    for name in RELEASE_FILES:
        print(f"  {name}: sha256 {state['artifacts'][name]['sha256']}")


def verify_staged_release(version: str, identity: str | None = None) -> tuple[Path, dict[str, Any]]:
    """Everything `publish` and `install` rely on, checked again from the files on disk."""
    check_version(version)
    identity = identity or os.environ.get("CODESIGN_IDENTITY", DEFAULT_IDENTITY)
    stage = stage_path(version)
    state_path = stage / "release-state.json"
    if not state_path.is_file():
        raise ReleaseError(f"No staged release exists for {version}; run make release first")
    try:
        state = json.loads(state_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ReleaseError(f"Cannot read staged release state {state_path}") from error
    for key, expected in {
        "version": version,
        "tag": f"v{version}",
        "repo": REPO,
        "bundle_identifier": APP_ID,
        "ready": True,
    }.items():
        if state.get(key) != expected:
            raise ReleaseError(f"Staged release state has an invalid {key}")
    source_sha = state.get("source_sha")
    if not isinstance(source_sha, str) or not re.fullmatch(r"[0-9a-f]{40,64}", source_sha):
        raise ReleaseError("Staged release has no valid source commit")
    if set(state.get("artifacts", {})) != set(RELEASE_FILES):
        raise ReleaseError("Staged release does not contain exactly the DMG, signed appcast, and checksum")
    for name in sorted(RELEASE_FILES):
        existing_artifact(stage, name, state)
    dmg = stage / DMG_NAME
    if (stage / CHECKSUM_NAME).read_text(encoding="utf-8") != checksum_text(dmg):
        raise ReleaseError("Staged SHA-256 file does not match the release DMG")
    for flag in ("app_stapled", "gatekeeper_verified", "dmg_stapled", "dmg_gatekeeper_verified"):
        if not state.get(flag):
            raise ReleaseError("Staged release does not record successful notarization and Gatekeeper validation")
    validate_appcast(stage / APPCAST_NAME, version, dmg.stat().st_size, notes_html(release_notes(version)))
    verify_appcast_signature(stage / APPCAST_NAME)
    verify_archive_signature(dmg, stage / APPCAST_NAME)
    verify_signed_app(app_path(stage), identity, version, source_sha)
    verify_gatekeeper_app(app_path(stage))
    verify_signed_dmg(dmg, identity)
    verify_gatekeeper_dmg(dmg)
    verify_dmg_contents(dmg, identity, version, source_sha)
    return stage, state


# MARK: Publish

def asset_map(release_data: dict[str, Any]) -> dict[str, dict[str, Any]]:
    assets = release_data.get("assets")
    if not isinstance(assets, list):
        raise ReleaseError("GitHub release response has no asset list")
    return {str(asset.get("name")): asset for asset in assets if isinstance(asset, dict)}


def download_and_verify_asset(tag: str, name: str, destination: Path, expected_sha: str, expected_size: int) -> None:
    destination.mkdir(parents=True, exist_ok=False)
    command(["gh", "release", "download", tag, "--repo", REPO, "--pattern", name, "--dir", str(destination)])
    downloaded = destination / name
    if not downloaded.is_file():
        raise ReleaseError(f"GitHub download did not produce asset {name}")
    if downloaded.stat().st_size != expected_size or digest(downloaded) != expected_sha:
        raise ReleaseError(f"Uploaded GitHub asset failed checksum verification: {name}")


def publish(version: str) -> None:
    stage, state = verify_staged_release(version)
    source_sha = state["source_sha"]
    check_remote_source(source_sha)
    require_forward_release(version)
    current_sha, _ = repo_status()
    if current_sha != source_sha:
        raise ReleaseError(f"Current source HEAD {current_sha} differs from staged source {source_sha}")
    tag = f"v{version}"
    release_data = gh_api(f"releases/tags/{tag}")
    existing_commit = gh_api(f"commits/{tag}")
    existing_sha = existing_commit.get("sha") if isinstance(existing_commit, dict) else None
    if existing_sha and existing_sha != source_sha:
        raise ReleaseError(f"GitHub tag {tag} points to {existing_sha}; refusing to attach assets")
    if release_data is None:
        notes_path = stage / "release-notes.md"
        notes_path.write_text(github_release_body(version), encoding="utf-8")
        command([
            "gh", "release", "create", tag,
            "--repo", REPO,
            "--draft",
            "--target", source_sha,
            "--title", f"{APP_NAME} {version}",
            "--notes-file", str(notes_path),
        ])
        release_data = created_draft(tag)
    if not isinstance(release_data, dict):
        raise ReleaseError(f"Could not read GitHub draft release {tag}")
    already_published = not release_data.get("draft", False)
    verified_commit = gh_api(f"commits/{tag}")
    verified_sha = verified_commit.get("sha") if isinstance(verified_commit, dict) else None
    if verified_sha != source_sha and not (
        verified_sha is None and not already_published and release_data.get("target_commitish") == source_sha
    ):
        raise ReleaseError(f"GitHub draft {tag} is not attached to exact source SHA {source_sha}")

    files = list(RELEASE_FILES)
    local_assets = {name: stage / name for name in files}
    expected = {name: state["artifacts"][name] for name in files}
    present = asset_map(release_data)
    unexpected = set(present) - set(files)
    if unexpected:
        raise ReleaseError("GitHub draft has unexpected assets; preserving draft: " + ", ".join(sorted(unexpected)))
    for name, asset in present.items():
        if int(asset.get("size", -1)) != int(expected[name]["size"]):
            raise ReleaseError(f"Existing draft asset {name} has a different size; refusing to replace it")
        download_dir = stage / f"verify-upload-{name.replace('/', '_')}-{time.time_ns()}"
        download_and_verify_asset(tag, name, download_dir, expected[name]["sha256"], expected[name]["size"])
    missing = [local_assets[name] for name in files if name not in present]
    if missing:
        if already_published:
            raise ReleaseError(f"Published release {tag} is missing expected assets; refusing to modify it")
        command(["gh", "release", "upload", tag, "--repo", REPO, *[str(path) for path in missing]])

    release_data = gh_api(f"releases/tags/{tag}")
    if not isinstance(release_data, dict):
        raise ReleaseError("GitHub release disappeared before uploaded asset verification")
    if already_published and release_data.get("draft", False):
        raise ReleaseError("GitHub release state changed unexpectedly during verification")
    if not already_published and not release_data.get("draft", False):
        raise ReleaseError("GitHub draft changed unexpectedly before uploaded asset verification")
    present = asset_map(release_data)
    if set(present) != set(files):
        raise ReleaseError("GitHub draft does not contain exactly the three expected assets")
    for name in files:
        asset = present[name]
        if int(asset.get("size", -1)) != int(expected[name]["size"]):
            raise ReleaseError(f"Uploaded GitHub asset size mismatch: {name}")
        download_dir = stage / f"verify-final-{name.replace('/', '_')}-{time.time_ns()}"
        download_and_verify_asset(tag, name, download_dir, expected[name]["sha256"], expected[name]["size"])

    if already_published:
        latest = gh_api("releases/latest")
        if not isinstance(latest, dict) or latest.get("tag_name") != tag:
            raise ReleaseError(f"GitHub release {tag} is published but is not latest")
        print(f"Release {tag} is already published from {source_sha}; all GitHub asset checksums match.")
        return

    command(["gh", "release", "edit", tag, "--repo", REPO, "--draft=false", "--latest"])
    published = gh_api(f"releases/tags/{tag}")
    if not isinstance(published, dict) or published.get("draft", True):
        raise ReleaseError(f"GitHub release {tag} did not become published")
    latest = gh_api("releases/latest")
    if not isinstance(latest, dict) or latest.get("tag_name") != tag:
        raise ReleaseError(f"GitHub release {tag} published, but latest release did not resolve to it")
    print(f"Published {tag} from {source_sha}; GitHub download checksums matched.")


# MARK: Install

def app_is_running() -> bool:
    result = command(["pgrep", "-x", PRODUCT], capture=True, check=False)
    if result.returncode not in (0, 1):
        raise ReleaseError("Cannot verify whether Lean Memo is running; refusing replacement")
    return result.returncode == 0


def perform_install(stage: Path, version: str, identity: str, source_sha: str) -> None:
    """Replaces the installed app with the staged one. It never quits or kills a running app: it refuses."""
    source = app_path(stage)
    if app_is_running():
        raise ReleaseError("Lean Memo is running; quit it first so no recording is interrupted")
    command(["xcrun", "stapler", "validate", str(source)])
    command(["spctl", "--assess", "--type", "execute", "--verbose=4", str(source)])
    lock_path = INSTALL_PATH.parent / f".{PRODUCT}.install.lock"
    if lock_path.is_symlink() or (lock_path.exists() and not lock_path.is_file()):
        raise ReleaseError(f"Refusing to use a non-file install lock at {lock_path}")
    install_lock_mode = "rb" if lock_path.exists() else "a+b"
    with lock_path.open(install_lock_mode) as install_lock:
        try:
            fcntl.flock(install_lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ReleaseError("Another Lean Memo install is already in progress") from error
        temporary = INSTALL_PATH.parent / f".{APP_NAME}.install-{os.getpid()}.app"
        if temporary.exists():
            raise ReleaseError(f"Install staging path already exists and was preserved: {temporary}")
        backup: Path | None = None
        if INSTALL_PATH.exists():
            if INSTALL_PATH.is_symlink() or not INSTALL_PATH.is_dir():
                raise ReleaseError(f"Refusing to replace a non-app item at {INSTALL_PATH}")
            try:
                with (INSTALL_PATH / "Contents/Info.plist").open("rb") as info_file:
                    installed_info = plistlib.load(info_file)
            except (OSError, plistlib.InvalidFileException) as error:
                raise ReleaseError(f"Cannot read the existing app at {INSTALL_PATH}") from error
            if installed_info.get("CFBundleIdentifier") != APP_ID:
                raise ReleaseError(f"Refusing to replace a different application at {INSTALL_PATH}")
            existing_lock = exclusive_bundle_lock(INSTALL_PATH, require_lock_file=False)
        else:
            existing_lock = contextlib.nullcontext()

        with existing_lock, exclusive_bundle_lock(source):
            command(["ditto", str(source), str(temporary)])
            verify_signed_app(temporary, identity, version, source_sha)
            command(["xcrun", "stapler", "validate", str(temporary)])
            command(["spctl", "--assess", "--type", "execute", "--verbose=4", str(temporary)])
            if INSTALL_PATH.exists():
                backup = INSTALL_PATH.parent / f".{PRODUCT}-backup-{time.time_ns()}"
                if backup.exists():
                    raise ReleaseError(f"Backup path already exists and was preserved: {backup}")
                os.rename(INSTALL_PATH, backup)
            try:
                os.rename(temporary, INSTALL_PATH)
            except Exception:
                if backup is not None and not INSTALL_PATH.exists():
                    os.rename(backup, INSTALL_PATH)
                raise
        print(f"Installed {APP_NAME} {version} at {INSTALL_PATH}")
        if backup:
            print(f"Previous app preserved at {backup}")


def install(version: str, identity: str) -> None:
    if platform.system() != "Darwin":
        raise ReleaseError("Installation at /Applications requires macOS")
    stage, state = verify_staged_release(version, identity)
    if os.geteuid() == 0 or os.access(INSTALL_PATH.parent, os.W_OK):
        perform_install(stage, version, identity, state["source_sha"])
        return
    helper = Path(__file__).resolve()
    command([
        "sudo", sys.executable, str(helper), "install-root",
        "--version", version, "--identity", identity,
    ])


def install_root(version: str, identity: str) -> None:
    if platform.system() != "Darwin" or os.geteuid() != 0:
        raise ReleaseError("Internal privileged install helper must run as root on macOS")
    stage, state = verify_staged_release(version, identity)
    perform_install(stage, version, identity, state["source_sha"])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("doctor", "release", "publish", "install", "install-root"))
    parser.add_argument("--version", default=os.environ.get("VERSION", ""), help="must match the committed VERSION file")
    parser.add_argument("--identity", default=os.environ.get("CODESIGN_IDENTITY", DEFAULT_IDENTITY))
    args = parser.parse_args()
    if not args.version:
        args.version = current_version()
    try:
        version = check_version(args.version)
        if args.action == "doctor":
            doctor(version)
        elif args.action == "release":
            release(version)
        elif args.action == "publish":
            publish(version)
        elif args.action == "install-root":
            install_root(version, args.identity)
        else:
            install(version, args.identity)
    except (ReleaseError, OSError, subprocess.SubprocessError) as error:
        print(f"release: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
