#!/usr/bin/env python3
"""kasm.py -- the Kite two-pass RV32IM_Zicsr assembler.

A self-contained assembler (no GNU binutils needed) used for the ISA test
suite, the boot ROM experiments and the random co-simulation tests.

Features
  * every RV32I / RV32M / Zicsr / privileged instruction the core implements
  * pseudo-instructions: li la mv not neg nop j jr jalr(1-op) ret call tail
    beqz bnez blez bgez bltz bgtz bgt ble bgtu bleu seqz snez sltz sgtz
    csrr csrw csrs csrc csrwi csrsi csrci rdcycle rdtime rdinstret
  * directives: .org .align .balign .word .half .byte .ascii .asciz .string
    .space .zero .equ .set .globl .text .data .section (sections are laid
    out linearly in source order)
  * expressions: + - * / << >> & | ~ ( ), symbols, '.', char literals,
    %hi(expr) / %lo(expr)
Outputs: $readmemh word image (-o x.hex), raw binary (-b), listing (-l),
symbol map (-m).

usage: kasm.py src.S -o out.hex [-l out.lst] [-b out.bin] [--base 0x80000000]
"""
import argparse
import re
import sys

from rvisa import REGS, CSRS, INSTR, FIXED, enc_r, enc_i, enc_s, enc_b, enc_u, enc_j


class AsmError(Exception):
    pass


def hi20(v):
    return ((v + 0x800) >> 12) & 0xFFFFF


def lo12(v):
    v &= 0xFFF
    return v - 0x1000 if v & 0x800 else v


class Assembler:
    def __init__(self, base=0x80000000):
        self.base = base
        self.symbols = {}
        self.out = {}          # address -> byte
        self.listing = []
        self.pass_no = 1
        self.sizes = {}        # line id -> size decided in pass 1
        self.numlabels = {}    # "1" -> [(line id, address), ...] (local labels)
        self.cur_line = 0

    # ------------------------------------------------------------ expressions
    def eval(self, expr, pc, required=True):
        expr = expr.strip()
        m = re.fullmatch(r"%(hi|lo)\((.*)\)", expr)
        if m:
            v = self.eval(m.group(2), pc, required)
            if v is None:
                return None
            return hi20(v) if m.group(1) == "hi" else lo12(v)

        def char(mm):
            s = mm.group(1)
            s = bytes(s, "utf-8").decode("unicode_escape")
            return str(ord(s))
        e = re.sub(r"'(\\?.)'", char, expr)
        missing = []

        def local(mm):                       # GNU-style 1b / 1f local labels
            defs = self.numlabels.get(mm.group(1), [])
            if mm.group(2) == "b":
                c = [a for (l, a) in defs if l <= self.cur_line]
                v = c[-1] if c else None
            else:
                c = [a for (l, a) in defs if l > self.cur_line]
                v = c[0] if c else None
            if v is None:
                missing.append(mm.group(0))
                return "0"
            return str(v)
        e = re.sub(r"(?<![0-9A-Za-z_])(\d+)([bf])(?![0-9A-Za-z_])", local, e)

        def sym(mm):
            name = mm.group(0)
            if name == ".":
                return str(pc)
            if name in self.symbols:
                return str(self.symbols[name])
            missing.append(name)
            return "0"
        e = re.sub(r"(?<![0-9A-Za-z_x])(\.(?![0-9A-Za-z_])|[A-Za-z_.$][A-Za-z0-9_.$]*)", sym, e)
        if missing:
            if required and self.pass_no == 2:
                raise AsmError(f"undefined symbol(s): {', '.join(missing)}")
            return None
        e = e.replace("/", "//")
        try:
            return int(eval(e, {"__builtins__": {}}, {}))
        except Exception as ex:
            raise AsmError(f"bad expression '{expr}': {ex}")

    # -------------------------------------------------------------- operands
    @staticmethod
    def reg(s):
        s = s.strip()
        if s not in REGS:
            raise AsmError(f"bad register '{s}'")
        return REGS[s]

    def csr(self, s, pc):
        s = s.strip()
        if s in CSRS:
            return CSRS[s]
        return self.eval(s, pc)

    def memop(self, s, pc):
        m = re.fullmatch(r"\s*(.*)\(\s*([A-Za-z0-9]+)\s*\)\s*", s)
        if not m:
            raise AsmError(f"bad memory operand '{s}'")
        off = m.group(1).strip() or "0"
        return self.eval(off, pc), self.reg(m.group(2))

    # ---------------------------------------------------------------- emit
    def emit_bytes(self, addr, data):
        if self.pass_no == 2:
            for i, b in enumerate(data):
                self.out[addr + i] = b

    def emit_word(self, addr, w):
        self.emit_bytes(addr, (w & 0xFFFFFFFF).to_bytes(4, "little"))

    # -------------------------------------------------------------- pseudo
    def expand(self, mn, ops, pc, lid):
        """Return list of (mnemonic, operands) real instructions."""
        R = lambda *a: list(a)
        if mn == "nop":
            return [("addi", R("x0", "x0", "0"))]
        if mn == "li":
            rd, ex = ops[0], ops[1]
            v = self.eval(ex, pc, required=False)
            if self.pass_no == 1:
                small = v is not None and -2048 <= v <= 2047
                self.sizes[lid] = 1 if small else 2
            if self.sizes[lid] == 1:
                return [("addi", R(rd, "x0", str(v)))]
            v = self.eval(ex, pc) if self.pass_no == 2 else 0
            v &= 0xFFFFFFFF
            return [("lui", R(rd, str(hi20(v)))), ("addi", R(rd, rd, str(lo12(v))))]
        if mn == "la":
            rd, ex = ops
            v = self.eval(ex, pc, required=False) or 0
            off = (v - pc) & 0xFFFFFFFF
            return [("auipc", R(rd, str(hi20(off)))), ("addi", R(rd, rd, str(lo12(off))))]
        if mn in ("call", "tail"):
            tgt = self.eval(ops[0], pc, required=False) or 0
            off = (tgt - pc) & 0xFFFFFFFF
            link = "ra" if mn == "call" else "t1"
            rd = "ra" if mn == "call" else "x0"
            return [("auipc", R(link, str(hi20(off)))), ("jalr", R(rd, f"{lo12(off)}({link})"))]
        simple = {
            "mv":   lambda o: [("addi", R(o[0], o[1], "0"))],
            "not":  lambda o: [("xori", R(o[0], o[1], "-1"))],
            "neg":  lambda o: [("sub", R(o[0], "x0", o[1]))],
            "seqz": lambda o: [("sltiu", R(o[0], o[1], "1"))],
            "snez": lambda o: [("sltu", R(o[0], "x0", o[1]))],
            "sltz": lambda o: [("slt", R(o[0], o[1], "x0"))],
            "sgtz": lambda o: [("slt", R(o[0], "x0", o[1]))],
            "j":    lambda o: [("jal", R("x0", o[0]))],
            "jr":   lambda o: [("jalr", R("x0", "0(" + o[0] + ")"))],
            "ret":  lambda o: [("jalr", R("x0", "0(ra)"))],
            "beqz": lambda o: [("beq", R(o[0], "x0", o[1]))],
            "bnez": lambda o: [("bne", R(o[0], "x0", o[1]))],
            "blez": lambda o: [("bge", R("x0", o[0], o[1]))],
            "bgez": lambda o: [("bge", R(o[0], "x0", o[1]))],
            "bltz": lambda o: [("blt", R(o[0], "x0", o[1]))],
            "bgtz": lambda o: [("blt", R("x0", o[0], o[1]))],
            "bgt":  lambda o: [("blt", R(o[1], o[0], o[2]))],
            "ble":  lambda o: [("bge", R(o[1], o[0], o[2]))],
            "bgtu": lambda o: [("bltu", R(o[1], o[0], o[2]))],
            "bleu": lambda o: [("bgeu", R(o[1], o[0], o[2]))],
            "csrr": lambda o: [("csrrs", R(o[0], o[1], "x0"))],
            "csrw": lambda o: [("csrrw", R("x0", o[0], o[1]))],
            "csrs": lambda o: [("csrrs", R("x0", o[0], o[1]))],
            "csrc": lambda o: [("csrrc", R("x0", o[0], o[1]))],
            "csrwi": lambda o: [("csrrwi", R("x0", o[0], o[1]))],
            "csrsi": lambda o: [("csrrsi", R("x0", o[0], o[1]))],
            "csrci": lambda o: [("csrrci", R("x0", o[0], o[1]))],
            "rdcycle":   lambda o: [("csrrs", R(o[0], "cycle", "x0"))],
            "rdtime":    lambda o: [("csrrs", R(o[0], "time", "x0"))],
            "rdinstret": lambda o: [("csrrs", R(o[0], "instret", "x0"))],
        }
        if mn in simple:
            return simple[mn](ops)
        if mn == "jal" and len(ops) == 1:
            return [("jal", R("ra", ops[0]))]
        if mn == "jalr" and len(ops) == 1 and "(" not in ops[0]:
            return [("jalr", R("ra", "0(" + ops[0] + ")"))]
        return [(mn, ops)]

    def encode(self, mn, ops, pc):
        if mn in FIXED:
            return FIXED[mn]
        if mn not in INSTR:
            raise AsmError(f"unknown instruction '{mn}'")
        fmt, op, f3, f7 = INSTR[mn]
        ev = lambda s: self.eval(s, pc) if self.pass_no == 2 else (self.eval(s, pc, False) or 0)
        if fmt == "R":
            return enc_r(op, f3, f7, self.reg(ops[0]), self.reg(ops[1]), self.reg(ops[2]))
        if fmt == "SH":
            sh = ev(ops[2])
            if not 0 <= sh < 32:
                raise AsmError("shift amount out of range")
            return enc_r(op, f3, f7, self.reg(ops[0]), self.reg(ops[1]), sh)
        if fmt == "I":
            if mn == "jalr":
                if len(ops) == 2:
                    imm, rs1 = self.memop(ops[1], pc) if self.pass_no == 2 else (0, 0)
                    if self.pass_no == 1:
                        return 0
                else:
                    rs1, imm = self.reg(ops[1]), ev(ops[2])
                return enc_i(op, f3, self.reg(ops[0]), rs1, imm)
            return enc_i(op, f3, self.reg(ops[0]), self.reg(ops[1]), ev(ops[2]))
        if fmt == "L":
            if self.pass_no == 1:
                return 0
            imm, rs1 = self.memop(ops[1], pc)
            return enc_i(op, f3, self.reg(ops[0]), rs1, imm)
        if fmt == "S":
            if self.pass_no == 1:
                return 0
            imm, rs1 = self.memop(ops[1], pc)
            return enc_s(op, f3, rs1, self.reg(ops[0]), imm)
        if fmt == "B":
            if self.pass_no == 1:
                return 0
            return enc_b(op, f3, self.reg(ops[0]), self.reg(ops[1]), self.eval(ops[2], pc) - pc)
        if fmt == "U":
            return enc_u(op, self.reg(ops[0]), ev(ops[1]) & 0xFFFFF)
        if fmt == "J":
            if self.pass_no == 1:
                return 0
            return enc_j(op, self.reg(ops[0]), self.eval(ops[1], pc) - pc)
        if fmt in ("CSR", "CSRI"):
            c = self.csr(ops[1], pc) if self.pass_no == 2 else 0
            src = self.reg(ops[2]) if fmt == "CSR" else ev(ops[2])
            return enc_i(op, f3, self.reg(ops[0]), src, sext12(c))
        raise AsmError(f"unhandled format {fmt}")

    # ------------------------------------------------------------- parsing
    @staticmethod
    def split_ops(s):
        ops, depth, cur, q = [], 0, "", None
        for ch in s:
            if q:
                cur += ch
                if ch == q:
                    q = None
                continue
            if ch in "\"'":
                q = ch
            elif ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
            elif ch == "," and depth == 0:
                ops.append(cur.strip())
                cur = ""
                continue
            cur += ch
        if cur.strip():
            ops.append(cur.strip())
        return ops

    def run_pass(self, lines):
        pc = self.base
        for lid, (lineno, raw) in enumerate(lines):
            line = re.sub(r"(#|//).*$", "", raw) if '"' not in raw else _strip_comment(raw)
            line = line.strip()
            start_pc = pc
            self.cur_line = lid
            try:
                while True:
                    m = re.match(r"^(\d+):\s*(.*)$", line)
                    if m:
                        if self.pass_no == 1:
                            self.numlabels.setdefault(m.group(1), []).append((lid, pc))
                        line = m.group(2).strip()
                        continue
                    m = re.match(r"^([A-Za-z_.$][A-Za-z0-9_.$]*):\s*(.*)$", line)
                    if not m:
                        break
                    name = m.group(1)
                    if self.pass_no == 1:
                        if name in self.symbols:
                            raise AsmError(f"duplicate label '{name}'")
                        self.symbols[name] = pc
                    line = m.group(2).strip()
                if not line:
                    continue
                parts = line.split(None, 1)
                mn = parts[0].lower()
                ops = self.split_ops(parts[1]) if len(parts) > 1 else []
                if mn.startswith("."):
                    pc = self.directive(mn, ops, pc, parts[1] if len(parts) > 1 else "")
                else:
                    if pc % 4:
                        raise AsmError("instruction not word aligned")
                    for rmn, rops in self.expand(mn, ops, pc, lid):
                        w = self.encode(rmn, rops, pc)
                        self.emit_word(pc, w)
                        pc += 4
            except AsmError as e:
                raise AsmError(f"line {lineno}: {e}\n    {raw.strip()}")
            except ValueError as e:
                raise AsmError(f"line {lineno}: {e}\n    {raw.strip()}")
            if self.pass_no == 2:
                self.listing.append((start_pc, pc, raw.rstrip()))

    def directive(self, d, ops, pc, rest):
        ev = lambda s: self.eval(s, pc) if self.pass_no == 2 else (self.eval(s, pc, False) or 0)
        if d in (".globl", ".global", ".text", ".data", ".bss", ".section", ".type",
                 ".size", ".option", ".file", ".p2align_ignored", ".rodata"):
            return pc
        if d in (".equ", ".set"):
            v = self.eval(ops[1], pc, required=False)
            if v is not None:
                self.symbols[ops[0]] = v
            return pc
        if d == ".org":
            tgt = ev(ops[0])
            if tgt < pc:
                raise AsmError(".org moves backwards")
            self.emit_bytes(pc, bytes(tgt - pc))
            return tgt
        if d in (".align", ".p2align", ".balign"):
            n = ev(ops[0])
            a = n if d == ".balign" else (1 << n)
            pad = (-pc) % a
            self.emit_bytes(pc, bytes(pad))
            return pc + pad
        if d in (".word", ".4byte", ".long"):
            for o in ops:
                self.emit_word(pc, ev(o))
                pc += 4
            return pc
        if d in (".half", ".2byte", ".short"):
            for o in ops:
                self.emit_bytes(pc, (ev(o) & 0xFFFF).to_bytes(2, "little"))
                pc += 2
            return pc
        if d == ".byte":
            for o in ops:
                self.emit_bytes(pc, bytes([ev(o) & 0xFF]))
                pc += 1
            return pc
        if d in (".ascii", ".asciz", ".string"):
            m = re.match(r'^\s*"(.*)"\s*$', rest)
            if not m:
                raise AsmError("bad string")
            data = bytes(m.group(1), "utf-8").decode("unicode_escape").encode("latin-1")
            if d != ".ascii":
                data += b"\0"
            self.emit_bytes(pc, data)
            return pc + len(data)
        if d in (".space", ".zero", ".skip"):
            n = ev(ops[0])
            self.emit_bytes(pc, bytes(n))
            return pc + n
        raise AsmError(f"unknown directive {d}")

    def assemble(self, text):
        lines = list(enumerate(text.splitlines(), 1))
        self.pass_no = 1
        self.run_pass(lines)
        self.pass_no = 2
        self.run_pass(lines)
        return self.out


def _strip_comment(s):
    out, q = "", False
    for i, ch in enumerate(s):
        if ch == '"':
            q = not q
        if not q and (ch == "#" or s[i:i + 2] == "//"):
            break
        out += ch
    return out


def sext12(v):
    v &= 0xFFF
    return v - 0x1000 if v & 0x800 else v


def to_words(out, base):
    if not out:
        return []
    end = max(out) + 1
    n = (end - base + 3) // 4
    words = []
    for i in range(n):
        a = base + 4 * i
        words.append(sum(out.get(a + k, 0) << (8 * k) for k in range(4)))
    return words


def main():
    ap = argparse.ArgumentParser(description="Kite RV32IM assembler")
    ap.add_argument("src")
    ap.add_argument("-o", "--hex", help="$readmemh output")
    ap.add_argument("-b", "--bin", help="raw binary output")
    ap.add_argument("-l", "--lst", help="listing output")
    ap.add_argument("-m", "--map", help="symbol map output")
    ap.add_argument("--base", default="0x80000000")
    a = ap.parse_args()
    base = int(a.base, 0)
    asm = Assembler(base)
    try:
        out = asm.assemble(open(a.src).read())
    except AsmError as e:
        print(f"{a.src}: error: {e}", file=sys.stderr)
        sys.exit(1)
    words = to_words(out, base)
    if a.hex:
        with open(a.hex, "w") as f:
            for w in words:
                f.write(f"{w:08x}\n")
    if a.bin:
        with open(a.bin, "wb") as f:
            for w in words:
                f.write(w.to_bytes(4, "little"))
    if a.lst:
        from rvisa import disasm
        with open(a.lst, "w") as f:
            for s, e, src in asm.listing:
                if e > s and (e - s) % 4 == 0 and not src.strip().startswith("."):
                    for k, ad in enumerate(range(s, e, 4)):
                        w = sum(out.get(ad + j, 0) << (8 * j) for j in range(4))
                        f.write(f"{ad:08x}: {w:08x}  {disasm(w, ad):32s} {src if k == 0 else ''}\n")
                else:
                    f.write(f"{s:08x}:           {'':32s} {src}\n")
    if a.map:
        with open(a.map, "w") as f:
            for k, v in sorted(asm.symbols.items(), key=lambda kv: kv[1]):
                f.write(f"{v & 0xFFFFFFFF:08x} {k}\n")
    print(f"kasm: {a.src}: {len(words)} words, {len(asm.symbols)} symbols")


if __name__ == "__main__":
    main()
