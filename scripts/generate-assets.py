#!/usr/bin/env python3
"""Reproduce tiny offline probe fixtures using only stdlib; preserve the imported app icon."""
import base64
import io
from pathlib import Path
import struct
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[1]


def png(width, height, pixels):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    scan = b''.join(b'\0' + pixels[y * width * 3:(y + 1) * width * 3] for y in range(height))
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(scan, 9)) + chunk(b'IEND', b'')


def main():
    fixtures = {}
    for name, method in [('stored', zipfile.ZIP_STORED), ('deflate', zipfile.ZIP_DEFLATED)]:
        out = io.BytesIO()
        with zipfile.ZipFile(out, 'w', compression=method) as archive:
            info = zipfile.ZipInfo('probe.txt', (2026, 1, 1, 0, 0, 0))
            info.compress_type = method
            archive.writestr(info, b'hello')
        fixtures[name] = out.getvalue()
    fixtures['image'] = png(2, 2, bytes([20, 100, 120]) * 4)
    swift = 'import Foundation\n\n// Fixed, tiny, non-user data used by the offline diagnostic probes.\nenum ProbeFixtures {\n'
    for name, data in fixtures.items():
        swift += f'    static let {name} = Data(base64Encoded: "{base64.b64encode(data).decode()}")!\n'
    swift += '}\n'
    (ROOT / 'Core/ProbeFixtures.swift').write_text(swift, encoding='utf-8', newline='\n')
    print('Generated three offline fixtures; existing app icon preserved.')


if __name__ == '__main__':
    main()
