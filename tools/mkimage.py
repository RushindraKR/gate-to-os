#!/usr/bin/env python3
"""mkimage.py -- lay out the KiteOS RAM image: kernel at offset 0 (64 KiB max),
user program image at offset 0x10000 (0x80010000)."""
import sys
k = open(sys.argv[1], "rb").read()
u = open(sys.argv[2], "rb").read()
if len(k) > 0x10000:
    sys.exit(f"kernel image too large: {len(k)} bytes")
if len(u) > 0x8000:
    sys.exit(f"user image too large: {len(u)} bytes")
open(sys.argv[3], "wb").write(k + bytes(0x10000 - len(k)) + u)
print(f"mkimage: kernel {len(k)} bytes, user image {len(u)} bytes")
