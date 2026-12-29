"""Small stdlib Mach-O reader, shared by download and embedded artifact audits."""
import struct


def arm64(data):
    if data[:4] == b'\xca\xfe\xba\xbe':
        count = struct.unpack_from('>I', data, 4)[0]
        assert count <= 16
        for index in range(count):
            cpu, _, offset, size, _ = struct.unpack_from('>IIIII', data, 8 + 20 * index)
            if cpu == 0x100000c:
                assert offset + size <= len(data)
                return data[offset:offset + size]
        raise ValueError('No arm64 slice')
    assert data[:4] == b'\xcf\xfa\xed\xfe'
    return data


def inspect(data):
    assert data[:4] == b'\xcf\xfa\xed\xfe', 'Must be thin 64-bit Mach-O'
    _, cpu, _, filetype, count, command_size, _, _ = struct.unpack_from('<8I', data)
    assert cpu == 0x100000c and filetype == 6, 'Must be arm64 MH_DYLIB'
    assert count < 512 and command_size <= len(data) - 32
    offset = 32
    result = {'architecture': 'arm64', 'type': 'MH_DYLIB', 'dependencies': []}
    version = lambda value: '.'.join(str(part) for part in (value >> 16, (value >> 8) & 255, value & 255)).removesuffix('.0')
    for _ in range(count):
        command, size = struct.unpack_from('<II', data, offset)
        assert size >= 8 and offset + size <= 32 + command_size
        if command == 0x32:
            platform, minimum, sdk = struct.unpack_from('<III', data, offset + 8)
            assert platform == 2, 'Simulator/non-iOS slice'
            result.update(platform='IOS', minimum_os=version(minimum), sdk=version(sdk))
        elif command == 0x25:
            minimum, sdk = struct.unpack_from('<II', data, offset + 8)
            result.update(platform='IOS', minimum_os=version(minimum), sdk=version(sdk))
        elif command in (0xd, 0xc, 0x80000018, 0x8000001f):
            start = struct.unpack_from('<I', data, offset + 8)[0]
            assert start < size
            name = data[offset + start:offset + size].split(b'\0', 1)[0].decode()
            if command == 0xd:
                result['install_name'] = name
            else:
                result['dependencies'].append(name)
        offset += size
    assert result.get('platform') == 'IOS'
    assert tuple(map(int, result['minimum_os'].split('.'))) <= (16, 0)
    assert result.get('install_name', '').startswith('@rpath/')
    assert all(name.startswith(('/System/Library/', '/usr/lib/', '@rpath/')) for name in result['dependencies'])
    return result
