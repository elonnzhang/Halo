#!/usr/bin/env python3
"""Append an LC_LOAD_WEAK_DYLIB to a thin, unsigned 64-bit Mach-O in place.

Used by scripts/smoke.sh on its throwaway copy of Halo only.
usage: add_load_command.py <binary> <dylib install name>
"""
import struct
import sys

LC_SEGMENT_64, LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB = 0x19, 0xC, 0x80000018

path, name = sys.argv[1], sys.argv[2].encode() + b"\0"
data = bytearray(open(path, "rb").read())
magic, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", data, 0)
if magic != 0xFEEDFACF:
    sys.exit("error: not a thin 64-bit Mach-O (lipo -thin first)")

offset, first_section = 32, len(data)
for _ in range(ncmds):
    cmd, size = struct.unpack_from("<II", data, offset)
    if cmd == LC_SEGMENT_64:
        for i in range(struct.unpack_from("<I", data, offset + 64)[0]):
            section_offset = struct.unpack_from("<I", data, offset + 72 + i * 80 + 48)[0]
            if section_offset:
                first_section = min(first_section, section_offset)
    if cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB) and name[:-1] in data[offset:offset + size]:
        sys.exit("error: load command already present")
    offset += size

padded = name + b"\0" * (-(24 + len(name)) % 8)
command = struct.pack("<IIIIII", LC_LOAD_WEAK_DYLIB, 24 + len(padded), 24, 2, 0x10000, 0x10000) + padded
end = 32 + sizeofcmds
if end + len(command) > first_section or any(data[end:end + len(command)]):
    sys.exit(f"error: no room for a {len(command)}-byte load command "
             f"({first_section - end} bytes of header padding)")
data[end:end + len(command)] = command
struct.pack_into("<II", data, 16, ncmds + 1, sizeofcmds + len(command))
open(path, "wb").write(data)
