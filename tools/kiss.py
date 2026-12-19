#!/usr/bin/env python3
"""kiss.py -- Kite Instruction Set Simulator (golden reference model).

An architectural (not cycle-accurate) model of the Kite SoC: RV32IM_Zicsr,
M/U privilege, precise traps, the UX/UD base-bounds windows, RAM, UART TX,
CLINT registers and SYSCON sim-exit. It is the "golden model" the RTL is
co-simulated against: both write one line per retired instruction

    <pc> <inst> <rd> <value>          (rd = 0 / value = 0 when no write)
    TRAP <cause> <pc>                 (for every exception taken)

and tools/cosim.py diffs the two streams.

usage: kiss.py image.hex [--trace out.trace] [--max N] [--quiet]
"""
import argparse
import sys

from rvisa import decode, sext, CSRS

MASK = 0xFFFFFFFF
RAM_BASE = 0x80000000


class Trap(Exception):
    def __init__(self, cause, tval=0):
        self.cause, self.tval = cause, tval


class Kiss:
    def __init__(self, image, ram_size=128 * 1024, out=sys.stdout):
        self.ram = bytearray(ram_size)
        for i, w in enumerate(image):
            self.ram[4 * i:4 * i + 4] = (w & MASK).to_bytes(4, "little")
        self.ram_size = ram_size
        self.x = [0] * 32
        self.pc = RAM_BASE
        self.priv = 3
        self.csr = {k: 0 for k in CSRS.values()}
        self.mie_bit = self.mpie = 0
        self.mpp = 3
        self.mtimecmp = MASK << 32 | MASK
        self.mtime = 0
        self.msip = 0
        self.exit_code = None
        self.out = out
        self.uart = bytearray()
        self.instret = 0

    # ------------------------------------------------------------ memory
    def _dev(self, a):
        if 0 <= a - RAM_BASE < self.ram_size:
            return "ram"
        if a >> 16 == 0x0200:
            return "clint"
        if a >> 8 == 0x100000:
            return "uart"
        if a >> 8 == 0x100010:
            return "sys"
        return None

    def _in(self, a, lo, hi):
        return self.csr[lo] <= a < self.csr[hi]

    def load(self, a, size, signed):
        if a % size:
            raise Trap(4, a)
        if self.priv == 0 and not (self._in(a, 0x7C2, 0x7C3) or self._in(a, 0x7C0, 0x7C1)):
            raise Trap(5, a)
        dev = self._dev(a)
        if dev is None:
            raise Trap(5, a)
        if dev == "ram":
            o = a - RAM_BASE
            v = int.from_bytes(self.ram[o:o + size], "little")
        else:
            w = self.io_read(dev, a & ~3)
            v = (w >> (8 * (a & 3))) & ((1 << (8 * size)) - 1)
        return sext(v, 8 * size) & MASK if signed else v

    def store(self, a, size, v):
        if a % size:
            raise Trap(6, a)
        if self.priv == 0 and not self._in(a, 0x7C2, 0x7C3):
            raise Trap(7, a)
        dev = self._dev(a)
        if dev is None:
            raise Trap(7, a)
        if dev == "ram":
            o = a - RAM_BASE
            self.ram[o:o + size] = (v & ((1 << (8 * size)) - 1)).to_bytes(size, "little")
        else:
            self.io_write(dev, a & ~3, (v << (8 * (a & 3))) & MASK, size)

    def io_read(self, dev, a):
        if dev == "clint":
            off = a & 0xFFFF
            return {0: self.msip, 0x4000: self.mtimecmp & MASK, 0x4004: self.mtimecmp >> 32,
                    0xBFF8: self.mtime & MASK, 0xBFFC: self.mtime >> 32}.get(off, 0)
        if dev == "uart":
            off = a & 0xFF
            if off == 0x04:
                return 1 << 31           # RX FIFO empty
            if off == 0x08:
                return 0b100             # TX idle
            return 0
        if dev == "sys":
            return {0x0C: self.ram_size}.get(a & 0xFF, 0)
        return 0

    def io_write(self, dev, a, v, size):
        off = a & 0xFFFF
        if dev == "uart" and (a & 0xFF) == 0:
            self.uart.append(v & 0xFF)
            if self.out:
                self.out.write(chr(v & 0xFF))
        elif dev == "sys" and (a & 0xFF) == 0:
            self.exit_code = v
        elif dev == "clint" and size == 4:
            if off == 0:
                self.msip = v & 1
            elif off == 0x4000:
                self.mtimecmp = (self.mtimecmp & ~MASK) | v
            elif off == 0x4004:
                self.mtimecmp = (self.mtimecmp & MASK) | (v << 32)

    def fetch(self, a):
        if not 0 <= a - RAM_BASE < self.ram_size or \
                (self.priv == 0 and not self._in(a, 0x7C0, 0x7C1)):
            raise Trap(1, a)
        o = a - RAM_BASE
        return int.from_bytes(self.ram[o:o + 4], "little")

    # ------------------------------------------------------------ CSRs
    def csr_read(self, n):
        if n == 0x300:
            return (self.mpp << 11) | (self.mpie << 7) | (self.mie_bit << 3)
        if n == 0x301:
            return 0x40101100
        if n == 0x344:
            return (int(self.mtime >= self.mtimecmp) << 7) | (self.msip << 3)
        if n in (0xC00, 0xB00):
            return self.csr[0xB00] & MASK
        if n in (0xC02, 0xB02):
            return self.instret & MASK
        if n in (0xC82, 0xB82):
            return self.instret >> 32
        if n == 0xC01:
            return self.mtime & MASK
        if n == 0xC81:
            return self.mtime >> 32
        return self.csr[n]

    def csr_write(self, n, v):
        if n == 0x300:
            self.mie_bit, self.mpie = (v >> 3) & 1, (v >> 7) & 1
            self.mpp = 0 if ((v >> 11) & 3) == 0 else 3
        elif n == 0x304:
            self.csr[n] = v & 0x888
        elif n == 0x305:
            self.csr[n] = v & ~2 & MASK
        elif n == 0x341:
            self.csr[n] = v & ~3 & MASK
        elif n == 0xB02:
            self.instret = (self.instret & ~MASK) | v
        elif n == 0xB82:
            self.instret = (self.instret & MASK) | (v << 32)
        elif n in (0x301, 0x344, 0x306, 0x310):
            pass
        else:
            self.csr[n] = v & MASK

    # ------------------------------------------------------------ execute
    def take_trap(self, cause, tval):
        self.csr[0x341] = self.pc & ~3
        self.csr[0x342] = cause
        self.csr[0x343] = tval & MASK
        self.mpie, self.mie_bit, self.mpp = self.mie_bit, 0, self.priv
        self.priv = 3
        self.pc = self.csr[0x305] & ~3

    def step(self, trace=None):
        """Execute one instruction. Returns False when the program exits."""
        x = self.x
        pc = self.pc
        try:
            w = self.fetch(pc)
            d = decode(w)
            n = d["name"]
            rd, r1, r2, imm = d["rd"], x[d["rs1"]], x[d["rs2"]], d["imm"]
            res = None
            npc = (pc + 4) & MASK
            if n is None:
                raise Trap(2, w)
            if n == "lui":
                res = imm
            elif n == "auipc":
                res = (pc + imm) & MASK
            elif n == "jal":
                tgt = (pc + imm) & MASK
                if tgt & 3:
                    raise Trap(0, tgt)
                res, npc = (pc + 4) & MASK, tgt
            elif n == "jalr":
                tgt = (r1 + imm) & MASK & ~1
                if tgt & 3:
                    raise Trap(0, tgt)
                res, npc = (pc + 4) & MASK, tgt
            elif d.get("fmt") == "B":
                s1, s2 = sext(r1, 32), sext(r2, 32)
                take = {"beq": r1 == r2, "bne": r1 != r2, "blt": s1 < s2, "bge": s1 >= s2,
                        "bltu": r1 < r2, "bgeu": r1 >= r2}[n]
                if take:
                    tgt = (pc + imm) & MASK
                    if tgt & 3:
                        raise Trap(0, tgt)
                    npc = tgt
            elif d.get("fmt") == "L":
                a = (r1 + imm) & MASK
                size = {"lb": 1, "lbu": 1, "lh": 2, "lhu": 2, "lw": 4}[n]
                res = self.load(a, size, n in ("lb", "lh"))
            elif d.get("fmt") == "S":
                a = (r1 + imm) & MASK
                self.store(a, {"sb": 1, "sh": 2, "sw": 4}[n], r2)
            elif d.get("fmt") in ("I", "SH", "R") and n not in ("jalr",):
                b = r2 if d["fmt"] == "R" else imm & MASK
                res = self.alu(n, r1, b)
            elif d.get("fmt") in ("CSR", "CSRI"):
                c = imm
                src = r1 if d["fmt"] == "CSR" else d["rs1"]
                f3 = d["f3"] & 3
                wr = f3 == 1 or d["rs1"] != 0
                if c not in self.csr or ((c >> 8) & 3) > self.priv or (wr and (c >> 10) == 3):
                    raise Trap(2, w)
                old = self.csr_read(c)
                if wr:
                    new = src if f3 == 1 else (old | src) if f3 == 2 else (old & ~src)
                    self.csr_write(c, new & MASK)
                res = old
            elif n == "ecall":
                raise Trap(8 if self.priv == 0 else 11, 0)
            elif n == "ebreak":
                raise Trap(3, pc)
            elif n == "mret":
                if self.priv != 3:
                    raise Trap(2, w)
                self.priv, self.mie_bit, self.mpie, self.mpp = self.mpp, self.mpie, 1, 0
                npc = self.csr[0x341]
            elif n in ("wfi", "fence", "fence.i"):
                pass
            else:
                raise Trap(2, w)
            if res is not None and rd:
                x[rd] = res & MASK
            if trace:
                if res is not None and rd:
                    trace.write(f"{pc:08x} {w:08x} {rd:2d} {res & MASK:08x}\n")
                else:
                    trace.write(f"{pc:08x} {w:08x}  0 00000000\n")
            self.pc = npc
            self.instret += 1
        except Trap as t:
            if trace:
                trace.write(f"TRAP {t.cause:08x} {pc:08x}\n")
            self.take_trap(t.cause, t.tval)
        self.csr[0xB00] += 1
        self.mtime += 1
        return self.exit_code is None

    @staticmethod
    def alu(n, a, b):
        sa, sb = sext(a, 32), sext(b & MASK, 32)
        sh = b & 31
        if n in ("add", "addi"):
            return a + b
        if n == "sub":
            return a - b
        if n in ("sll", "slli"):
            return a << sh
        if n in ("slt", "slti"):
            return int(sa < sb)
        if n in ("sltu", "sltiu"):
            return int(a < (b & MASK))
        if n in ("xor", "xori"):
            return a ^ b
        if n in ("srl", "srli"):
            return a >> sh
        if n in ("sra", "srai"):
            return sa >> sh
        if n in ("or", "ori"):
            return a | b
        if n in ("and", "andi"):
            return a & b
        if n == "mul":
            return a * b
        if n == "mulh":
            return (sa * sb) >> 32
        if n == "mulhsu":
            return (sa * b) >> 32
        if n == "mulhu":
            return (a * b) >> 32
        if n == "div":
            if sb == 0:
                return MASK
            if sa == -2**31 and sb == -1:
                return a
            q = abs(sa) // abs(sb)
            return -q if (sa < 0) != (sb < 0) else q
        if n == "divu":
            return MASK if b == 0 else a // b
        if n == "rem":
            if sb == 0:
                return a
            if sa == -2**31 and sb == -1:
                return 0
            r = abs(sa) % abs(sb)
            return -r if sa < 0 else r
        if n == "remu":
            return a if b == 0 else a % b
        raise Trap(2, 0)


def load_hex(path):
    return [int(l, 16) for l in open(path) if l.strip() and not l.startswith("@")]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("hex")
    ap.add_argument("--trace")
    ap.add_argument("--max", type=int, default=10_000_000)
    ap.add_argument("--quiet", action="store_true")
    a = ap.parse_args()
    sim = Kiss(load_hex(a.hex), out=None if a.quiet else sys.stdout)
    tr = open(a.trace, "w") if a.trace else None
    n = 0
    while n < a.max and sim.step(tr):
        n += 1
    if tr:
        tr.close()
    code = sim.exit_code
    print(f"\n[kiss] {sim.instret} instructions, exit code {code if code is not None else 'TIMEOUT'}",
          file=sys.stderr)
    sys.exit(0 if code == 0 else 1)


if __name__ == "__main__":
    main()
