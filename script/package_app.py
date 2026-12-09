#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Stage the local app while protecting an active recording with a file lock."""
from pathlib import Path
import base64
import fcntl
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

from signing import sign_bundle

root = Path(__file__).resolve().parents[1]
product = 'LeanMemo'
worker = 'LeanMemoWorker'
name = 'Lean Memo'
identifier = 'com.mattivilola.leanmemo'
version = (root / 'VERSION').read_text().strip()
if not re.fullmatch(r'\d+\.\d+\.\d+', version):
    raise SystemExit('VERSION must contain a three-part numeric version.')
# Only the official build updates itself: it carries the update feed and the key that verifies updates.
official = os.environ.get('LEANMEMO_OFFICIAL_BUILD') == '1'
public_key = ''
if official:
    try:
        public_key = (root / 'release/sparkle-public-key.txt').read_text().strip()
        valid = len(base64.b64decode(public_key, validate=True)) == 32
    except (OSError, ValueError):
        valid = False
    if not valid:
        raise SystemExit('The official build needs release/sparkle-public-key.txt with a 32-byte Sparkle public key; see docs/RELEASING.md.')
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
    shutil.copy2(root / 'CHANGELOG.md', resources / 'CHANGELOG.md')
    shutil.copy2(root / 'release/SPARKLE-LICENSE.txt', resources / 'SPARKLE-LICENSE.txt')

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
    # The app links Sparkle in every flavour, so every bundle carries the framework; only the official build starts it.
    (app / 'Contents/Frameworks').mkdir(exist_ok=True)
    replace_tree(root / '.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework',
                 app / 'Contents/Frameworks/Sparkle.framework')
    if '@executable_path/../Frameworks' not in subprocess.check_output(['otool', '-l', str(executable)], text=True):
        subprocess.run(['install_name_tool', '-add_rpath', '@executable_path/../Frameworks', str(executable)], check=True)
    languages = {
        'en': {
            'NSMicrophoneUsageDescription': 'Lean Memo records your microphone during meetings and notes you start, and keeps the recording on this Mac.',
            'NSAudioCaptureUsageDescription': 'Lean Memo records the audio of your calls so both sides are in the recording. It stays on this Mac.',
            'NSLocationWhenInUseUsageDescription': 'If you turn it on, Lean Memo saves where you are when a recording starts and names the place. It stays on this Mac.',
            'NSCalendarsFullAccessUsageDescription': 'If you turn it on, Lean Memo reads your calendar to give a meeting its name and the people invited. It stays on this Mac.',
        },
        'fi': {
            'NSMicrophoneUsageDescription': 'Lean Memo tallentaa mikrofonisi äänen kokousten ja aloittamiesi muistiinpanojen aikana ja säilyttää tallenteen tällä Macilla.',
            'NSAudioCaptureUsageDescription': 'Lean Memo tallentaa puheluidesi äänen, jotta molemmat osapuolet ovat tallenteessa. Tallenne pysyy tällä Macilla.',
            'NSLocationWhenInUseUsageDescription': 'Jos otat tämän käyttöön, Lean Memo tallentaa sijaintisi tallenteen alkaessa ja nimeää paikan. Tieto pysyy tällä Macilla.',
            'NSCalendarsFullAccessUsageDescription': 'Jos otat tämän käyttöön, Lean Memo lukee kalenterisi antaakseen kokoukselle nimen ja kutsutut henkilöt. Tieto pysyy tällä Macilla.',
        },
        'es': {
            'NSMicrophoneUsageDescription': 'Lean Memo graba tu micrófono durante las reuniones y las notas que inicias, y guarda la grabación en este Mac.',
            'NSAudioCaptureUsageDescription': 'Lean Memo graba el audio de tus llamadas para que ambas partes queden en la grabación. Se queda en este Mac.',
            'NSLocationWhenInUseUsageDescription': 'Si lo activas, Lean Memo guarda dónde estás cuando empieza una grabación y nombra el lugar. Se queda en este Mac.',
            'NSCalendarsFullAccessUsageDescription': 'Si lo activas, Lean Memo lee tu calendario para dar nombre a una reunión y mostrar a los invitados. Se queda en este Mac.',
        },
    }
    for language, descriptions in languages.items():
        folder = resources / f'{language}.lproj'
        folder.mkdir(exist_ok=True)
        (folder / 'InfoPlist.strings').write_text(
            ''.join(f'"{key}" = "{text}";\n' for key, text in descriptions.items()), encoding='utf-8')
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
        **languages['en'],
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
    if official:
        info.update({
            'SUFeedURL': 'https://github.com/mattivilola/lean-memo/releases/latest/download/appcast.xml',
            'SUPublicEDKey': public_key,
            'SUEnableAutomaticChecks': True,
            'SUScheduledCheckInterval': 86400,
            'SUAutomaticallyUpdate': True,
            'SUEnableSystemProfiling': False,
            'SUVerifyUpdateBeforeExtraction': True,
            'SURequireSignedFeed': True,
        })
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
    # The worker runs the speech model in its own process and needs no entitlements. It gets its identifier here;
    # sign_bundle then signs everything inside the app, keeping that identifier, and the app last.
    subprocess.run(['codesign', '--force', '--sign', identity, '--options', 'runtime', '--timestamp=none',
                    '--identifier', f'{identifier}.worker', str(executable.parent / worker)], check=True)
    sign_bundle(app, identity, root / 'script/LeanMemo.entitlements', timestamp=False)
    if subprocess.run(['codesign', '--verify', '--strict', '--deep', str(app)]).returncode != 0:
        raise SystemExit('Code signature verification failed.')
print(app)
