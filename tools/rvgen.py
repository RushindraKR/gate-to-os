#!/usr/bin/env python3
"""rvgen.py -- constrained-random RV32IM test program generator.

Produces kasm assembly that hammers the pipeline: dense RAW dependencies
(small register pool), load-use pairs, forward branches, counted loops,
JAL/JALR, mul/div with edge operands, CSR read-modify-write and precise
exceptions (misaligned loads/stores, illegal instructions, ECALL, EBREAK)
handled by a trap handler that skips the faulting instruction.

The program is run on both the RTL and the kiss.py golden model and the
retirement traces are diffed (tools/cosim.py).

usage: rvgen.py --seed N [--n 400] -o prog.S
"""
import argparse
import random

POOL = [f"x{i}" for i in range(1, 16)]          # destinations
SRC = ["x0"] + POOL
EDGE = [0, 1, -1, 2, 0x7FFFFFFF, -0x80000000, 0x80000000, 0xFFFF, 0x1234_5678, -7, 3]

R_OPS = ["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and",
         "mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"]
I_OPS = ["addi", "slti", "sltiu", "xori", "ori", "andi"]
SH_OPS = ["slli", "srli", "srai"]
BR = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]


class Gen:
    def __init__(self, seed, n):
        self.r = random.Random(seed)
        self.n = n
        self.lines = []
        self.lbl = 0

    def label(self):
        self.lbl += 1
        return f"L{self.lbl}"

    def e(self, s):
        self.lines.append("    " + s)

    def rd(self):
        return self.r.choice(POOL)

    def rs(self):
        # bias towards recently written registers to create RAW hazards
        if self.r.random() < 0.6 and self.recent:
            return self.r.choice(self.recent[-3:])
        return self.r.choice(SRC)

    def wrote(self, reg):
        self.recent.append(reg)

    def imm12(self):
        return self.r.choice([0, 1, -1, 2047, -2048, self.r.randint(-2048, 2047)])

    def simple(self):
        r = self.r
        k = r.random()
        if k < 0.35:
            d = self.rd()
            self.e(f"{r.choice(R_OPS)} {d}, {self.rs()}, {self.rs()}")
            self.wrote(d)
        elif k < 0.55:
            d = self.rd()
            self.e(f"{r.choice(I_OPS)} {d}, {self.rs()}, {self.imm12()}")
            self.wrote(d)
        elif k < 0.62:
            d = self.rd()
            self.e(f"{r.choice(SH_OPS)} {d}, {self.rs()}, {r.randint(0, 31)}")
            self.wrote(d)
        elif k < 0.67:
            d = self.rd()
            self.e(f"{r.choice(['lui', 'auipc'])} {d}, {r.randint(0, 0xFFFFF)}")
            self.wrote(d)
        elif k < 0.80:
            op, sz = r.choice([("lw", 4), ("lh", 2), ("lhu", 2), ("lb", 1), ("lbu", 1)])
            off = r.randrange(0, 256, sz)
            if r.random() < 0.03 and sz > 1:
                off += 1                                  # misaligned -> trap
            d = self.rd()
            self.e(f"{op} {d}, {off}(x31)")
            self.wrote(d)
            if r.random() < 0.5:                          # load-use
                d2 = self.rd()
                self.e(f"add {d2}, {d}, {self.rs()}")
                self.wrote(d2)
        elif k < 0.90:
            op, sz = r.choice([("sw", 4), ("sh", 2), ("sb", 1)])
            off = r.randrange(0, 256, sz)
            if r.random() < 0.03 and sz > 1:
                off += 1
            self.e(f"{op} {self.rs()}, {off}(x31)")
        elif k < 0.95:
            d = self.rd()
            op = r.choice(["csrrw", "csrrs", "csrrc"])
            self.e(f"{op} {d}, mscratch, {self.rs()}")
            self.wrote(d)
            if r.random() < 0.3:
                d = self.rd()
                self.e(f"csrr {d}, instret")
                self.wrote(d)
        else:
            t = r.choice(["ecall", "ebreak", ".word 0x00000000", ".word 0xffffffff",
                          "csrw mvendorid, x1", "mret_in_u"])
            if t == "mret_in_u":
                t = "ecall"
            self.e(t)

    def block(self):
        r = self.r
        k = r.random()
        if k < 0.70:
            self.simple()
        elif k < 0.82:                                    # forward branch
            L = self.label()
            self.e(f"{r.choice(BR)} {self.rs()}, {self.rs()}, {L}")
            for _ in range(r.randint(1, 3)):
                self.simple()
            self.lines.append(f"{L}:")
        elif k < 0.89:                                    # counted loop
            L = self.label()
            self.e(f"li x16, {r.randint(1, 6)}")
            self.lines.append(f"{L}:")
            for _ in range(r.randint(1, 4)):
                self.simple()
            self.e("addi x16, x16, -1")
            self.e(f"bnez x16, {L}")
        elif k < 0.95:                                    # jal over code
            L = self.label()
            self.e(f"jal x17, {L}")
            self.simple()
            self.lines.append(f"{L}:")
            self.e("add x1, x17, x0")
            self.wrote("x1")
        else:                                             # indirect jump
            L = self.label()
            self.e(f"la x18, {L}")
            self.e("jalr x19, 0(x18)")
            self.simple()
            self.lines.append(f"{L}:")

    def program(self):
        self.recent = []
        out = [
            "# generated by rvgen.py -- constrained-random co-simulation test",
            "_start:",
            "    la x30, trap",
            "    csrw mtvec, x30",
            "    la x31, data",
        ]
        self.lines = out
        for reg in POOL:
            self.e(f"li {reg}, {self.r.choice(EDGE) & 0xFFFFFFFF}")
        for _ in range(self.n):
            self.block()
        self.lines += [
            "    li x30, 0x10001000",
            "    sw x0, 0(x30)",
            "halt: j halt",
            "",
            "# trap handler: skip the faulting instruction",
            "trap:",
            "    csrr x30, mepc",
            "    addi x30, x30, 4",
            "    csrw mepc, x30",
            "    mret",
            "",
            ".align 4",
            "data:",
        ]
        for _ in range(64):
            self.lines.append(f"    .word {self.r.getrandbits(32):#010x}")
        return "\n".join(self.lines) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--n", type=int, default=400)
    ap.add_argument("-o", required=True)
    a = ap.parse_args()
    open(a.o, "w").write(Gen(a.seed, a.n).program())


if __name__ == "__main__":
    main()
