#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Stage the local app while protecting an active recording with a file lock."""
from pathlib import Path
import fcntl
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[1]
product = 'LeanMemo'
worker = 'LeanMemoWorker'
name = 'Lean Memo'
identifier = 'com.mattivilola.leanmemo'
version = (root / 'VERSION').read_text().strip()
if not re.fullmatch(r'\d+\.\d+\.\d+', version):
    raise SystemExit('VERSION must contain a three-part numeric version.')
app = root / 'dist' / f'{name}.app'
resources = app / 'Contents/Resources'
resources.mkdir(parents=True, exist_ok=True)
lock_path = resources / 'Build.lock'
lock_path.touch(exist_ok=True)
# App instances hold a shared lock for their lifetime. Packaging requires exclusive
# access, without process enumeration, PID races or interrupting a recording.
with lock_path.open('rb') as lock:
    if '--running' in sys.argv:
        for _ in range(30):
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                fcntl.flock(lock, fcntl.LOCK_UN)
            except BlockingIOError:
                print(f'{name} is running.')
                raise SystemExit(0)
            time.sleep(0.1)
        raise SystemExit('The app did not stay running after launch.')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        raise SystemExit(f'{name} is running. Quit it when ready before replacing its development bundle.')
    executable = app / 'Contents/MacOS' / product
    executable.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(root / '.build/release' / product, executable)
    shutil.copy2(root / '.build/release' / worker, executable.parent / worker)
    shutil.copy2(root / 'LICENSE', resources / 'LICENSE.txt')
    shutil.copy2(root / 'Acknowledgements.md', resources / 'Acknowledgements.md')

    def replace_tree(source, destination):
        if not source.is_dir():
            raise SystemExit(f'{source} is missing; the release build did not produce it.')
        if destination.exists():
            shutil.rmtree(destination)
        shutil.copytree(source, destination, symlinks=True)

    replace_tree(root / 'branding/approved/menubar', resources / 'menubar')
    for leftover in (resources / 'menubar').glob('*.svg'):
        leftover.unlink()
    replace_tree(root / '.build/release/LeanMemo_LeanMemoUI.bundle', resources / 'LeanMemo_LeanMemoUI.bundle')
    languages = {
        'en': ('Lean Memo records your microphone during meetings and notes you start, and keeps the recording on this Mac.',
               'Lean Memo records the audio of your calls so both sides are in the recording. It stays on this Mac.'),
        'fi': ('Lean Memo tallentaa mikrofonisi äänen kokousten ja aloittamiesi muistiinpanojen aikana ja säilyttää tallenteen tällä Macilla.',
               'Lean Memo tallentaa puheluidesi äänen, jotta molemmat osapuolet ovat tallenteessa. Tallenne pysyy tällä Macilla.'),
        'es': ('Lean Memo graba tu micrófono durante las reuniones y las notas que inicias, y guarda la grabación en este Mac.',
               'Lean Memo graba el audio de tus llamadas para que ambas partes queden en la grabación. Se queda en este Mac.'),
    }
    for language, (microphone, audio_capture) in languages.items():
        folder = resources / f'{language}.lproj'
        folder.mkdir(exist_ok=True)
        (folder / 'InfoPlist.strings').write_text(
            f'"NSMicrophoneUsageDescription" = "{microphone}";\n"NSAudioCaptureUsageDescription" = "{audio_capture}";\n',
            encoding='utf-8')
    info = {
        'CFBundleExecutable': product, 'CFBundleIdentifier': identifier,
        'CFBundleName': name, 'CFBundleDisplayName': name,
        'CFBundleShortVersionString': version, 'CFBundleVersion': version,
        'CFBundlePackageType': 'APPL',
        'LSMinimumSystemVersion': '26.0', 'LSUIElement': True,
        'NSPrincipalClass': 'NSApplication', 'NSHighResolutionCapable': True,
        'LSApplicationCategoryType': 'public.app-category.productivity',
        'NSHumanReadableCopyright': 'Copyright © 2026 ILO Applications S.L. Licensed under AGPL-3.0-or-later.',
        'CFBundleDevelopmentRegion': 'en', 'CFBundleLocalizations': list(languages),
        'NSMicrophoneUsageDescription': languages['en'][0],
        'NSAudioCaptureUsageDescription': languages['en'][1],
    }
    icon = root / 'branding/approved/crt-family/lean-memo/LeanMemo.icns'
    if icon.exists():
        shutil.copy2(icon, resources / icon.name)
        info['CFBundleIconFile'] = icon.name
    # macOS 26 draws the layered icon from the compiled catalogue; the .icns above stays as the fallback.
    layered_icon = root / 'branding/approved/crt-family/lean-memo/LeanMemo.icon'
    catalogue = resources / 'Assets.car'
    catalogue.unlink(missing_ok=True)
    if subprocess.run(['xcrun', '--find', 'actool'], capture_output=True).returncode != 0:
        print('actool is not available (it comes with Xcode); the app gets the .icns icon only.')
    else:
        with tempfile.TemporaryDirectory() as compiled:
            result = subprocess.run(
                ['xcrun', 'actool', str(layered_icon), '--compile', compiled, '--output-format', 'human-readable-text',
                 '--notices', '--warnings', '--errors', '--app-icon', layered_icon.stem, '--include-all-app-icons',
                 '--enable-on-demand-resources', 'NO', '--development-region', 'en', '--target-device', 'mac',
                 '--minimum-deployment-target', '26.0', '--platform', 'macosx',
                 '--output-partial-info-plist', str(Path(compiled) / 'partial.plist')],
                capture_output=True, text=True)
            if result.returncode == 0 and (Path(compiled) / 'Assets.car').exists():
                shutil.copy2(Path(compiled) / 'Assets.car', catalogue)
                info['CFBundleIconName'] = layered_icon.stem
            else:
                print('actool could not compile the layered icon; the app gets the .icns icon only.')
    try:
        info['LeanMemoSourceRevision'] = subprocess.check_output(
            ['git', '-C', str(root), 'rev-parse', 'HEAD'], text=True, stderr=subprocess.DEVNULL).strip()
    except (subprocess.CalledProcessError, FileNotFoundError):
        info['LeanMemoSourceRevision'] = 'unknown'
    with (app / 'Contents/Info.plist').open('wb') as output:
        plistlib.dump(info, output)

    # macOS binds microphone and audio-capture permissions to the signing identity, so a
    # stable identity keeps granted permissions across rebuilds; ad-hoc builds ask again.
    wanted = os.environ.get('CODESIGN_IDENTITY') or 'Developer ID Application: Matti Vilola (MM233FKU38)'
    identities = subprocess.run(['security', 'find-identity', '-v', '-p', 'codesigning'],
                                capture_output=True, text=True).stdout
    if f'"{wanted}"' in identities:
        identity = wanted
    else:
        identity = '-'
        print(f'Signing identity "{wanted}" is not available; signing ad-hoc. macOS will ask for permissions again after each rebuild.')
    # The worker runs the speech model in its own process and needs no entitlements. It is signed before the app,
    # whose signature seals it.
    subprocess.run(['codesign', '--force', '--sign', identity, '--options', 'runtime', '--timestamp=none',
                    '--identifier', f'{identifier}.worker', str(executable.parent / worker)], check=True)
    subprocess.run(['codesign', '--force', '--sign', identity, '--options', 'runtime', '--timestamp=none',
                    '--entitlements', str(root / 'script/LeanMemo.entitlements'), str(app)], check=True)
    if subprocess.run(['codesign', '--verify', '--strict', '--deep', str(app)]).returncode != 0:
        raise SystemExit('Code signature verification failed.')
print(app)
