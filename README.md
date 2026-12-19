# Kite: a gate-to-OS computer

A complete computer built from the bottom up and verified at every layer:

```
 user programs   shell, benchmarks, IPC demo, isolation attacks        (U-mode, C)
 kernel          KiteOS: preemptive scheduler, 17 syscalls, drivers   (M-mode, C + asm)
 toolchain       kasm assembler, kiss golden ISS, random co-sim, clang/lld, Verilator board
 SoC             128 KiB RAM, UART, CLINT timer, interrupts            (Verilog)
 CPU             5-stage RV32IM_Zicsr pipeline, BTB, M/U modes, traps  (Verilog)
 gates           NAND/NOR/XOR/MUX cells -> Kogge-Stone adder -> ALU    (gate-level Verilog)
```

**Headline results** (all reproduced by the scripts in this repository):

| | |
|---|---|
| ISA compliance | official `riscv-tests` rv32ui + rv32um: **50 / 50 pass** (also with the gate-level ALU) |
| Golden-model co-simulation | **150 / 150** random programs, 168,133 instructions, 4,614 traps, 0 divergences |
| Gate-level ALU | 22,880 equivalence vectors, 0 mismatches; Kogge-Stone adder depth 12 vs ripple-carry 65 |
| Synthesis | 31,264 generic gates / 368,896 transistors (custom cell library) |
| **Gate-level netlist** | the synthesized netlist passes 35 / 35 programs and **boots KiteOS end to end** |
| FPGA (ECP5-85F, ULX3S) | 8,673 LUTs, 131 BRAMs, **timing met at 20 MHz (Fmax 24.7 MHz)**, bitstream generated |
| Performance | CPI 1.13 over a full OS session (1.38 without branch prediction) |
| Isolation | 5 / 5 attacks from user mode stopped by hardware + kernel, system keeps running |

The full write-up is the technical report: [`report/kite_gate_to_os_report.pdf`](report/kite_gate_to_os_report.pdf).

## What it looks like

```
$ make os
  _  ___ _        ___  ___
 | |/ (_) |_ ___ / _ \/ __|
 | ' <| |  _/ -_) (_) \__ \
 |_|\_\_|\__\___|\___/|___/   gate-to-OS stack

KiteOS 1.0 on Kite RV32IM -- 5-stage pipeline, BTB, M/U privilege
[boot] misa=0x40101100 (RV32IMU) hart 0
[boot] user image @ 0x80010000: 13 programs, 8 task slots x 4 KiB
kite$ fib 18
fib(18) = 2584   [108911 cycles, 100201 instructions, CPI 1.086]
kite$ attack
  [1] read kernel memory (0x80000100)
[kernel] pid 12 (attack) killed: load access fault at pc=0x80011824 (mtval=0x80000100)
...
attack: 5/5 attacks blocked, kernel still alive
```

Full session logs: [`results/kiteos_demo.log`](results/kiteos_demo.log) (RTL),
[`results/kiteos_demo_gate_netlist.log`](results/kiteos_demo_gate_netlist.log) (synthesized netlist).

![pipeline](docs/img/wave_pipeline.png)

## Quick start

Requirements (Ubuntu 24.04): `iverilog verilator yosys nextpnr-ecp5 graphviz clang lld llvm python3-matplotlib`,
optionally `pip install yowasp-nextpnr-ecp5` for `ecppack` and `pandoc` + Chrome for the PDF.

```bash
make test         # gate equivalence, riscv-tests (RTL + gate ALU), Kite tests, random co-simulation
make os           # build KiteOS and boot it on the Verilator virtual board (scripted demo)
make shell        # interactive shell (type commands, Ctrl-C to quit)
make synth        # Yosys: gates, transistor area, iCE40, ECP5
make os-netlist   # boot KiteOS on the synthesized gate-level netlist
make gatesim      # riscv-tests on the gate-level netlist (Icarus, 4-state)
make pnr          # ECP5 place & route + bitstream
make waves        # VCD + rendered waveform / pipeline figures
make report       # regenerate figures and the PDF report
```

## Repository map

| Path | Contents |
|---|---|
| `rtl/gates/` | cell library, ripple-carry + Kogge-Stone adders, barrel shifter, gate-level ALU |
| `rtl/core/` | Kite CPU: decode, ALU, regfile, mul/div, CSRs + traps, BTB, pipeline top |
| `rtl/soc/` | RAM, UART, CLINT, FIFO, SoC interconnect |
| `rtl/fpga/` | ULX3S (ECP5-85F) top level with PLL, pin constraints |
| `sim/` | Icarus testbench, Verilator virtual board (bit-level UART terminal), demo script |
| `tests/` | official riscv-tests + Kite environment, Kite privilege/interrupt/UART tests, unit tests |
| `tools/` | `kasm` assembler, `kiss` ISS, `rvgen` random generator, `cosim`, VCD + waveform tools |
| `sw/` | KiteOS kernel, user library and programs, linker scripts |
| `synth/` | Yosys / nextpnr scripts, `kite_cells.lib`, reports, netlist, bitstream |
| `docs/` | reference documentation and all figures |
| `results/` | logs of every regression and demo run |
| `report/` | technical report (Markdown source, HTML, PDF) |

Documentation: [architecture](docs/architecture.md) · [gate level](docs/gate_level.md) ·
[KiteOS](docs/kiteos.md) · [toolchain](docs/toolchain.md) · [verification](docs/verification.md) ·
[FPGA](docs/fpga.md)

Third-party: `tests/riscv-tests/` is from riscv-software-src/riscv-tests (BSD licence, see its
`LICENSE`); everything else was written for this project.
