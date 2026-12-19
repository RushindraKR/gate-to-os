# Gate level

## Cells (`rtl/gates/cells.v`)

INV, NAND2, NOR2, AND2, OR2, XOR2, XNOR2, AOI21, OAI21, MUX2 (four NAND2 + INV), full adder.
All are written with Verilog gate primitives only. `synth/kite_cells.lib` is the matching
Liberty library (area = transistor count) used to map the whole CPU onto the same gate set.

## Arithmetic (`rtl/gates/adders.v`, `rtl/gates/gate_alu.v`)

* `rca32`: 32 full adders.
* `ks_adder32`: Kogge-Stone parallel prefix. Node `i` at level `l` combines with node
  `i - 2^l`; the carry-in is node -1 (index 0) with `g = cin`, `p = 0`. The carry-out needs
  one extra black cell because after five levels node 32 spans bits 0..31 only.
* `barrel_shr32`: five levels of MUX2; `fill` = 0 (logical) or a[31] (arithmetic).
* `gate_alu`: XOR-inverted B + carry-in for SUB/SLT/SLTU, `SLT = sum[31] ^ overflow`,
  `SLTU = ~cout`, left shift via bit reversal around the right shifter, one-hot AND-OR
  result select.

| Block | Cells | Transistors | Structural depth |
|---|---:|---:|---:|
| rca32 | 175 | 988 | 65 |
| ks_adder32 | 276 | 1,426 | 12 |
| kite_alu (behavioural) | 1,281 | 6,360 | 27 |
| gate_alu | 1,125 | 5,606 | 32 |

![adders](img/fig_adders.png)

## Whole-core synthesis (`synth/run_synth.sh`)

| Flow | Result |
|---|---|
| generic gates | 31,264 cells, 6,056 flip-flops, longest path 139 gates |
| kite_cells.lib | 48,035 cells, 368,896 transistors (NAND2 10,173, NOR2 8,776, AOI21 8,291, OAI21 6,463, INV 2,758, MUX2 2,393, XNOR2 1,962, XOR2 1,163, DFF 6,056) |

![area](img/fig_area.png)

## Gate-level netlist simulation

`synth/out/kite_core_netlist.v` replaces the RTL core when `KITE_GATE_NETLIST` is defined.

* `make gatesim`: Icarus with Yosys `simcells.v`, 35 programs, all pass with RTL-identical cycle counts.
* `make os-netlist`: Verilator, full KiteOS demo session (1.89 M cycles), output identical to RTL.
