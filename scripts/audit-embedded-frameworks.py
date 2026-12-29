#!/usr/bin/env python3
"""Audit the actual embedded iPhoneOS dylibs, not downloaded multi-platform archives."""
from pathlib import Path
import hashlib
import json
import plistlib
import re
import subprocess
import sys
from vlc_binary import inspect


def output(*args):
    return subprocess.check_output(args, text=True)


app = Path(sys.argv[1])
frameworks = sorted((app / 'Frameworks').glob('*.framework'))
assert any(p.name == 'AMSMB2.framework' for p in frameworks)
assert any(p.name == 'MobileVLCKit.framework' for p in frameworks)
vendor = json.loads((Path(__file__).resolve().parents[1] / 'Config/PlaybackVendor.json').read_text())
records = []
for framework in frameworks:
    info = plistlib.loads((framework / 'Info.plist').read_bytes())
    name = info['CFBundleExecutable']
    assert Path(name).name == name
    binary = framework / name
    details = inspect(binary.read_bytes())
    assert output('xcrun', 'lipo', '-archs', str(binary)).strip() == 'arm64'
    build = output('xcrun', 'vtool', '-show-build', str(binary))
    assert re.findall(r'platform\s+(\S+)', build) == ['IOS'] or 'LC_VERSION_MIN_IPHONEOS' in build
    if framework.name == 'MobileVLCKit.framework':
        assert hashlib.sha256(binary.read_bytes()).hexdigest() == vendor['arm64_sha256'], 'Embedded MobileVLCKit differs from verified arm64 source'
        assert details['install_name'] == vendor['install_name']
    for minimum in re.findall(r'minos\s+(\d+\.\d+)', build):
        assert tuple(map(int, minimum.split('.'))) <= (16, 0)
    linked = output('xcrun', 'otool', '-L', str(binary))
    for line in linked.splitlines()[1:]:
        dependency = line.strip().split(' (', 1)[0]
        assert dependency.startswith(('@rpath/', '/System/Library/', '/usr/lib/')), dependency
        if dependency.startswith('@rpath/') and '.framework/' in dependency:
            assert (app / 'Frameworks' / dependency.removeprefix('@rpath/')).is_file(), dependency
    assert not list(framework.rglob('*.dSYM'))
    assert not list(framework.rglob('*.mobileprovision'))
    assert not list(framework.rglob('_CodeSignature'))
    records.append({'framework': framework.name, 'sha256': hashlib.sha256(binary.read_bytes()).hexdigest(), 'bytes': binary.stat().st_size, 'architecture': 'arm64', 'platform': 'IOS'})
    print('PASS embedded framework:', framework.name, 'arm64 iPhoneOS, deployment <=16, @rpath complete')
destination = Path(__file__).resolve().parents[1] / 'build/ios-artifacts/embedded-frameworks.json'
destination.parent.mkdir(parents=True, exist_ok=True)
destination.write_text(json.dumps({'amsmb2_revision': '1726aaaf7adf63d7d1d2a0c5d1b0e635028215c0', 'libsmb2_revision': 'aff9fa6ba9f41cfd3c15d184554601ec3f6d8d03', 'vlc_version': vendor['version'], 'vlc_archive_sha256': vendor['sha256'], 'frameworks': records}, indent=2) + '\n')
