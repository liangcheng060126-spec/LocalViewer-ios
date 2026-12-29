#!/usr/bin/env python3
"""Check the declarations actually packaged in the unsigned IPA (stdlib only)."""
import plistlib
import sys
import zipfile


def verify(path):
    with zipfile.ZipFile(path) as archive:
        roots = [name for name in archive.namelist()
                 if name.startswith('Payload/') and name.endswith('.app/Info.plist') and name.count('/') == 2]
        if len(roots) != 1:
            raise ValueError('Expected one application Info.plist')
        root = roots[0].removesuffix('Info.plist')
        for name in ['Info.plist', 'en.lproj/InfoPlist.strings', 'zh-Hans.lproj/InfoPlist.strings']:
            values = plistlib.loads(archive.read(root + name))
            for key in ['NSFaceIDUsageDescription', 'NSLocalNetworkUsageDescription']:
                if not isinstance(values.get(key), str) or not values[key].strip():
                    raise ValueError('Missing packaged permission: ' + name + ':' + key)
    print('PASS packaged IPA Face ID and local-network declarations in base/en/zh-Hans')


if __name__ == '__main__':
    verify(sys.argv[1])
