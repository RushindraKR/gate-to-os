#!/usr/bin/env python3
"""elf2hex.py -- convert a flat binary (from llvm-objcopy -O binary) to a
$readmemh image of 32-bit little-endian words."""
import sys
data = open(sys.argv[1], "rb").read()
data += bytes((-len(data)) % 4)
with open(sys.argv[2], "w") as f:
    for i in range(0, len(data), 4):
        f.write(f"{int.from_bytes(data[i:i+4], 'little'):08x}\n")
