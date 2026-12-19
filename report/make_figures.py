#!/usr/bin/env python3
"""make_figures.py -- build the report figures from the results/ and synth/out/
logs produced by the flows (nothing is typed in by hand)."""
import os
import re

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IMG = os.path.join(ROOT, "docs", "img")
os.makedirs(IMG, exist_ok=True)
plt.rcParams.update({"font.size": 9, "axes.spines.top": False, "axes.spines.right": False})
BLUE, ORANGE, GREEN, RED, GREY = "#3c6eb4", "#e69138", "#2e7d32", "#c62828", "#9e9e9e"


def read(p):
    return open(os.path.join(ROOT, p)).read()


# ---------------------------------------------------------------- memory map
fig, ax = plt.subplots(figsize=(7.2, 4.2))
regions = [
    ("Kernel: text, data, bss, 4 KiB trap stack", 0x80000000, 0x10000, "#ffe0b2", "M-mode only"),
    ("User image: shared code + rodata  (UX window)", 0x80010000, 0x8000, "#c8e6c9", "U: execute + read"),
    ("8 task slots x 4 KiB stacks  (UD window = 1 slot)", 0x80018000, 0x8000, "#b3e5fc", "U: read + write own slot"),
]
y = 0
for name, base, size, col, acc in regions:
    h = size / 0x1000
    ax.add_patch(plt.Rectangle((0, y), 1, h, facecolor=col, edgecolor="#555"))
    ax.text(0.5, y + h / 2, f"{name}\n{acc}", bbox=dict(facecolor=col, edgecolor="none"), ha="center", va="center", fontsize=8.5)
    ax.text(-0.03, y, f"0x{base:08X}", ha="right", va="center", fontsize=8, family="monospace")
    y += h
ax.text(-0.03, y, "0x80020000", ha="right", va="center", fontsize=8, family="monospace")
for i in range(1, 8):
    yy = 24 + i
    ax.plot([0.0, 1.0], [yy, yy], color="#555", lw=0.4, ls=":")
ax.text(1.04, 2, "MMIO (outside RAM):\n0x0200_0000 CLINT\n0x1000_0000 UART\n0x1000_1000 SYSCON\nanything else -> access fault",
        fontsize=8, va="bottom", family="monospace")
ax.set_xlim(-0.35, 1.7)
ax.set_ylim(0, y)
ax.axis("off")
ax.set_title("KiteOS physical memory map (128 KiB RAM) and U-mode permissions", fontsize=10)
plt.tight_layout()
plt.savefig(f"{IMG}/fig_memmap.png", dpi=200)
plt.close()


# ---------------------------------------------------------------- BTB study
def bench(path):
    txt = read(path)
    blk = txt[txt.index("kite$ bench"):]
    rows = {}
    for line in blk.splitlines():
        p = line.split()
        if len(p) < 5 or p[0] not in ("alu", "loop", "branch", "mem", "mul", "div", "call"):
            continue
        if p[0] in rows:
            break
        rows[p[0]] = dict(cyc=int(p[1]), ins=int(p[2]), cpi=float(p[3]), mis=int(p[4]))
    return rows


on, off = bench("results/kiteos_demo.log"), bench("results/kiteos_demo_nobp.log")
names = list(on)
fig, ax = plt.subplots(figsize=(7.2, 3.2))
xs = range(len(names))
ax.bar([x - 0.2 for x in xs], [off[n]["cpi"] for n in names], 0.4, color=GREY, label="static not-taken")
ax.bar([x + 0.2 for x in xs], [on[n]["cpi"] for n in names], 0.4, color=BLUE, label="BTB + 2-bit counters")
for x, n in zip(xs, names):
    ax.text(x + 0.2, on[n]["cpi"] + 0.05, f"{on[n]['cpi']:.2f}", ha="center", fontsize=7)
    ax.text(x - 0.2, off[n]["cpi"] + 0.05, f"{off[n]['cpi']:.2f}", ha="center", fontsize=7, color="#555")
ax.set_xticks(list(xs))
ax.set_xticklabels(names)
ax.set_ylabel("cycles per instruction")
ax.set_title("bench (running as a KiteOS user task): CPI with and without the branch predictor", fontsize=10)
ax.legend(frameon=False)
plt.tight_layout()
plt.savefig(f"{IMG}/fig_cpi_btb.png", dpi=200)
plt.close()

# ---------------------------------------------------------------- area breakdown
hier = read("synth/out/core_hier_stat.txt")
mods = {}
for m in re.finditer(r"=== (\S+) ===.*?Number of cells:\s+(\d+)", hier, re.S):
    name = m.group(1)
    name = "kite_bpu" if "kite_bpu" in name else name
    if name != "design":
        mods[name] = int(m.group(2))
label = {"kite_bpu": "branch predictor\n(64-entry BTB)", "kite_muldiv": "mul / div", "kite_regfile": "register file",
         "kite_csr": "CSRs + counters", "kite_core": "pipeline glue\n+ forwarding", "kite_alu": "ALU", "kite_decode": "decoder"}
items = sorted(mods.items(), key=lambda kv: -kv[1])
fig, ax = plt.subplots(figsize=(7.2, 3.0))
ax.barh([label.get(k, k) for k, _ in items][::-1], [v for _, v in items][::-1], color=BLUE)
for i, (k, v) in enumerate(items[::-1]):
    ax.text(v + 150, i, f"{v:,}", va="center", fontsize=8)
ax.set_xlabel("generic gates + flip-flops after Yosys synthesis (hierarchical)")
ax.set_title(f"Where the {sum(mods.values()):,} gates of the Kite core go", fontsize=10)
plt.tight_layout()
plt.savefig(f"{IMG}/fig_area.png", dpi=200)
plt.close()

# ---------------------------------------------------------------- adder / ALU study
pts = {}
for top in ["rca32", "ks_adder32", "kite_alu", "gate_alu"]:
    st = read(f"synth/out/study_{top}_stat.txt")
    lt = read(f"synth/out/study_{top}_ltp.txt")
    area = float(re.search(r"Chip area.*?:\s*([\d.]+)", st).group(1))
    depth = int(re.search(r"length=(\d+)", lt).group(1))
    pts[top] = (area, depth)
fig, ax = plt.subplots(figsize=(6.0, 3.2))
lab = {"rca32": "ripple-carry adder", "ks_adder32": "Kogge-Stone adder", "kite_alu": "ALU (behavioural RTL)",
       "gate_alu": "ALU (hand-built gates)"}
col = {"rca32": GREY, "ks_adder32": BLUE, "kite_alu": ORANGE, "gate_alu": GREEN}
for k, (a, d) in pts.items():
    ax.scatter(a, d, s=60, color=col[k])
    off = (8, -22) if k == "kite_alu" else (8, 4)
    ax.annotate(f"{lab[k]}\n{int(a)} T, depth {d}", (a, d), textcoords="offset points", xytext=off, fontsize=7.5)
ax.set_xlabel("area (transistors, kite_cells.lib)")
ax.set_ylabel("logic depth (gate levels)")
ax.set_xlim(0, max(a for a, _ in pts.values()) * 1.45)
ax.set_ylim(0, max(d for _, d in pts.values()) * 1.25)
ax.set_title("Gate-level design space: 32-bit adders and ALUs", fontsize=10)
plt.tight_layout()
plt.savefig(f"{IMG}/fig_adders.png", dpi=200)
plt.close()
print("figures written to docs/img/")
