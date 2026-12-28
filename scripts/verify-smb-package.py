#!/usr/bin/env python3
"""Verify the fetched source, libsmb2 submodule and semantically stable SwiftPM lock."""
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
SMB = '1726aaaf7adf63d7d1d2a0c5d1b0e635028215c0'
LIB = 'aff9fa6ba9f41cfd3c15d184554601ec3f6d8d03'


def git(path, *args):
    return subprocess.check_output(['git', '-C', str(path), *args], text=True).strip()


def pins(path):
    return {pin['identity']: (pin['location'].removesuffix('.git'), pin['state']['revision'], pin['state'].get('version'))
            for pin in json.loads(path.read_text())['pins']}


def main():
    packages, lock = map(Path, sys.argv[1:])
    expected = pins(ROOT / 'Config/Package.resolved')
    actual = pins(lock)
    assert actual == expected, f'SwiftPM pin drift: actual={actual} expected={expected}'
    candidates = [p for p in (packages / 'checkouts').iterdir() if p.name.lower() == 'amsmb2']
    assert len(candidates) == 1, 'AMSMB2 source checkout missing'
    source = candidates[0]
    assert git(source, 'rev-parse', 'HEAD') == SMB, 'AMSMB2 source revision drift'
    assert git(source, 'ls-tree', 'HEAD', 'Dependencies/libsmb2').split()[2] == LIB, 'libsmb2 gitlink drift'
    submodule = source / 'Dependencies/libsmb2'
    assert (submodule / 'lib/smb2-cmd-read.c').is_file(), 'libsmb2 C sources not initialized; use fixed source fallback, never a newer dependency'
    assert git(submodule, 'rev-parse', 'HEAD') == LIB, 'libsmb2 source revision drift'
    for manifest in ['Package.swift', 'Package@swift-6.0.swift']:
        text = (source / manifest).read_text()
        assert 'name: "AMSMB2"' in text and 'type: .dynamic' in text
    assert 'open func connectShare(name: String, encrypted: Bool = false) async throws' in (source / 'AMSMB2/AMSMB2.swift').read_text()
    print('PASS AMSMB2 4.0.3 / libsmb2 source revisions, dynamic product and SwiftPM pins')


if __name__ == '__main__':
    main()
