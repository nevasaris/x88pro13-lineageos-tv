#!/usr/bin/env python3
"""List or extract partition images from a Rockchip RKFW firmware image (read-only on input).

Usage: rkfw-extract.py FIRMWARE.img [OUTPUT_DIR [NAME ...]]
Without OUTPUT_DIR it lists the embedded RKAF entries. With names, only those are extracted.
"""
import hashlib
import os
import struct
import sys

PART = struct.Struct('<32s60s5I')  # name, filename, nand_size, pos, nand_addr, padded_size, size


def entries(f):
    head = f.read(0x66)
    if head[:4] != b'RKFW':
        sys.exit('not an RKFW image')
    _, _, image_off, image_size = struct.unpack_from('<IIII', head, 0x19)
    f.seek(image_off)
    rkaf = f.read(140 + 16 * PART.size)
    if rkaf[:4] != b'RKAF':
        sys.exit('no RKAF archive at the declared offset')
    count = struct.unpack_from('<I', rkaf, 136)[0]
    if not 0 < count <= 16:
        sys.exit(f'unexpected entry count {count}')
    for i in range(count):
        name, filename, _, pos, _, _, size = PART.unpack_from(rkaf, 140 + i * PART.size)
        name = name.split(b'\0')[0].decode()
        filename = filename.split(b'\0')[0].decode()
        if pos + size > image_size:
            sys.exit(f'entry {name} runs past the archive')
        yield name, filename, image_off + pos, size


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    with open(sys.argv[1], 'rb') as f:
        items = list(entries(f))
        if len(sys.argv) == 2:
            for name, filename, off, size in items:
                print(f'{name:16} {filename:32} offset={off:#x} size={size}')
            return
        out, wanted = sys.argv[2], set(sys.argv[3:])
        os.makedirs(out, exist_ok=False)
        for name, filename, off, size in items:
            if wanted and name not in wanted:
                continue
            safe = os.path.basename(filename) or f'{name}.img'
            if safe in ('.', '..') or '/' in safe:
                sys.exit(f'unsafe filename {filename!r}')
            f.seek(off)
            digest = hashlib.sha256()
            with open(os.path.join(out, safe), 'xb') as dst:
                left = size
                while left:
                    chunk = f.read(min(left, 1 << 20))
                    if not chunk:
                        sys.exit(f'short read in {name}')
                    dst.write(chunk)
                    digest.update(chunk)
                    left -= len(chunk)
            print(f'{digest.hexdigest()}  {safe}')


if __name__ == '__main__':
    main()
