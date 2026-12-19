#!/usr/bin/env python3
"""cosim.py -- lock-step trace comparison of the Kite RTL against kiss.py.

For each seed: generate a random program (rvgen.py), assemble it (kasm.py),
run it on the golden ISS and on the RTL (Icarus, tb_soc), then diff the two
retirement traces line by line (pc, instruction, rd, value, traps).

usage: cosim.py --seeds 1-50 [--n 400] [--defines -DKITE_GATE_ALU] [--bp 0]
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from rvisa import disasm  # noqa: E402


def sh(cmd, **kw):
    return subprocess.run(cmd, shell=True, cwd=ROOT, capture_output=True, text=True, **kw)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", default="1-20")
    ap.add_argument("--n", type=int, default=400)
    ap.add_argument("--defines", default="")
    ap.add_argument("--out", default="build/cosim")
    a = ap.parse_args()
    lo, _, hi = a.seeds.partition("-")
    seeds = range(int(lo), int(hi or lo) + 1)
    os.makedirs(os.path.join(ROOT, a.out), exist_ok=True)
    vvp = f"{a.out}/tb_soc.vvp"
    r = sh(f"iverilog -g2012 {a.defines} -o {vvp} -f rtl/files.f sim/tb/tb_soc.v")
    if r.returncode:
        print(r.stderr)
        return 1
    fails, total_instr = 0, 0
    for s in seeds:
        base = f"{a.out}/seed{s}"
        sh(f"python3 tools/rvgen.py --seed {s} --n {a.n} -o {base}.S")
        r = sh(f"python3 tools/kasm.py {base}.S -o {base}.hex -l {base}.lst")
        if r.returncode:
            print(f"seed {s}: assembler error\n{r.stderr}")
            fails += 1
            continue
        sh(f"python3 tools/kiss.py {base}.hex --trace {base}.iss.trace --quiet --max 200000")
        sh(f"vvp -n {vvp} +firmware={base}.hex +trace={base}.rtl.trace +quiet +max_cycles=400000")
        iss = open(os.path.join(ROOT, f"{base}.iss.trace")).read().splitlines()
        rtl = open(os.path.join(ROOT, f"{base}.rtl.trace")).read().splitlines()
        traps = sum(1 for l in iss if l.startswith("TRAP"))
        total_instr += len(iss) - traps
        bad = None
        for i in range(max(len(iss), len(rtl))):
            x = iss[i] if i < len(iss) else "<end>"
            y = rtl[i] if i < len(rtl) else "<end>"
            if x != y:
                bad = (i, x, y)
                break
        if bad:
            fails += 1
            i, x, y = bad
            print(f"seed {s:4d}: MISMATCH at trace line {i}")
            for k in range(max(0, i - 4), i):
                print(f"           {iss[k]}")
            def dis(l):
                p = l.split()
                return disasm(int(p[1], 16), int(p[0], 16)) if len(p) == 4 else ""
            print(f"   ISS  -> {x}   {dis(x)}")
            print(f"   RTL  -> {y}   {dis(y)}")
        else:
            print(f"seed {s:4d}: OK  {len(iss) - traps:6d} instructions, {traps:3d} traps")
    print(f"co-simulation: {len(seeds) - fails}/{len(seeds)} seeds match, "
          f"{total_instr} instructions compared")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
