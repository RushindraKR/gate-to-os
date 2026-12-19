"""rvisa.py -- shared RV32IM_Zicsr instruction tables for the Kite toolchain.

Used by:
  kasm.py  (assembler)      -> encode()
  kdis.py  (disassembler)   -> decode()/disasm()
  kiss.py  (golden ISS)     -> decode()
"""

REGS = {f"x{i}": i for i in range(32)}
ABI = ["zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0", "s1",
       "a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7",
       "s2", "s3", "s4", "s5", "s6", "s7", "s8", "s9", "s10", "s11",
       "t3", "t4", "t5", "t6"]
for _i, _n in enumerate(ABI):
    REGS[_n] = _i
REGS["fp"] = 8

CSRS = {
    "mstatus": 0x300, "misa": 0x301, "mie": 0x304, "mtvec": 0x305,
    "mcounteren": 0x306, "mstatush": 0x310, "mscratch": 0x340, "mepc": 0x341,
    "mcause": 0x342, "mtval": 0x343, "mip": 0x344,
    "mcycle": 0xB00, "minstret": 0xB02, "mcycleh": 0xB80, "minstreth": 0xB82,
    "mhpmcounter3": 0xB03, "mhpmcounter4": 0xB04, "mhpmcounter5": 0xB05,
    "cycle": 0xC00, "time": 0xC01, "instret": 0xC02,
    "cycleh": 0xC80, "timeh": 0xC81, "instreth": 0xC82,
    "mvendorid": 0xF11, "marchid": 0xF12, "mimpid": 0xF13, "mhartid": 0xF14,
    "uxbase": 0x7C0, "uxlimit": 0x7C1, "udbase": 0x7C2, "udlimit": 0x7C3,
}
CSR_NAMES = {v: k for k, v in CSRS.items()}

# name: (format, opcode, funct3, funct7)
INSTR = {
    "lui":   ("U", 0b0110111, None, None),
    "auipc": ("U", 0b0010111, None, None),
    "jal":   ("J", 0b1101111, None, None),
    "jalr":  ("I", 0b1100111, 0, None),
    "beq":   ("B", 0b1100011, 0, None), "bne":  ("B", 0b1100011, 1, None),
    "blt":   ("B", 0b1100011, 4, None), "bge":  ("B", 0b1100011, 5, None),
    "bltu":  ("B", 0b1100011, 6, None), "bgeu": ("B", 0b1100011, 7, None),
    "lb":    ("L", 0b0000011, 0, None), "lh":   ("L", 0b0000011, 1, None),
    "lw":    ("L", 0b0000011, 2, None), "lbu":  ("L", 0b0000011, 4, None),
    "lhu":   ("L", 0b0000011, 5, None),
    "sb":    ("S", 0b0100011, 0, None), "sh":   ("S", 0b0100011, 1, None),
    "sw":    ("S", 0b0100011, 2, None),
    "addi":  ("I", 0b0010011, 0, None), "slti":  ("I", 0b0010011, 2, None),
    "sltiu": ("I", 0b0010011, 3, None), "xori":  ("I", 0b0010011, 4, None),
    "ori":   ("I", 0b0010011, 6, None), "andi":  ("I", 0b0010011, 7, None),
    "slli":  ("SH", 0b0010011, 1, 0x00), "srli": ("SH", 0b0010011, 5, 0x00),
    "srai":  ("SH", 0b0010011, 5, 0x20),
    "add":   ("R", 0b0110011, 0, 0x00), "sub":  ("R", 0b0110011, 0, 0x20),
    "sll":   ("R", 0b0110011, 1, 0x00), "slt":  ("R", 0b0110011, 2, 0x00),
    "sltu":  ("R", 0b0110011, 3, 0x00), "xor":  ("R", 0b0110011, 4, 0x00),
    "srl":   ("R", 0b0110011, 5, 0x00), "sra":  ("R", 0b0110011, 5, 0x20),
    "or":    ("R", 0b0110011, 6, 0x00), "and":  ("R", 0b0110011, 7, 0x00),
    "mul":   ("R", 0b0110011, 0, 0x01), "mulh":  ("R", 0b0110011, 1, 0x01),
    "mulhsu":("R", 0b0110011, 2, 0x01), "mulhu": ("R", 0b0110011, 3, 0x01),
    "div":   ("R", 0b0110011, 4, 0x01), "divu":  ("R", 0b0110011, 5, 0x01),
    "rem":   ("R", 0b0110011, 6, 0x01), "remu":  ("R", 0b0110011, 7, 0x01),
    "csrrw": ("CSR", 0b1110011, 1, None), "csrrs": ("CSR", 0b1110011, 2, None),
    "csrrc": ("CSR", 0b1110011, 3, None), "csrrwi": ("CSRI", 0b1110011, 5, None),
    "csrrsi":("CSRI", 0b1110011, 6, None), "csrrci": ("CSRI", 0b1110011, 7, None),
}
FIXED = {
    "ecall": 0x00000073, "ebreak": 0x00100073, "mret": 0x30200073,
    "wfi": 0x10500073, "fence": 0x0FF0000F, "fence.i": 0x0000100F,
}


def _chk(val, bits, signed, what):
    lo, hi = (-(1 << (bits - 1)), (1 << (bits - 1)) - 1) if signed else (0, (1 << bits) - 1)
    if not lo <= val <= hi:
        raise ValueError(f"{what} {val} out of range [{lo}, {hi}]")


def enc_r(op, f3, f7, rd, rs1, rs2):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(op, f3, rd, rs1, imm):
    _chk(imm, 12, True, "I-immediate")
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(op, f3, rs1, rs2, imm):
    _chk(imm, 12, True, "S-immediate")
    imm &= 0xFFF
    return ((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | op


def enc_b(op, f3, rs1, rs2, off):
    _chk(off, 13, True, "branch offset")
    if off & 1:
        raise ValueError("branch offset must be even")
    o = off & 0x1FFF
    return (((o >> 12) & 1) << 31) | (((o >> 5) & 0x3F) << 25) | (rs2 << 20) | (rs1 << 15) | \
           (f3 << 12) | (((o >> 1) & 0xF) << 8) | (((o >> 11) & 1) << 7) | op


def enc_u(op, rd, imm20):
    _chk(imm20, 20, False, "U-immediate")
    return (imm20 << 12) | (rd << 7) | op


def enc_j(op, rd, off):
    _chk(off, 21, True, "jump offset")
    if off & 1:
        raise ValueError("jump offset must be even")
    o = off & 0x1FFFFF
    return (((o >> 20) & 1) << 31) | (((o >> 1) & 0x3FF) << 21) | (((o >> 11) & 1) << 20) | \
           (((o >> 12) & 0xFF) << 12) | (rd << 7) | op


def sext(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def decode(w):
    """Return a dict describing instruction word w (or {'name': None})."""
    op = w & 0x7F
    rd = (w >> 7) & 0x1F
    f3 = (w >> 12) & 7
    rs1 = (w >> 15) & 0x1F
    rs2 = (w >> 20) & 0x1F
    f7 = w >> 25
    d = {"rd": rd, "rs1": rs1, "rs2": rs2, "f3": f3, "f7": f7, "name": None, "imm": 0}
    imm_i = sext(w >> 20, 12)
    imm_s = sext(((w >> 25) << 5) | ((w >> 7) & 0x1F), 12)
    imm_b = sext((((w >> 31) & 1) << 12) | (((w >> 7) & 1) << 11) | (((w >> 25) & 0x3F) << 5) |
                 (((w >> 8) & 0xF) << 1), 13)
    imm_u = w & 0xFFFFF000
    imm_j = sext((((w >> 31) & 1) << 20) | (((w >> 12) & 0xFF) << 12) | (((w >> 20) & 1) << 11) |
                 (((w >> 21) & 0x3FF) << 1), 21)
    for k, v in FIXED.items():
        if w == v:
            d["name"] = k
            return d
    if op == 0b0001111 and f3 == 0:
        d["name"] = "fence"
        return d
    for name, (fmt, o, ff3, ff7) in INSTR.items():
        if o != op:
            continue
        if ff3 is not None and ff3 != f3:
            continue
        if fmt == "R" and ff7 != f7:
            continue
        if fmt == "SH" and ff7 != f7:
            continue
        d["name"], d["fmt"] = name, fmt
        if fmt in ("I", "L"):
            d["imm"] = imm_i
        elif fmt == "SH":
            d["imm"] = rs2
        elif fmt == "S":
            d["imm"] = imm_s
        elif fmt == "B":
            d["imm"] = imm_b
        elif fmt == "U":
            d["imm"] = imm_u
        elif fmt == "J":
            d["imm"] = imm_j
        elif fmt in ("CSR", "CSRI"):
            d["imm"] = w >> 20
        return d
    return d


def disasm(w, pc=0):
    d = decode(w)
    n = d["name"]
    if n is None:
        return f".word 0x{w:08x}"
    fmt = d.get("fmt")
    r = lambda i: ABI[i]
    if n in FIXED or n == "fence":
        return n
    if fmt == "R":
        return f"{n} {r(d['rd'])}, {r(d['rs1'])}, {r(d['rs2'])}"
    if fmt in ("I", "SH"):
        if n == "jalr":
            return f"jalr {r(d['rd'])}, {d['imm']}({r(d['rs1'])})"
        return f"{n} {r(d['rd'])}, {r(d['rs1'])}, {d['imm']}"
    if fmt == "L":
        return f"{n} {r(d['rd'])}, {d['imm']}({r(d['rs1'])})"
    if fmt == "S":
        return f"{n} {r(d['rs2'])}, {d['imm']}({r(d['rs1'])})"
    if fmt == "B":
        return f"{n} {r(d['rs1'])}, {r(d['rs2'])}, 0x{(pc + d['imm']) & 0xFFFFFFFF:x}"
    if fmt == "U":
        return f"{n} {r(d['rd'])}, 0x{d['imm'] >> 12:x}"
    if fmt == "J":
        return f"jal {r(d['rd'])}, 0x{(pc + d['imm']) & 0xFFFFFFFF:x}"
    if fmt in ("CSR", "CSRI"):
        c = CSR_NAMES.get(d["imm"], f"0x{d['imm']:03x}")
        src = r(d["rs1"]) if fmt == "CSR" else str(d["rs1"])
        return f"{n} {r(d['rd'])}, {c}, {src}"
    return n
