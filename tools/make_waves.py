#!/usr/bin/env python3
"""make_waves.py -- simulate tests/isa/wave_demo.S with a VCD dump and render
   1. docs/img/wave_pipeline.png : classic pipeline diagram (stage x cycle)
   2. docs/img/wave_signals.png  : digital waveform of the key control signals
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import vcd  # noqa: E402
from rvisa import disasm  # noqa: E402

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.patches import Rectangle  # noqa: E402

B = os.path.join(ROOT, "build", "waves")
os.makedirs(B, exist_ok=True)
IMG = os.path.join(ROOT, "docs", "img")
os.makedirs(IMG, exist_ok=True)


def run(cmd):
    subprocess.run(cmd, shell=True, check=True, cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


run(f"python3 tools/kasm.py tests/isa/wave_demo.S -o {B}/wave_demo.hex -l {B}/wave_demo.lst")
run(f"iverilog -g2012 -o {B}/tb.vvp -f rtl/files.f sim/tb/tb_soc.v")
run(f"vvp -n {B}/tb.vvp +firmware={B}/wave_demo.hex +vcd={B}/wave_demo.vcd +max_cycles=3000")

mem = {}
for l in open(f"{B}/wave_demo.hex"):
    mem[0x80000000 + 4 * len(mem)] = int(l, 16)

P = "dut.u_cpu."
sigs = ["tb_soc.clk", "tb_soc.rst",
        P + "pc_f", P + "d_valid", P + "d_pc", P + "e_valid", P + "e_pc", P + "m_valid", P + "m_pc",
        P + "w_valid", P + "w_pc", P + "stall_id", P + "stall_ex", P + "ex_redirect", P + "mem_flush",
        P + "trap_take", P + "mret_take", P + "bp_taken", P + "wb_we", P + "wb_value", "tb_soc.uart_tx"]
d = vcd.load(f"{B}/wave_demo.vcd", sigs)
clk = d["tb_soc.clk"]
rises = [t for (t, v) in clk if v == "1"]
rst = d["tb_soc.rst"]
t_rst = next(t for (t, v) in rst if v == "0")
rises = [t for t in rises if t > t_rst]


def sample(name, t):
    return vcd.value_at(d[name], t - 1)          # value just before the edge


def mnem(pc):
    if pc is None:
        return ""
    w = mem.get(pc)
    if w is None:
        return f"{pc:08x}"
    s = disasm(w, pc)
    return s.split()[0]


# ------------------------------------------------------------ pipeline chart
N = 76
cycles = rises[1:N + 1]
stages = [("IF", None, "pc_f"), ("ID", "d_valid", "d_pc"), ("EX", "e_valid", "e_pc"),
          ("MEM", "m_valid", "m_pc"), ("WB", "w_valid", "w_pc")]
fig, ax = plt.subplots(figsize=(22, 5.2))
colors = {}
palette = ["#cfe2f3", "#d9ead3", "#fff2cc", "#f4cccc", "#d9d2e9", "#fce5cd", "#d0e0e3", "#ead1dc"]
for ci, t in enumerate(cycles):
    for si, (sn, vld, pcn) in enumerate(stages):
        pc = vcd.to_int(sample(P + pcn, t))
        valid = True if vld is None else sample(P + vld, t) == "1"
        y = len(stages) - 1 - si
        if valid and pc is not None:
            if pc not in colors:
                colors[pc] = palette[len(colors) % len(palette)]
            ax.add_patch(Rectangle((ci, y), 1, 1, facecolor=colors[pc], edgecolor="#888", lw=0.4))
            ax.text(ci + 0.5, y + 0.5, mnem(pc), ha="center", va="center",
                    fontsize=5.5, family="monospace", rotation=90)
        else:
            ax.add_patch(Rectangle((ci, y), 1, 1, facecolor="#f3f3f3", edgecolor="#ccc", lw=0.4))
            ax.text(ci + 0.5, y + 0.5, "-", ha="center", va="center", fontsize=5, color="#aaa")
    marks = []
    if sample(P + "stall_id", t) == "1":
        marks.append(("load-use", "#e69138"))
    if sample(P + "stall_ex", t) == "1":
        marks.append(("div", "#a64d79"))
    if sample(P + "ex_redirect", t) == "1":
        marks.append(("mispred", "#cc0000"))
    if sample(P + "trap_take", t) == "1":
        marks.append(("TRAP", "#0b5394"))
    if sample(P + "mret_take", t) == "1":
        marks.append(("MRET", "#38761d"))
    for k, (m, c) in enumerate(marks):
        ax.text(ci + 0.5, 5.1 + 1.0 * k, m, ha="center", va="bottom", fontsize=5.5, color=c, rotation=90,
                fontweight="bold")
ax.set_xlim(0, N)
ax.set_ylim(0, 7.4)
ax.set_yticks([4.5, 3.5, 2.5, 1.5, 0.5])
ax.set_yticklabels([s[0] for s in stages])
ax.set_xticks([i + 0.5 for i in range(0, N, 2)])
ax.set_xticklabels([str(i) for i in range(0, N, 2)], fontsize=7)
ax.set_xlabel("clock cycle after reset (from RTL simulation, tests/isa/wave_demo.S)")
ax.set_title("Kite 5-stage pipeline occupancy -- stalls, forwarding, branch mispredict, divide, precise trap", fontsize=10)
for s in ax.spines.values():
    s.set_visible(False)
plt.tight_layout()
plt.savefig(f"{IMG}/wave_pipeline.png", dpi=200)
plt.close()

# ------------------------------------------------------------ waveform
show = [("clk", "tb_soc.clk", 1), ("pc (IF)", P + "pc_f", 32), ("bp_taken", P + "bp_taken", 1),
        ("stall_id", P + "stall_id", 1), ("stall_ex", P + "stall_ex", 1),
        ("ex_redirect", P + "ex_redirect", 1), ("trap_take", P + "trap_take", 1),
        ("mret_take", P + "mret_take", 1), ("mem_flush", P + "mem_flush", 1),
        ("rf write", P + "wb_we", 1), ("rf data", P + "wb_value", 32), ("uart_tx", "tb_soc.uart_tx", 1)]
t0, t1 = cycles[0] - 5000, cycles[N - 1] + 5000
fig, ax = plt.subplots(figsize=(22, 6))
for row, (label, name, width) in enumerate(show):
    y = len(show) - 1 - row
    ch = [(t, v) for (t, v) in d[name] if t <= t1]
    pts = []
    last = vcd.value_at(d[name], t0)
    seg = [(t0, last)] + [(t, v) for (t, v) in ch if t > t0]
    seg.append((t1, None))
    for i in range(len(seg) - 1):
        ta, va = seg[i]
        tb = seg[i + 1][0]
        if width == 1:
            lvl = 1 if va == "1" else 0
            col = "#1155cc" if label != "clk" else "#666"
            ax.plot([ta, tb], [y + 0.15 + 0.6 * lvl] * 2, color=col, lw=0.9)
            if i + 1 < len(seg) - 1:
                nv = 1 if seg[i + 1][1] == "1" else 0
                ax.plot([tb, tb], [y + 0.15 + 0.6 * lvl, y + 0.15 + 0.6 * nv], color=col, lw=0.9)
        else:
            ax.add_patch(Rectangle((ta, y + 0.15), tb - ta, 0.6, facecolor="#e8f0fe", edgecolor="#1155cc", lw=0.6))
            iv = vcd.to_int(va)
            if tb - ta > 18000 and iv is not None:
                ax.text((ta + tb) / 2, y + 0.45, f"{iv & 0xFFFF:04x}" if label == "pc (IF)" else f"{iv:x}",
                        ha="center", va="center", fontsize=4.5, family="monospace")
    ax.text(t0 - 2000, y + 0.45, label, ha="right", va="center", fontsize=8, family="monospace")
ax.set_xlim(t0 - 60000, t1)
ax.set_ylim(-0.2, len(show))
ax.set_yticks([])
ax.set_xlabel("simulation time (ps), 100 MHz clock -- pc shown as low 16 bits")
ax.set_title("Key control signals of the Kite core (Icarus Verilog VCD of tests/isa/wave_demo.S)", fontsize=10)
for s in ["top", "right", "left"]:
    ax.spines[s].set_visible(False)
plt.tight_layout()
plt.savefig(f"{IMG}/wave_signals.png", dpi=200)
plt.close()
print("wrote docs/img/wave_pipeline.png and docs/img/wave_signals.png; VCD in build/waves/wave_demo.vcd")
