from pathlib import Path
import hashlib
import struct


def patch(arch, digest, edits):
    data = bytearray(Path(f'input{arch}.so').read_bytes())
    assert hashlib.sha256(data).hexdigest() == digest
    for off, old, new in edits:
        assert len(old) == len(new) and data[off:off+len(old)] == old
        data[off:off+len(old)] = new
    Path(f'fixed{arch}.so').write_bytes(data)


def branch(src, dst):
    assert (dst-src) % 4 == 0 and abs(dst-src) < 1 << 27
    return struct.pack('<I', 0x14000000 | (((dst-src)//4) & 0x3ffffff))


# Thumb: AVC's finite nonnegative bitrate table has maximum 800000.
# Its product fits unsigned 32 bits; bit 31 is set exactly when it must clamp.
patch(32, '908b52cf0e57bd4b9e675f0fb1ad67c9b2acba3732fc51d52d7fead5c176b33c', [
    (0x18c4c, bytes.fromhex('b0ebe17f41f03c84'), bytes.fromhex('002948bf6ff00041')),
])
# AArch64: retain the existing wide multiply and checked fit; only route the
# High 10 overflow branch through padding between .text and .plt to clamp.
patch(64, 'cb13d843d07bf3f5732a310520dd73d5f27aa462a0da9d19cac8cef6b6d259d6', [
    (0x25378, bytes.fromhex('a5060014'), branch(0x25378, 0x2e554)),
    (0x2e554, bytes(8), bytes.fromhex('0800b012') + branch(0x2e558, 0x250d0)),
])
