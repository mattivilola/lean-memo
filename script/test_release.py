#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Offline checks for the release scripts: no network, Keychain or notary service is used."""

import contextlib
import datetime
import io
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from subprocess import CompletedProcess
from unittest.mock import call, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))

import bump_version  # noqa: E402
import changelog  # noqa: E402
import release  # noqa: E402
import signing  # noqa: E402

MACH_O = bytes.fromhex("cffaedfe") + b"\0" * 28


def write_mach_o(path: Path) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(MACH_O)
    return path


def write_info(path: Path, executable: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as target:
        plistlib.dump({"CFBundleExecutable": executable}, target)


SAMPLE_CHANGELOG = """# Changelog

## Unreleased

- Something new.

## 0.1.1 - 2026-12-10

- Fixed a thing.

## 0.1.0 - 2026-12-08

- First release.
"""


class ChangelogTests(unittest.TestCase):
    def test_reads_unreleased_and_release_sections(self) -> None:
        self.assertEqual(changelog.unreleased(SAMPLE_CHANGELOG), "- Something new.")
        self.assertEqual(changelog.release_notes(SAMPLE_CHANGELOG, "0.1.1"), "- Fixed a thing.")
        self.assertEqual(changelog.release_notes(SAMPLE_CHANGELOG, "0.1.0"), "- First release.")

    def test_a_missing_or_empty_section_has_no_notes(self) -> None:
        self.assertEqual(changelog.release_notes(SAMPLE_CHANGELOG, "9.9.9"), "")
        self.assertEqual(changelog.release_notes("## 0.1.0 - 2026-12-08\n\n## 0.0.9 - 2026-12-01\n- x\n", "0.1.0"), "")
        self.assertEqual(changelog.unreleased("## Unreleased\n\n## 0.1.0 - 2026-12-08\n- x\n"), "")
        self.assertEqual(changelog.unreleased("no headings"), "")

    def test_a_version_is_not_matched_by_prefix(self) -> None:
        text = "## 0.1.10 - 2026-12-08\n- ten\n"
        self.assertEqual(changelog.release_notes(text, "0.1.1"), "")

    def test_the_repository_changelog_has_unreleased_notes(self) -> None:
        text = (release.ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
        self.assertTrue(text.startswith("# Changelog"))
        self.assertIn("## Unreleased", text)


class BumpVersionTests(unittest.TestCase):
    today = datetime.date(2026, 12, 20)

    def test_patch_and_minor_move_the_unreleased_notes_into_a_dated_section(self) -> None:
        version, text = bump_version.bump("0.1.0", "patch", SAMPLE_CHANGELOG.replace("## 0.1.1 - 2026-12-10\n\n- Fixed a thing.\n\n", ""), self.today)
        self.assertEqual(version, "0.1.1")
        self.assertIn("## Unreleased\n\n## 0.1.1 - 2026-12-20\n\n- Something new.", text)
        self.assertEqual(changelog.unreleased(text), "")
        self.assertEqual(changelog.release_notes(text, "0.1.1"), "- Something new.")
        version, _ = bump_version.bump("0.1.9", "minor", SAMPLE_CHANGELOG, self.today)
        self.assertEqual(version, "0.2.0")

    def test_the_older_sections_are_untouched(self) -> None:
        _, text = bump_version.bump("0.1.1", "patch", SAMPLE_CHANGELOG, self.today)
        self.assertEqual(changelog.release_notes(text, "0.1.0"), "- First release.")
        self.assertEqual(changelog.release_notes(text, "0.1.1"), "- Fixed a thing.")
        self.assertEqual(changelog.release_notes(text, "0.1.2"), "- Something new.")

    def test_refuses_when_unreleased_is_empty_or_missing(self) -> None:
        for text in ("## Unreleased\n\n## 0.1.0 - 2026-12-08\n- x\n", "## 0.1.0 - 2026-12-08\n- x\n"):
            with self.assertRaises(bump_version.BumpError):
                bump_version.bump("0.1.0", "patch", text, self.today)

    def test_a_major_bump_needs_the_explicit_confirmation(self) -> None:
        with self.assertRaises(bump_version.BumpError):
            bump_version.bump("0.1.0", "major", SAMPLE_CHANGELOG, self.today)
        version, _ = bump_version.bump("1.4.2", "major", SAMPLE_CHANGELOG, self.today, yes_major=True)
        self.assertEqual(version, "2.0.0")

    def test_refuses_a_version_that_already_has_a_section(self) -> None:
        with self.assertRaises(bump_version.BumpError):
            bump_version.bump("0.1.0", "patch", SAMPLE_CHANGELOG, self.today)

    def test_refuses_an_unknown_part_and_a_malformed_version(self) -> None:
        with self.assertRaises(bump_version.BumpError):
            bump_version.bump("0.1.0", "build", SAMPLE_CHANGELOG, self.today)
        with self.assertRaises(bump_version.BumpError):
            bump_version.next_version("0.1", "patch")

    def test_the_command_writes_both_files_and_nothing_else(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "VERSION").write_text("0.1.0\n", encoding="utf-8")
            (root / "CHANGELOG.md").write_text("## Unreleased\n\n- New.\n", encoding="utf-8")
            with patch.object(bump_version, "ROOT", root), patch.object(sys, "argv", ["bump_version.py", "minor"]), \
                    contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(bump_version.main(), 0)
            self.assertEqual((root / "VERSION").read_text(encoding="utf-8"), "0.2.0\n")
            self.assertIn("## 0.2.0 - ", (root / "CHANGELOG.md").read_text(encoding="utf-8"))
            self.assertEqual(sorted(path.name for path in root.iterdir()), ["CHANGELOG.md", "VERSION"])

    def test_the_command_leaves_both_files_alone_when_it_refuses(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "VERSION").write_text("0.1.0\n", encoding="utf-8")
            (root / "CHANGELOG.md").write_text("## Unreleased\n\n", encoding="utf-8")
            with patch.object(bump_version, "ROOT", root), patch.object(sys, "argv", ["bump_version.py", "patch"]), \
                    contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(bump_version.main(), 1)
            self.assertEqual((root / "VERSION").read_text(encoding="utf-8"), "0.1.0\n")
            self.assertEqual((root / "CHANGELOG.md").read_text(encoding="utf-8"), "## Unreleased\n\n")


class ReleaseNotesTests(unittest.TestCase):
    def test_a_release_without_notes_is_refused(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "CHANGELOG.md"
            path.write_text(SAMPLE_CHANGELOG, encoding="utf-8")
            with patch.object(release, "CHANGELOG_FILE", path):
                self.assertEqual(release.release_notes("0.1.1"), "- Fixed a thing.")
                with self.assertRaises(release.ReleaseError):
                    release.release_notes("0.1.2")
            with patch.object(release, "CHANGELOG_FILE", Path(directory) / "missing.md"):
                with self.assertRaises(release.ReleaseError):
                    release.release_notes("0.1.1")

    def test_html_has_paragraphs_lists_bold_text_and_links(self) -> None:
        markdown = "Intro with **bold** and [a link](https://leanmemo.com/x?a=1&b=2).\n\n- First **point**\n- Second that wraps\n  onto a line\n"
        self.assertEqual(
            release.notes_html(markdown),
            '<p>Intro with <strong>bold</strong> and <a href="https://leanmemo.com/x?a=1&amp;b=2">a link</a>.</p>\n'
            "<ul>\n<li>First <strong>point</strong></li>\n<li>Second that wraps onto a line</li>\n</ul>\n",
        )

    def test_html_escapes_everything_else(self) -> None:
        html = release.notes_html('- <script>alert("x")</script> & more\n- [bad](javascript:alert(1))\n')
        self.assertNotIn("<script>", html)
        self.assertIn("&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; more", html)
        self.assertNotIn("<a ", html)

    def test_html_has_no_document_tags_so_sparkle_embeds_it(self) -> None:
        html = release.notes_html("- One\n")
        for tag in ("<html", "<body", "<!DOCTYPE"):
            self.assertNotIn(tag, html)

    def test_the_github_body_is_the_notes_and_the_requirement(self) -> None:
        with patch.object(release, "release_notes", return_value="- One"):
            self.assertEqual(release.github_release_body("0.1.1"), "- One\n\nRequires macOS 26 or later and Apple silicon.\n")


class GitHubTests(unittest.TestCase):
    def test_missing_tag_endpoint_finds_existing_authenticated_draft(self) -> None:
        draft = {"tag_name": "v0.1.1", "draft": True, "id": 123}
        responses = [CompletedProcess([], 1, "", "HTTP 404"), CompletedProcess([], 0, json.dumps([draft]), "")]
        with patch.object(release, "command", side_effect=responses):
            self.assertEqual(release.gh_api("releases/tags/v0.1.1"), draft)

    def test_a_draft_that_is_listed_late_is_waited_for(self) -> None:
        draft = {"tag_name": "v0.1.1", "draft": True, "id": 123}
        with patch.object(release, "gh_api", side_effect=[None, None, draft]), patch.object(release.time, "sleep") as sleep:
            self.assertEqual(release.created_draft("v0.1.1"), draft)
        self.assertEqual(sleep.call_args_list, [call(release.DRAFT_READ_PAUSE)] * 2)

    def test_a_draft_that_never_appears_is_given_up_on(self) -> None:
        with patch.object(release, "gh_api", return_value=None) as read, patch.object(release.time, "sleep"):
            self.assertIsNone(release.created_draft("v0.1.1"))
        self.assertEqual(read.call_count, release.DRAFT_READ_ATTEMPTS)

    def test_github_missing_tag_commit_422_is_distinct_from_other_failures(self) -> None:
        with patch.object(release, "command") as run:
            run.return_value.returncode = 1
            run.return_value.stdout = ""
            run.return_value.stderr = "gh: No commit found for SHA: v0.1.1 (HTTP 422)"
            self.assertIsNone(release.gh_api("commits/v0.1.1"))
            run.return_value.stderr = "gh: Validation failed (HTTP 422)"
            with self.assertRaises(release.ReleaseError):
                release.gh_api("commits/v0.1.1")

    def test_publishing_cannot_move_latest_backwards(self) -> None:
        with patch.object(release, "gh_api", return_value={"tag_name": "v0.1.2"}):
            with self.assertRaises(release.ReleaseError):
                release.require_forward_release("0.1.1")
            release.require_forward_release("0.1.2")
            release.require_forward_release("0.1.3")

    def test_the_first_release_has_nothing_to_move_backwards_from(self) -> None:
        with patch.object(release, "gh_api", return_value=None):
            release.require_forward_release("0.1.0")

    def test_draft_can_target_an_exact_commit_before_its_tag_exists(self) -> None:
        sha = "a" * 40
        draft = {"draft": True, "target_commitish": sha}
        with patch.object(release, "gh_api", side_effect=[draft, None]):
            self.assertEqual(release.remote_release_state("0.1.1", sha), draft)
        with patch.object(release, "gh_api", side_effect=[{"draft": True, "target_commitish": "main"}, None]):
            with self.assertRaises(release.ReleaseError):
                release.remote_release_state("0.1.1", sha)

    def test_a_published_version_can_never_be_replaced(self) -> None:
        sha = "a" * 40
        with patch.object(release, "gh_api", side_effect=[{"draft": False}, {"sha": sha}]):
            with self.assertRaises(release.ReleaseError):
                release.remote_release_state("0.1.1", sha)

    def test_a_tag_on_another_commit_is_refused(self) -> None:
        with patch.object(release, "gh_api", side_effect=[None, {"sha": "b" * 40}]):
            with self.assertRaises(release.ReleaseError):
                release.remote_release_state("0.1.1", "a" * 40)

    def test_a_dirty_working_tree_is_refused(self) -> None:
        with patch.object(release, "command", return_value=CompletedProcess([], 0, " M Sources/x.swift\n", "")):
            with self.assertRaises(release.ReleaseError):
                release.repo_status()


class SigningTests(unittest.TestCase):
    def make_bundle(self, root: Path) -> Path:
        bundle = root / "Lean Memo.app"
        write_info(bundle / "Contents/Info.plist", "LeanMemo")
        write_mach_o(bundle / "Contents/MacOS/LeanMemo")
        framework = bundle / "Contents/Frameworks/Sparkle.framework"
        version = framework / "Versions/B"
        write_info(version / "Resources/Info.plist", "Sparkle")
        write_mach_o(version / "Sparkle")
        write_mach_o(version / "Autoupdate")
        for xpc in ("Downloader", "Installer"):
            write_info(version / f"XPCServices/{xpc}.xpc/Contents/Info.plist", xpc)
            write_mach_o(version / f"XPCServices/{xpc}.xpc/Contents/MacOS/{xpc}")
        write_info(version / "Updater.app/Contents/Info.plist", "Updater")
        write_mach_o(version / "Updater.app/Contents/MacOS/Updater")
        os.symlink("B", framework / "Versions/Current")
        os.symlink("Versions/Current/Sparkle", framework / "Sparkle")
        return bundle

    def test_signs_nested_sparkle_components_before_the_host_app(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            bundle = self.make_bundle(Path(directory))
            with patch.object(signing.subprocess, "run") as run:
                release.sign_app(bundle, "identity")
            calls = [call.args[0] for call in run.call_args_list]
            signed = [Path(args[-1]).relative_to(bundle).as_posix() for args in calls]
            framework = "Contents/Frameworks/Sparkle.framework"
            self.assertEqual(signed[-1], ".")
            self.assertEqual(signed[-2], framework)
            self.assertEqual(
                sorted(signed[:-2]),
                sorted([f"{framework}/Versions/B/{name}" for name in ("Autoupdate", "Updater.app", "XPCServices/Downloader.xpc", "XPCServices/Installer.xpc")]),
            )
            self.assertTrue(all("--deep" not in args for args in calls))
            self.assertTrue(all("--preserve-metadata=identifier,entitlements" in args for args in calls[:-1]))
            self.assertTrue(all("--options" in args and "runtime" in args and "--timestamp" in args for args in calls))
            self.assertIn("--entitlements", calls[-1])
            self.assertEqual(calls[-1][calls[-1].index("--entitlements") + 1], str(release.ENTITLEMENTS))

    def test_deeper_code_is_always_signed_before_what_contains_it(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            bundle = self.make_bundle(Path(directory))
            units = signing.nested_code(bundle)
            for index, unit in enumerate(units):
                for later in units[index + 1:]:
                    self.assertNotIn(unit, later.parents, f"{unit} contains {later}, which is signed after it")

    def test_every_mach_o_helper_is_found_without_a_list(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            bundle = self.make_bundle(Path(directory))
            helper = write_mach_o(bundle / "Contents/Helpers/transcribe-worker")
            beside = write_mach_o(bundle / "Contents/MacOS/other-helper")
            dylib = write_mach_o(bundle / "Contents/Frameworks/libextra.dylib")
            (bundle / "Contents/Resources").mkdir(parents=True, exist_ok=True)
            (bundle / "Contents/Resources/readme.txt").write_text("text", encoding="utf-8")
            units = signing.nested_code(bundle)
            for expected in (helper, beside, dylib):
                self.assertIn(expected, units)
            self.assertNotIn(bundle / "Contents/MacOS/LeanMemo", units)
            self.assertNotIn(bundle / "Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle", units)
            self.assertNotIn(bundle / "Contents/Resources/readme.txt", units)

    def test_symbolic_links_are_not_followed_or_signed(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            bundle = self.make_bundle(Path(directory))
            outside = write_mach_o(Path(directory) / "outside/tool")
            os.symlink(outside, bundle / "Contents/Helpers-link")
            os.symlink(outside.parent, bundle / "Contents/Resources-link")
            units = signing.nested_code(bundle)
            self.assertFalse([unit for unit in units if "outside" in unit.parts or unit.name == "Helpers-link"])

    def test_mach_o_detection_reads_the_header(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.assertTrue(signing.is_mach_o(write_mach_o(root / "binary")))
            (root / "script.sh").write_text("#!/bin/sh\n", encoding="utf-8")
            self.assertFalse(signing.is_mach_o(root / "script.sh"))
            self.assertFalse(signing.is_mach_o(root / "missing"))

    def test_local_builds_sign_without_a_timestamp(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            bundle = self.make_bundle(Path(directory))
            with patch.object(signing.subprocess, "run") as run:
                signing.sign_bundle(bundle, "-", Path("entitlements.plist"), timestamp=False)
            self.assertTrue(all("--timestamp=none" in call.args[0] for call in run.call_args_list))

    def test_a_failed_signature_stops_the_release(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            bundle = self.make_bundle(Path(directory))
            with patch.object(signing.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "codesign")):
                with self.assertRaises(release.ReleaseError):
                    release.sign_app(bundle, "identity")

    def test_verification_rejects_code_without_a_timestamp(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            bundle = self.make_bundle(Path(directory))
            good = "Authority=identity\nTimestamp=1 Jan\nflags=0x10000(runtime)"
            with patch.object(release, "check_app_metadata"), patch.object(release, "command") as run:
                run.return_value.stdout = run.return_value.stderr = "com.apple.security.device.audio-input"
                with patch.object(release, "codesign_details", return_value=good):
                    release.verify_signed_app(bundle, "identity", "0.1.0")
                weak = good.replace("Timestamp=1 Jan\n", "")
                with patch.object(release, "codesign_details", return_value=weak):
                    with self.assertRaises(release.ReleaseError):
                        release.verify_signed_app(bundle, "identity", "0.1.0")

    def test_disk_images_need_a_timestamp_but_not_the_hardened_runtime(self) -> None:
        details = "Authority=identity\nTimestamp=1 Jan"
        self.assertTrue(release.has_secure_signature(details, "identity", hardened=False))
        self.assertFalse(release.has_secure_signature(details, "identity"))
        self.assertFalse(release.has_secure_signature(details, "other", hardened=False))


class DiskImageTests(unittest.TestCase):
    def test_the_dmg_holds_the_app_and_an_applications_link_and_is_signed_last(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            app = stage / "Lean Memo.app"
            write_mach_o(app / "Contents/MacOS/LeanMemo")
            destination = stage / release.DMG_NAME
            seen: dict[str, object] = {}

            def fake(args: list[str], **_: object) -> CompletedProcess[str]:
                seen.setdefault("order", []).append(Path(args[0]).name)  # type: ignore[union-attr]
                if args[0] == "ditto":
                    shutil.copytree(args[1], args[2], symlinks=True)
                if args[0] == "hdiutil":
                    source = Path(args[args.index("-srcfolder") + 1])
                    seen["contents"] = sorted(path.name for path in source.iterdir())
                    seen["link"] = os.readlink(source / "Applications")
                    seen["format"] = args[args.index("-format") + 1]
                    seen["volume"] = args[args.index("-volname") + 1]
                    Path(args[-1]).write_bytes(b"dmg")
                return CompletedProcess(args, 0, "", "")

            with patch.object(release, "command", side_effect=fake):
                release.build_dmg(app, destination, "identity")
            self.assertEqual(seen["contents"], ["Applications", "Lean Memo.app"])
            self.assertEqual(seen["link"], "/Applications")
            self.assertEqual(seen["format"], "UDZO")
            self.assertEqual(seen["volume"], "Lean Memo")
            self.assertEqual(seen["order"], ["ditto", "hdiutil", "codesign"])
            self.assertEqual(destination.read_bytes(), b"dmg")
            self.assertEqual(sorted(path.name for path in stage.iterdir()), ["Lean Memo.app", release.DMG_NAME])

    def test_an_unsigned_or_failed_dmg_never_appears_under_its_final_name(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            app = stage / "Lean Memo.app"
            write_mach_o(app / "Contents/MacOS/LeanMemo")

            def fake(args: list[str], **_: object) -> CompletedProcess[str]:
                if args[0] == "hdiutil":
                    Path(args[-1]).write_bytes(b"dmg")
                if args[0] == "codesign":
                    raise release.ReleaseError("codesign failed")
                return CompletedProcess(args, 0, "", "")

            with patch.object(release, "command", side_effect=fake):
                with self.assertRaises(release.ReleaseError):
                    release.build_dmg(app, stage / release.DMG_NAME, "identity")
            self.assertFalse((stage / release.DMG_NAME).exists())

    def test_the_download_names_are_stable(self) -> None:
        self.assertEqual(release.DMG_NAME, "Lean-Memo.dmg")
        self.assertEqual(release.CHECKSUM_NAME, "Lean-Memo.dmg.sha256")
        self.assertEqual(release.FEED_URL, "https://github.com/mattivilola/lean-memo/releases/latest/download/appcast.xml")
        self.assertEqual(
            release.versioned_download_url("0.1.1"),
            "https://github.com/mattivilola/lean-memo/releases/download/v0.1.1/Lean-Memo.dmg",
        )
        self.assertEqual(
            release.appcast_download_url("0.1.1"),
            "https://github.com/mattivilola/lean-memo/releases/download/v0.1.1/appcast.xml",
        )

    def test_the_checksum_file_names_the_dmg(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / release.DMG_NAME
            path.write_bytes(b"lean memo release")
            self.assertEqual(release.checksum_text(path), f"{release.digest(path)}  Lean-Memo.dmg\n")


class AppcastTests(unittest.TestCase):
    def appcast(self, directory: str, *, url: str | None = None, length: str = "1234", description: str = "<ul><li>New</li></ul>") -> Path:
        xml = f'''<?xml version="1.0"?>
        <rss xmlns:sparkle="{release.SPARKLE_NS}"><channel><item>
          <description><![CDATA[{description}]]></description>
          <enclosure url="{url or release.versioned_download_url('0.1.1')}"
            length="{length}" type="application/octet-stream"
            sparkle:version="0.1.1" sparkle:edSignature="signature" />
        </item></channel></rss>'''
        path = Path(directory) / "appcast.xml"
        path.write_text(xml, encoding="utf-8")
        return path

    def test_requires_versioned_url_signature_and_exact_archive_size(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = self.appcast(directory)
            release.validate_appcast(path, "0.1.1", 1234)
            with self.assertRaises(release.ReleaseError):
                release.validate_appcast(path, "0.1.1", 1235)

    def test_rejects_stable_or_wrong_version_asset_urls(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = self.appcast(directory, url=release.FEED_URL)
            with self.assertRaises(release.ReleaseError):
                release.validate_appcast(path, "0.1.1", 1234)

    def test_requires_this_versions_release_notes(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = self.appcast(directory)
            release.validate_appcast(path, "0.1.1", 1234, "<ul><li>New</li></ul>\n")
            with self.assertRaises(release.ReleaseError):
                release.validate_appcast(path, "0.1.1", 1234, "<ul><li>Other</li></ul>\n")

    def test_rejects_an_appcast_with_two_items(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "appcast.xml"
            path.write_text("<rss><channel><item/><item/></channel></rss>", encoding="utf-8")
            with self.assertRaises(release.ReleaseError):
                release.validate_appcast(path, "0.1.1", 1234)


class BundleTests(unittest.TestCase):
    def test_app_metadata_checks_identifier_and_both_version_fields(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "Lean Memo.app"
            executable = app / "Contents/MacOS/LeanMemo"
            executable.parent.mkdir(parents=True)
            executable.write_bytes(b"test executable")
            info = {
                "CFBundleIdentifier": release.APP_ID,
                "CFBundleExecutable": "LeanMemo",
                "CFBundleShortVersionString": "0.1.1",
                "CFBundleVersion": "0.1.1",
            }
            with (app / "Contents/Info.plist").open("wb") as target:
                plistlib.dump(info, target)
            release.check_app_metadata(app, "0.1.1", release_build=False)
            info["CFBundleVersion"] = "0.1.0"
            with (app / "Contents/Info.plist").open("wb") as target:
                plistlib.dump(info, target)
            with self.assertRaises(release.ReleaseError):
                release.check_app_metadata(app, "0.1.1", release_build=False)

    def test_a_community_build_is_never_released(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "Lean Memo.app"
            write_mach_o(app / "Contents/MacOS/LeanMemo")
            info = {
                "CFBundleIdentifier": release.APP_ID,
                "CFBundleExecutable": "LeanMemo",
                "CFBundleShortVersionString": "0.1.1",
                "CFBundleVersion": "0.1.1",
            }
            with (app / "Contents/Info.plist").open("wb") as target:
                plistlib.dump(info, target)
            with self.assertRaises(release.ReleaseError) as error:
                release.check_app_metadata(app, "0.1.1", release_build=True)
            self.assertIn("OFFICIAL=1", str(error.exception))

    def test_staging_state_is_bound_to_repository_version_and_source_sha(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            state = release.load_state(stage, "0.1.1", "a" * 40)
            release.save_state(stage, state)
            self.assertEqual(json.loads((stage / "release-state.json").read_text())["source_sha"], "a" * 40)
            with self.assertRaises(release.ReleaseError):
                release.load_state(stage, "0.1.1", "b" * 40)

    def test_source_revision_must_match_head(self) -> None:
        source_sha = "a" * 40
        release.validate_source_revision({"LeanMemoSourceRevision": source_sha}, source_sha)
        with self.assertRaises(release.ReleaseError):
            release.validate_source_revision({"LeanMemoSourceRevision": "b" * 40}, source_sha)

    def test_sha256_is_streamed_and_stable(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "artifact"
            path.write_bytes(b"lean term release")
            self.assertEqual(
                release.digest(path),
                "68b6eeb9bc95bbb537d59adba24713a34b3306c1d0132377d4847baa075ea719",
            )

    def test_a_staged_file_that_changed_after_it_was_recorded_is_refused(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            (stage / "Lean-Memo.dmg").write_bytes(b"one")
            state: dict = {"artifacts": {}}
            release.save_state(stage, state)
            release.ensure_artifact(stage, state, "Lean-Memo.dmg")
            release.ensure_artifact(stage, state, "Lean-Memo.dmg")
            (stage / "Lean-Memo.dmg").write_bytes(b"two")
            with self.assertRaises(release.ReleaseError):
                release.ensure_artifact(stage, state, "Lean-Memo.dmg")


class NotarizationTests(unittest.TestCase):
    def test_an_accepted_submission_is_recorded_per_target_and_receipts_are_kept(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            state: dict = {"artifacts": {}}
            reply = CompletedProcess([], 0, json.dumps({"id": "abc", "status": "Accepted"}), "")
            with patch.object(release, "command", return_value=reply) as run:
                release.notarize(stage, state, "profile", label="dmg", submission=stage / "Lean-Memo.dmg")
            self.assertEqual(state["dmg_notary_submission_id"], "abc")
            self.assertEqual(state["dmg_notary_status"], "Accepted")
            self.assertNotIn("app_notary_submission_id", state)
            self.assertIn("submit", run.call_args_list[0].args[0])
            self.assertEqual(len(list(stage.glob("notary-dmg-submit-*.json"))), 1)

    def test_a_known_submission_is_resumed_instead_of_submitted_again(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            state: dict = {"artifacts": {}, "app_notary_submission_id": "abc"}
            reply = CompletedProcess([], 0, json.dumps({"id": "abc", "status": "Accepted"}), "")
            with patch.object(release, "command", return_value=reply) as run:
                release.notarize(stage, state, "profile", label="app", submission=stage / "x.zip")
            args = run.call_args_list[0].args[0]
            self.assertIn("wait", args)
            self.assertNotIn("submit", args)

    def test_a_submission_id_is_recovered_from_a_kept_receipt(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            (stage / "notary-app-submit-1.json").write_text(json.dumps({"id": "from-receipt"}), encoding="utf-8")
            state: dict = {"artifacts": {}}
            reply = CompletedProcess([], 0, json.dumps({"id": "from-receipt", "status": "Accepted"}), "")
            with patch.object(release, "command", return_value=reply) as run:
                release.notarize(stage, state, "profile", label="app", submission=stage / "x.zip")
            self.assertIn("wait", run.call_args_list[0].args[0])
            self.assertEqual(state["app_notary_submission_id"], "from-receipt")

    def test_an_invalid_or_in_progress_submission_stops_the_release(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            for status in ("Invalid", "In Progress"):
                state: dict = {"artifacts": {}}
                reply = CompletedProcess([], 0, json.dumps({"id": "abc", "status": status}), "")
                with patch.object(release, "command", return_value=reply):
                    with self.assertRaises(release.ReleaseError):
                        release.notarize(stage, state, "profile", label="app", submission=stage / "x.zip")
                self.assertEqual(state["app_notary_status"], status)


class DoctorTests(unittest.TestCase):
    def run_doctor(self, **failures: str) -> tuple[str, str | None]:
        def failing(name: str):  # noqa: ANN202
            def check(*_: object) -> None:
                if name in failures:
                    raise release.ReleaseError(failures[name])
            return check

        output = []
        error = None
        with patch.object(release, "check_local_tools", return_value=[]), \
                patch.object(release, "verify_signing_identity", failing("identity")), \
                patch.object(release, "verify_notary_profile", failing("notary")), \
                patch.object(release, "verify_github_auth", failing("github")), \
                patch.object(release, "public_key", failing("file")), \
                patch.object(release, "verify_sparkle_key", failing("key")), \
                patch.object(release, "check_version"), patch.object(release.platform, "system", return_value="Darwin"), \
                patch("builtins.print", side_effect=lambda *args, **_: output.append(" ".join(map(str, args)))):
            try:
                release.doctor("0.1.0")
            except release.ReleaseError as caught:
                error = str(caught)
        return "\n".join(output), error

    def test_reports_every_prerequisite_when_all_are_present(self) -> None:
        output, error = self.run_doctor()
        self.assertIsNone(error)
        for label in ("Release tools", "Developer ID identity", "Notary profile", "GitHub login", "Sparkle public key file", "Sparkle signing key"):
            self.assertRegex(output, rf"ok\s+{label}")

    def test_a_missing_key_prints_the_commands_for_the_owner(self) -> None:
        with patch.dict(os.environ, {"SPARKLE_KEYCHAIN_ACCOUNT": "NoSuchAccount"}):
            output, error = self.run_doctor(key="Sparkle signing key 'NoSuchAccount' is not in the login Keychain")
        self.assertEqual(error, "1 release prerequisite is missing")
        self.assertIn("generate_keys --account NoSuchAccount\n", output)
        self.assertIn("generate_keys --account NoSuchAccount -p > release/sparkle-public-key.txt", output)
        self.assertIn("-x sparkle-private-key.txt", output)
        self.assertIn("password manager", output)

    def test_one_failure_does_not_hide_the_others(self) -> None:
        output, error = self.run_doctor(notary="no profile", github="not logged in")
        self.assertEqual(error, "2 release prerequisites are missing")
        self.assertRegex(output, r"MISSING\s+Notary profile")
        self.assertRegex(output, r"MISSING\s+GitHub login")
        self.assertRegex(output, r"ok\s+Developer ID identity")


class InstallTests(unittest.TestCase):
    def test_install_refuses_while_the_app_is_running_and_touches_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            with patch.object(release, "app_is_running", return_value=True), patch.object(release, "command") as run:
                with self.assertRaises(release.ReleaseError) as error:
                    release.perform_install(stage, "0.1.1", "identity", "a" * 40)
            self.assertIn("running", str(error.exception))
            run.assert_not_called()

    def test_process_query_failure_refuses_replacement(self) -> None:
        with patch.object(release, "command") as run:
            run.return_value.returncode = 3
            with self.assertRaises(release.ReleaseError):
                release.app_is_running()

    def test_a_running_process_is_detected(self) -> None:
        with patch.object(release, "command") as run:
            run.return_value.returncode = 0
            self.assertTrue(release.app_is_running())
            run.return_value.returncode = 1
            self.assertFalse(release.app_is_running())

    def test_a_busy_bundle_lock_refuses_the_replacement(self) -> None:
        import fcntl

        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory) / "Lean Memo.app"
            lock = bundle / "Contents/Resources/Build.lock"
            lock.parent.mkdir(parents=True)
            lock.write_bytes(b"")
            with lock.open("rb") as holder:
                fcntl.flock(holder.fileno(), fcntl.LOCK_SH)
                with self.assertRaises(release.ReleaseError):
                    with release.exclusive_bundle_lock(bundle):
                        pass


class PrepareTests(unittest.TestCase):
    def test_the_published_public_key_is_a_valid_ed25519_key_file(self) -> None:
        self.assertEqual(len(release.public_key()), 44)

    def test_the_repository_names_match_the_app(self) -> None:
        self.assertEqual(release.REPO, "mattivilola/lean-memo")
        self.assertEqual(release.APP_ID, "com.mattivilola.leanmemo")
        self.assertEqual(release.DEFAULT_SPARKLE_ACCOUNT, "LeanMemo")


if __name__ == "__main__":
    unittest.main()
