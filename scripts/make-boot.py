#!/usr/bin/env python3
"""Make the boot image from the stock Black 2025-03-06 boot.img by editing its header command line.

Usage: make-boot.py [--country CC] [--permissive] STOCK_BOOT.img NEW_BOOT.img

- Sets androidboot.wificountrycode (stock: CN) to CC, so Wi-Fi uses that country's rules.
- Removes androidboot.selinux=permissive, so Android boots with SELinux enforcing.
  --permissive keeps it (development only).
Only the 512-byte command-line field of the version 2 boot header changes. The header id hashes
the kernel, ramdisk and DTB, not the command line, and the box's bootloader is unlocked.
Get STOCK_BOOT.img with: python3 -I scripts/rkfw-extract.py FIRMWARE.img OUT_DIR boot
"""
import hashlib
import os
import re
import sys

STOCK_SHA256 = '1f666eee23fb8adb756ab583c9516feb8ee4a866c04b3996b21ead81ef0c987b'
CMDLINE = slice(64, 64 + 512)  # boot header v0-v2: cmdline[512] at offset 64
STOCK_COUNTRY = b' androidboot.wificountrycode=CN '
PERMISSIVE = b' androidboot.selinux=permissive'


def main(argv):
    country, permissive, args = None, False, []
    it = iter(argv)
    for a in it:
        if a == '--country':
            country = next(it, '')
        elif a == '--permissive':
            permissive = True
        else:
            args.append(a)
    if len(args) != 2 or (country is not None and not re.fullmatch(r'[A-Z]{2}', country)):
        sys.exit(__doc__)
    src, dst = args
    data = bytearray(open(src, 'rb').read())
    if hashlib.sha256(data).hexdigest() != STOCK_SHA256:
        sys.exit(f'{src}: not the pinned stock boot.img ({STOCK_SHA256})')
    if data[:8] != b'ANDROID!' or int.from_bytes(data[40:44], 'little') != 2:
        sys.exit(f'{src}: not a version 2 Android boot image')
    field = bytes(data[CMDLINE])
    cmd = field.split(b'\0')[0]
    if field[len(cmd):].strip(b'\0') or cmd.count(STOCK_COUNTRY) != 1 or cmd.count(PERMISSIVE) != 1:
        sys.exit(f'{src}: unexpected command line')
    if country:
        cmd = cmd.replace(STOCK_COUNTRY, f' androidboot.wificountrycode={country} '.encode())
    if not permissive:
        cmd = cmd.replace(PERMISSIVE, b'')
    data[CMDLINE] = cmd.ljust(512, b'\0')
    try:
        fd = os.open(dst, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
    except FileExistsError:
        sys.exit(f'{dst}: already exists')
    with os.fdopen(fd, 'wb') as f:
        f.write(data)
    print(cmd.decode())
    print(f'{hashlib.sha256(data).hexdigest()}  {dst}')


if __name__ == '__main__':
    main(sys.argv[1:])
