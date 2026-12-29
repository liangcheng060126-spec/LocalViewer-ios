#!/usr/bin/env python3
"""Verify official 3.7.5 in full, extract only the pinned-source arm64 dylib.

No CocoaPods, repackaged third-party binaries or automatic version resolution.
The app copy is unsigned; re-signing is the distributor's normal final step.
"""
from pathlib import Path, PurePosixPath
import hashlib
import json
import os
import plistlib
import shutil
import tarfile
import urllib.request
from vlc_binary import arm64, inspect

ROOT = Path(__file__).resolve().parents[1]
config = json.loads((ROOT / 'Config/PlaybackVendor.json').read_text())
vendor = ROOT / 'build/Vendor'
vendor.mkdir(parents=True, exist_ok=True)
archive = vendor / 'MobileVLCKit-3.7.5.tar.xz'


def digest(path):
    with path.open('rb') as stream:
        value = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(block)
        return value.hexdigest()


if not archive.is_file() or digest(archive) != config['sha256']:
    partial = archive.with_suffix('.download')
    with urllib.request.urlopen(config['url'], timeout=60) as response, partial.open('wb') as stream:
        shutil.copyfileobj(response, stream, 1024 * 1024)
    assert partial.stat().st_size == config['archive_bytes']
    assert digest(partial) == config['sha256'], 'Official archive SHA-256 mismatch'
    os.replace(partial, archive)
assert archive.stat().st_size == config['archive_bytes']
assert digest(archive) == config['sha256']
print('PASS official MobileVLCKit 3.7.5 archive SHA-256', config['sha256'])
destination = vendor / 'MobileVLCKit.framework'
assert destination.resolve().parent == vendor.resolve()
if destination.exists():
    shutil.rmtree(destination)
destination.mkdir()
prefix = 'MobileVLCKit-binary/MobileVLCKit.xcframework/' + config['slice'] + '/MobileVLCKit.framework/'
with tarfile.open(archive) as package:
    for member in package:
        if not member.name.startswith(prefix) or not member.isfile():
            continue
        relative = PurePosixPath(member.name[len(prefix):])
        assert not relative.is_absolute() and '..' not in relative.parts
        if '_CodeSignature' in relative.parts:
            continue
        target = destination.joinpath(*relative.parts)
        assert target.resolve().is_relative_to(destination.resolve())
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(package.extractfile(member).read())
binary = destination / 'MobileVLCKit'
assert digest(binary) == config['fat_sha256']
binary.write_bytes(arm64(binary.read_bytes()))
assert digest(binary) == config['arm64_sha256']
assert binary.stat().st_size == config['arm64_bytes']
binary.chmod(0o755)
record = inspect(binary.read_bytes())
for key in ['platform', 'minimum_os', 'sdk', 'install_name']:
    assert record[key] == config[key], (key, record)
info = plistlib.loads((destination / 'Info.plist').read_bytes())
assert info['CFBundleExecutable'] == 'MobileVLCKit'
assert (destination / 'Modules/module.modulemap').is_file()
record.update(version=config['version'], archive_sha256=config['sha256'], arm64_sha256=digest(binary), bytes=binary.stat().st_size)
(vendor / 'MobileVLCKit-verification.json').write_text(json.dumps(record, indent=2) + '\n')
print('PASS MobileVLCKit.framework arm64 MH_DYLIB platform IOS minos', record['minimum_os'], 'SDK', record['sdk'], 'SHA-256', record['arm64_sha256'])
