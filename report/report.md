---
title: "Kite: A Gate-to-Operating-System Computer"
subtitle: "Designing, verifying and booting a RISC-V computer from logic gates up to a preemptive multitasking OS"
author: "Technical report -- gate-to-OS hardware/software co-design project"
date: "December 2026"
---

# Abstract

This report describes **Kite**, a complete computer built in one vertical slice:
logic gates, a pipelined RISC-V processor, a system-on-chip, a toolchain, an operating
system kernel and user programs. The processor is a 5-stage in-order RV32IM_Zicsr core
with full forwarding, a 64-entry branch target buffer, an iterative divider, machine and
user privilege modes, precise exceptions, three interrupt sources and a custom
base-and-bounds protection unit. Its ALU exists twice: as behavioural RTL and as a
netlist of hand-instantiated NAND/NOR/XOR/MUX cells built around a Kogge-Stone adder.
On top runs **KiteOS**, a preemptive multitasking kernel (17 system calls, interrupt-driven
console, message-passing IPC) whose user programs execute in U-mode and are isolated by
the hardware.

Every claim in this report was produced by a simulation or tool run that is part of the
repository. The core passes all 50 applicable official `riscv-tests` (rv32ui + rv32um),
matches a golden instruction-set simulator on 150 constrained-random programs (168,133
retired instructions including 4,614 traps), and runs KiteOS end-to-end on three
implementations: the RTL, the RTL with the gate-level ALU, and the **synthesized
gate-level netlist** of the whole core (31,000 gates). Synthesized for a Lattice ECP5-85F
FPGA with KiteOS preloaded in block RAM, the SoC closes timing at 20 MHz (Fmax 24.7 MHz)
using 8,673 LUTs.

# 1. Motivation and scope

Modern performance comes from hardware and software designed together: instruction sets
shaped by compilers, privilege hardware shaped by operating systems, accelerators shaped
by workloads. Learning only one side hides the interface where most of the interesting
decisions live. The goal of this project was therefore not to build the fastest CPU or
the most featureful OS, but to build **every layer**, make each layer real enough that
the next one can stand on it, and make the boundaries between layers explicit and
measurable.

| Layer | What was built | Where |
|---|---|---|
| Gates | cell library, full adder, ripple-carry and Kogge-Stone adders, barrel shifter, gate-level ALU | `rtl/gates/` |
| Micro-architecture | 5-stage RV32IM_Zicsr pipeline, BTB, forwarding, hazards, divider, CSRs, traps, protection | `rtl/core/` |
| System | RAM, UART with FIFOs, CLINT timer, interrupts, SYSCON, FPGA top level | `rtl/soc/`, `rtl/fpga/` |
| Implementation | Yosys synthesis (generic gates, custom cell library, iCE40, ECP5), nextpnr place and route | `synth/` |
| Toolchain | `kasm` assembler, `kiss` golden ISS, `rvgen` random tests, `cosim` checker, clang/lld C flow, Verilator board | `tools/`, `sim/` |
| Kernel | KiteOS: boot, trap entry, scheduler, syscalls, drivers, isolation | `sw/kernel/` |
| User space | libc subset, shell, benchmarks, IPC demo, isolation attacks | `sw/user/`, `sw/lib/` |

![The Kite stack, bottom to top.](../docs/img/stack.png){width=92%}

# 2. Gate level

## 2.1 Cell library

`rtl/gates/cells.v` defines eleven cells (INV, NAND2, NOR2, AND2, OR2, XOR2, XNOR2,
AOI21, OAI21, MUX2, full adder) using only Verilog gate primitives. The 2:1 multiplexer is
the textbook four-NAND structure; the full adder is two half adders and an OR. A matching
Liberty file, `synth/kite_cells.lib`, gives each cell an area equal to its static-CMOS
transistor count, so the synthesis flow can report the whole CPU in transistors.

## 2.2 Adders and the gate-level ALU

Two 32-bit adders are built exclusively from these cells:

* **Ripple-carry** (`rca32`): 32 chained full adders. Small, but the carry walks through
  every bit.
* **Kogge-Stone** (`ks_adder32`): generate/propagate pre-processing, five parallel-prefix
  levels of "black cells" `(G,P) o (G',P') = (G + P*G', P*P')`, and an XOR post-processing
  stage. The carry-in is folded in as an extra prefix node at position -1, so every node is
  identical and the carry-out simply needs one more black cell. (An early draft omitted
  that cell; it was caught in review, and the corner-case test now covers it.)

`gate_alu.v` builds the full RV32I ALU around the Kogge-Stone adder: subtraction by
XOR-inverting B with carry-in 1; `SLT` as `N xor V` and `SLTU` as `not carry` from the same
subtraction; a five-level logarithmic barrel shifter of MUX2 cells, with left shifts done by
bit-reversing into the right shifter and back; 32-wide AND/OR/XOR gate arrays; and an
AND-OR one-hot result selector. Only the 4-bit opcode decode (ten product terms) is
behavioural. Defining `KITE_GATE_ALU` swaps it into the CPU.

![Area against logic depth for the gate-level building blocks (Yosys, structural depth before ABC re-synthesis).](../docs/img/fig_adders.png){width=70%}

| Block | Cells | Area (transistors) | Logic depth (gates) |
|---|---:|---:|---:|
| Ripple-carry adder | 175 | 988 | 65 |
| Kogge-Stone adder | 276 | 1,426 | 12 |
| ALU, behavioural RTL | 1,281 | 6,360 | 27 |
| ALU, hand-built gates | 1,125 | 5,606 | 32 |

The Kogge-Stone adder is 5.4x shallower than ripple-carry for 1.44x the area: the classic
parallel-prefix trade-off, measured rather than quoted. The hand-built ALU is 12% smaller
than what Yosys produces from the behavioural description but 5 levels deeper; the
likely cause is the AND-OR one-hot result selector, which adds three levels after the
adder, where Yosys builds a flatter multiplexer.

**Equivalence.** `tests/unit/tb_gate_alu.v` drives all three adders and both ALUs with
every combination of 12 corner operands (0, 1, -1, INT_MIN, INT_MAX, 31, 32, alternating
patterns ...) for all ten operations plus 20,000 random vectors biased towards equal and
complementary operands (the full-carry-propagate case): **22,880 vectors, 0 mismatches**.
The gate-level ALU then also passes all 50 riscv-tests inside the CPU and boots KiteOS.

# 3. The Kite processor

## 3.1 Instruction set and programmer's model

Kite implements **RV32I + M + Zicsr**, privilege modes **M and U**, `MRET`, `ECALL`,
`EBREAK`, `WFI` (as a no-op) and `FENCE.I`. `misa` reads `0x40101100` (RV32IMU).

| CSR | Address | Notes |
|---|---|---|
| `mstatus` | 0x300 | MIE, MPIE, MPP (WARL: U or M) |
| `misa`, `mhartid`, `mvendorid`... | 0x301, 0xF11-F14 | read-only identification |
| `mie`, `mip` | 0x304, 0x344 | MSI (3), MTI (7), MEI (11) |
| `mtvec` | 0x305 | direct or vectored (interrupts at base + 4 x cause) |
| `mscratch`, `mepc`, `mcause`, `mtval` | 0x340-0x343 | precise trap state |
| `mcycle[h]`, `minstret[h]` | 0xB00/0xB80, 0xB02/0xB82 | 64-bit, writable |
| `mhpmcounter3/4/5` | 0xB03-0xB05 | mispredicts, load-use stalls, divider stalls |
| `cycle`, `time`, `instret` (+h) | 0xC00-0xC82 | user-readable shadows |
| `uxbase`, `uxlimit` | 0x7C0, 0x7C1 | **custom**: U-mode code window |
| `udbase`, `udlimit` | 0x7C2, 0x7C3 | **custom**: U-mode data window |

The two custom windows are the hardware half of a hardware/software co-design decision
(Section 3.5). Accessing a CSR above the current privilege, writing a read-only CSR or
naming a non-existent CSR raises an illegal-instruction exception.

## 3.2 Pipeline

![Kite micro-architecture: datapath, forwarding paths (green), redirects (red) and the hazard unit.](../docs/img/pipeline.png){width=100%}

| Stage | Work |
|---|---|
| **IF** | PC register, BTB lookup, instruction RAM addressed with the *next* PC so the synchronous block RAM output lines up with the PC register (no fetch bubble); fetch-fault check |
| **ID** | decode, register read (write-through from WB), load-use / CSR-use hazard detection, decode-time exceptions |
| **EX** | forwarding muxes, ALU, 1-cycle multiplier, iterative divider, branch resolution and BTB training, misalignment and base-bounds checks |
| **MEM** | **commit point**: interrupts, all exceptions, CSR read/modify/write, `MRET`, data-bus request |
| **WB** | load byte/half extraction and sign extension, register write, retirement (`minstret`) |

**Forwarding and hazards.** Results forward MEM->EX and WB->EX. Loads and CSR reads
produce their value only in WB, so an instruction in ID that needs one of them while it
is in EX stalls for one cycle. Multiplication is single-cycle (it maps to DSP blocks);
division is a radix-2 restoring divider that holds EX for 33 cycles and is aborted by a
flush. Divide-by-zero and signed overflow follow the RISC-V specification.

**Branch prediction.** A direct-mapped 64-entry BTB with a 2-bit saturating counter per
entry is indexed with the fetch PC. JAL/JALR are always predicted taken on a hit. Branches
resolve in EX; a misprediction costs 2 cycles. With `BP_ENABLE=0` the core falls back to
static not-taken.

**Precise traps.** Exceptions are detected wherever their information exists (fetch fault
in IF; illegal/ECALL/EBREAK in ID; misaligned target, misaligned or out-of-window access in
EX; illegal CSR access and bus decode errors in MEM) and travel down the pipeline as tags.
They are only *acted on* in MEM, which is also where the data bus is driven and CSRs are
written. Because every older instruction has already reached WB and every younger one has
not yet had a side effect, flushing IF-EX and redirecting the PC yields a precise
architectural state. Interrupts are taken in MEM on the oldest valid instruction (which is
then re-executed after `MRET`). CSR writes, `MRET` and `FENCE.I` also flush and re-fetch,
so a change of privilege or protection window can never be seen by an instruction that was
fetched under the old one.

The figure below is rendered directly from the VCD of `tests/isa/wave_demo.S`: a load-use
bubble (cycle 9), a mispredicted loop branch that the BTB learns, the 33-cycle divide, the
ECALL trap and the handler's `MRET`.

![Pipeline occupancy per cycle, from RTL simulation.](../docs/img/wave_pipeline.png){width=100%}

![The same run as a waveform of the core's control signals.](../docs/img/wave_signals.png){width=100%}

## 3.3 SoC and memory map

![Kite SoC block diagram.](../docs/img/soc_block.png){width=78%}

| Range | Device |
|---|---|
| `0x0200_0000` | CLINT: `msip` (+0x0), `mtimecmp` (+0x4000), `mtime` (+0xBFF8) |
| `0x1000_0000` | UART: TXDATA, RXDATA (bit 31 = empty), STATUS, CTRL (RX IRQ enable), DIV |
| `0x1000_1000` | SYSCON: simulation exit code, LEDs, switches, RAM size |
| `0x8000_0000` | 128 KiB dual-port RAM (port A instruction fetch, port B data) |

The bus has a fixed one-cycle read latency; the address decoder raises a combinational
`dmem_fault` for unmapped addresses, which becomes a load/store access fault in MEM. The
UART is a genuine bit-serial 8N1 transmitter and receiver with 16-byte FIFOs; the RX FIFO
raises the machine external interrupt.

## 3.4 Interrupts

Three sources feed `mip`: MSI (CLINT `msip`), MTI (`mtime >= mtimecmp`) and MEI (UART RX
data available and enabled). In U-mode machine interrupts are always enabled; in M-mode
they are gated by `mstatus.MIE`. Priority is MEI > MSI > MTI. `tests/isa/irq_timer.S` runs a
checksum loop while timer and software interrupts arrive through a vectored `mtvec` and
checks that no instruction was lost or replayed; `uart_irq.S` receives "Kite!" over the RX
pin entirely through interrupts.

## 3.5 Co-design: the base-and-bounds protection unit

KiteOS needs to stop user programs from touching the kernel, the devices and each other.
A full RISC-V PMP or an MMU would dominate the design, so the hardware/software contract
was designed together:

* **Software side.** All user code lives in one shared, read-only image; every task gets
  exactly one private 4 KiB slot for its stack; user programs may not have writable
  globals (the user linker script asserts `.data` and `.bss` are empty).
* **Hardware side.** Two windows are therefore enough. In U-mode, fetches must fall in
  `[uxbase, uxlimit)`, stores in `[udbase, udlimit)`, and loads in either. Anything else is
  an instruction, load or store access fault with the address in `mtval`.

The checks are two 32-bit range comparisons per access in EX. The kernel reprograms the
data window on every context switch (two `csrw` instructions).

# 4. Implementation

## 4.1 Synthesis to gates

`synth/run_synth.sh` synthesizes the core (without RAM) with Yosys:

| Target | Result |
|---|---|
| Generic gates (AND/NAND/OR/NOR/XOR/XNOR/MUX/NOT + DFF) | **31,264 cells** (6,056 flip-flops), longest path 139 gates |
| `kite_cells.lib` (NAND2/NOR2/INV/AOI/OAI/XOR/MUX/DFF) | 48,035 cells, **368,896 transistors** |
| iCE40 (core only) | 5,202 LUT4, 1,637 DFF, 1,176 carry, 4 MAC16, 10 BRAM |
| ECP5-85F (full SoC + KiteOS in BRAM) | 8,673 LUT4, 1,841 FF, 131 DP16KD, 4 MULT18X18D |

![Gate count per module.](../docs/img/fig_area.png){width=78%}

The breakdown is instructive. The **BTB costs 36% of the core**: 64 entries of tag,
target and counter are 3,700 flip-flops when they cannot be placed in RAM (on the FPGA they
are). The multiplier (a 33x33 array) is the second largest block. An ASIC version would
move the BTB into an SRAM macro, or halve it; on the FPGA it is almost free.

## 4.2 Gate-level netlist simulation

The flattened generic-gate netlist (`synth/out/kite_core_netlist.v`, 2.2 MB of Verilog) is
dropped into the SoC in place of the RTL core (`KITE_GATE_NETLIST`) and simulated with the
Yosys cell models:

* `synth/run_gatesim.sh` (Icarus, 4-state): **35/35 programs pass**, the riscv-tests plus
  the privilege, timer-interrupt and hello programs, with cycle counts identical to RTL.
* `make os-netlist` (Verilator): **KiteOS boots on the netlist and completes the full
  scripted shell session**: 1.89 M cycles, 1.68 M instructions, every program output
  identical to the RTL run. This is the literal gate-to-OS claim: an operating system
  running on a sea of gates produced by a synthesis tool from this RTL.

## 4.3 FPGA place and route

`rtl/fpga/ulx3s_top.v` targets the ULX3S board (LFE5U-85F): 25 MHz oscillator -> PLL ->
20 MHz CPU clock, FTDI UART at 115,200 baud, LEDs, DIP switches and a reset button. KiteOS
is baked into the block RAM initial contents.

| | Value |
|---|---|
| Logic | 8,673 / 83,640 LUT4 (10%), 1,841 FF (2%) |
| Memory | 131 / 208 DP16KD (62%): the 128 KiB RAM |
| DSP | 4 MULT18X18D |
| Timing | **Fmax 24.7 MHz, constraint 20 MHz met** (nextpnr-ecp5, seed 1) |
| Bitstream | `synth/out/kite_ulx3s.bit` (2.2 MB, `ecppack`) |

Timing closure is a co-design story too. The first place-and-route reached 22.5 MHz. The
critical path ran from the data block RAM, through the 64-way BRAM output mux, the load
aligner, the WB->EX forward, the ALU, the address-misalignment check, `ex_redirect`, the
next-PC mux and into the *instruction* block RAM address. The redirect waited for the
exception check only to avoid redirecting faulting instructions, which is unnecessary
because the trap in MEM flushes such a redirect anyway. Removing that dependency (one line,
re-verified with the full regression) lifted Fmax to about 24 MHz across four placement
seeds; a PLL running the core at 20 MHz leaves 20% margin. The next step would be
registering the redirect (costing one extra cycle per mispredict).

# 5. Toolchain

| Tool | Purpose |
|---|---|
| `tools/kasm.py` | two-pass assembler: all RV32IM/Zicsr/privileged instructions, over 30 pseudo-instructions, GNU-style local labels (`1:`/`1b`/`1f`), `%hi/%lo`, directives; outputs hex, binary, listing and symbol map |
| `tools/kiss.py` | golden instruction-set simulator: architectural model of the whole SoC including privilege, traps and the protection windows |
| `tools/rvgen.py` | constrained-random program generator (dense RAW chains, load-use pairs, loops, JAL/JALR, mul/div edge operands, CSR read-modify-write, deliberately faulting instructions) |
| `tools/cosim.py` | runs a program on RTL and ISS and diffs the retirement traces |
| clang + lld | C flow for KiteOS (`-march=rv32im_zicsr -mabi=ilp32 -mcmodel=medany`) |
| `sim/verilator/sim_main.cpp` | the "virtual board": cycle-accurate SoC at 6-9 MHz simulated with a bit-level UART terminal (scripted or interactive) |
| `tools/make_waves.py`, `tools/vcd.py` | VCD reader and pipeline/waveform renderer |

The assembler and ISS share one instruction table (`tools/rvisa.py`), so encoding,
decoding and disassembly cannot drift apart.

# 6. KiteOS

## 6.1 Structure

KiteOS is 1,200 lines of C and assembly. The kernel runs in M-mode **only inside traps**:
non-reentrant, with interrupts masked, on a single 4 KiB kernel stack. Everything else,
including the idle loop and the shell, is a U-mode task.

![Physical memory map and user-mode permissions.](../docs/img/fig_memmap.png){width=78%}

The RAM image is built from two separately linked programs: the kernel at `0x8000_0000`
and the user image at `0x8001_0000`, which starts with a program table (`struct app_table`:
magic, entry trampoline, list of name/main/help). The kernel launches programs by name from
this table, like a minimal loader.

## 6.2 Traps and context switching

While a task runs, `mscratch` points at its saved-register frame. `trap_entry` swaps `sp`
with `mscratch`, saves all 31 registers and `mepc` into the frame, switches to the kernel
stack and calls `trap_handler(frame)`, which returns the frame to resume. Returning a
*different* task's frame is the context switch; the kernel then writes the new task's data
window into `udbase/udlimit` and `mret`s into it.

| mcause | Handling |
|---|---|
| MTI | re-arm `mtimecmp` (+20,000 cycles = 1 ms at 20 MHz), wake sleepers, preempt |
| MEI | drain the UART FIFO into a 256-byte ring, complete a blocked `read()` |
| MSI | clear `msip`, reschedule |
| ECALL from U | `pc += 4`, dispatch system call |
| any fault from U | print cause/pc/mtval, kill the task, wake its parent, keep running |
| any trap from M | kernel panic |

## 6.3 Scheduling and system calls

Tasks move between READY, RUNNING, SLEEPING and BLOCKED (on the console, a child or a
channel); the scheduler is round-robin over 8 slots with the idle task as the fallback.

![Task states.](../docs/img/tasks.png){width=82%}

| # | Call | # | Call |
|---|---|---|---|
| 0 | `exit(code)` | 9 | `kill(pid)` |
| 1 | `write(fd, buf, n)` | 10 | `ps(entries, max)` |
| 2 | `read(fd, buf, n)` (blocking, IRQ-driven) | 11 | `send(chan, word)` |
| 3 | `yield()` | 12 | `recv(chan)` (blocking) |
| 4 | `sleep(ticks)` | 13 | `sysinfo(buf)` |
| 5 | `getpid()` | 14 | `apps()` |
| 6 | `uptime()` | 15 | `halt(code)` |
| 7 | `spawn(name, arg, flags)` (optionally wait) | 16 | `perf(buf)` (hardware counters) |
| 8 | `wait(pid)` | | |

Every pointer argument is validated against the caller's windows before the kernel
touches it, so the software check mirrors the hardware one. `spawn(..., SPAWN_WAIT)`
blocks the parent in the same system call, which avoids the classic race where a child
exits before its parent calls `wait()`.

## 6.4 User programs

| Program | Demonstrates |
|---|---|
| `sh` | line editing, builtins (`ps`, `apps`, `kill`, `perf`, `uptime`, `halt`), foreground and `&` background jobs |
| `hello`, `primes`, `fib`, `matmul` | user-mode computation and cycle-accurate timing with `rdcycle` / `rdinstret` |
| `bench` | seven micro-kernels, each isolating one pipeline mechanism, reporting CPI and the hardware counters |
| `spinner`, `hog` | sleeping background task plus a CPU hog: preemption keeps both progressing |
| `prodcons` / `consumer` | two tasks exchanging 20 values over a kernel channel |
| `attack` | five isolation attacks, each in its own child task |
| `sysinfo` | kernel statistics |

# 7. Verification

![Verification flow: the same programs run on four models of the machine.](../docs/img/verif.png){width=95%}

| Campaign | Model(s) | Result |
|---|---|---|
| Gate-level adder/ALU equivalence | gates vs behavioural | 22,880 vectors, 0 mismatches |
| Official riscv-tests rv32ui + rv32um | RTL | **50 / 50 pass** (`ma_data` skipped: needs misaligned-access emulation) |
| Same, with gate-level ALU | RTL + gate ALU | 50 / 50 pass |
| Kite tests (privilege, protection, timer + software IRQ, UART IRQ, hello, pipeline demo) | RTL; ISS cross-check | 5 / 5 pass |
| Constrained-random co-simulation | RTL vs golden ISS | **150 / 150 seeds, 168,133 instructions, 4,614 traps, 0 divergences** |
| Same, with gate-level ALU | RTL + gate ALU vs ISS | 20 / 20 seeds |
| Gate-level netlist | synthesized netlist | 35 / 35 programs; KiteOS full session |
| KiteOS scripted session | RTL, gate-ALU RTL, netlist, no-BTB RTL | identical program output |
| Fault injection (sanity check of the harness) | RTL with a planted ALU bug | detected (rv32ui-sub fails on test 3) |

**Defects found during development** (each fixed and covered by a regression):

1. *Kogge-Stone carry-out ignored the carry-in*: caught in design review; the
   equivalence test's `cin = 1`, all-propagate corner cases now cover it.
2. *`minstret` read one short*: a CSR read in MEM would miss the instruction retiring in
   WB in the same cycle. Spotted while adding `csrr instret` to the random generator and
   fixed by bypassing the retiring instruction into the read value; co-simulation now
   checks it on every seed.
3. *Trace ordering*: when a trap is taken in MEM, the older instruction in WB must be
   logged first. Found by the first co-simulation run (a checker bug, not a CPU bug).
4. *X-propagation from an empty UART FIFO*: the RX register returned the uninitialised
   FIFO slot when empty, so `bltz` on it was X in 4-state simulation and the interrupt
   handler looped. Verilator (2-state) hid it; Icarus exposed it. Fixed by returning 0 data
   with the empty flag.
5. *Timing*: the branch redirect depended on the address-exception check (Section 4.3).

# 8. Results

## 8.1 The OS booting

Abridged from `results/kiteos_demo.log` (Verilator, scripted input typed into the UART RX
pin bit by bit):

```text
KiteOS 1.0 on Kite RV32IM -- 5-stage pipeline, BTB, M/U privilege
[boot] misa=0x40101100 (RV32IMU) hart 0
[boot] RAM 128 KiB @ 0x80000000, kernel image 0x80000000-0x80004a50
[boot] user image @ 0x80010000: 13 programs, 8 task slots x 4 KiB
[boot] timer tick 20000 cycles, UART RX interrupt on; starting sh (pid 1)

kite$ spinner 3 &
[3] spinner started in background
kite$ ps
  PID  PPID  STATE    WAIT   SLOT  TICKS  SCHED  NAME
    0     0  ready    -        -1      1      4  idle
    1     0  run      -         0      4      7  sh
    3     1  sleep    timer     1      0      1  spinner
kite$ prodcons 20
[producer pid 9] started consumer pid 10, sending 1..20 over channel 0
[consumer pid 10] received 20 values, sum = 210
[producer] consumer reported 210 (expected 210) -> OK
kite$ attack
  [1] read kernel memory (0x80000100)
[kernel] pid 12 (attack) killed: load access fault at pc=0x80011824 (mtval=0x80000100)
  [3] write the machine trap vector CSR (mtvec)
[kernel] pid 14 (attack) killed: illegal instruction at pc=0x80011818 (mtval=0x30501073)
  [4] jump into kernel code
[kernel] pid 15 (attack) killed: instruction access fault at pc=0x80000000
attack: 5/5 attacks blocked, kernel still alive
```

## 8.2 Performance

`bench` runs as an ordinary user task, so its numbers include timer interrupts and the
cost of its own `perf()` system calls.

| Kernel | Mechanism | CPI (BTB) | CPI (static) | Mispredicts (BTB / static) |
|---|---|---:|---:|---:|
| alu | dependent chain, forwarding | 1.01 | 1.28 | 7 / 436 |
| loop | counted loop | 1.02 | 1.47 | 5 / 414 |
| branch | LFSR-driven branches | 1.09 | 1.19 | 204 / 417 |
| mem | pointer chasing | 1.01 | 1.33 | 9 / 477 |
| mul | multiply | 1.01 | 1.32 | 5 / 436 |
| div | divide | 4.68 | 4.92 | 6 / 115 |
| call | recursion (jal/jalr) | 1.09 | 1.23 | 404 / 1055 |
| **all** | | **1.19** | **1.41** | |

![CPI per micro-kernel with and without the branch predictor.](../docs/img/fig_cpi_btb.png){width=85%}

The forwarding network does its job: dependent ALU chains, multiplies and even
pointer-chasing loads run at CPI 1.01 once loop branches are predicted. The low load-use
count suggests the compiler fills most load-use slots with independent instructions. The predictor removes 98%
of loop mispredicts; the remaining cost is concentrated in genuinely random branches and
in returns, which a return-address stack would fix. Division is the only mechanism whose
cost is architectural (33 cycles). Across the whole OS demo session the machine averages
**CPI 1.126** with the BTB and **1.379** without.

| Program | Cycles | Instructions | CPI |
|---|---:|---:|---:|
| `fib 18` (recursive) | 108,911 | 100,201 | 1.086 |
| `matmul` 12x12 | 5,907 | 5,877 | 1.005 |
| `primes 3000` | 68,246 | n/a | n/a |
| full demo session (boot -> halt) | 1,890,153 | 1,678,844 | 1.126 |

At the FPGA's 20 MHz, the complete demo session (boot, 15 shell commands, 17 tasks
created, 77 context switches) takes 95 ms.

# 9. Limitations and future work

* **No virtual memory.** Base-and-bounds gives isolation but not relocation; all tasks
  share one address space and user programs cannot have writable globals. An Sv32 MMU with
  a small TLB is the natural next layer, and the trap and CSR infrastructure is ready for it.
* **No caches.** All memory is single-cycle on-chip RAM. An external SDRAM would need an
  instruction and a data cache plus a stall path in MEM (today MEM never stalls).
* **Frequency.** 24.7 MHz Fmax is limited by a single-cycle path through two block RAMs.
  Registering the redirect or the load data would trade one cycle of penalty for an
  estimated 1.5-2x clock.
* **Prediction.** A return-address stack would remove most of the remaining mispredicts in
  `call`.
* **Silicon.** The same netlist could be taken through OpenLane/SKY130 for a GDSII layout;
  the BTB would then need to shrink or move to SRAM (Section 4.1).
* **Hardware bring-up.** The flow produces a complete bitstream
  (`synth/out/kite_ulx3s.bit`, packed with `ecppack`), but it has not yet been loaded onto
  a physical ULX3S board, so on-board operation is untested.

# 10. Reproducing everything

```bash
make test        # gate equivalence, riscv-tests (x2), Kite tests, 100-seed co-simulation
make sw          # build KiteOS (clang + lld)
make os          # boot KiteOS on the Verilator board and run the demo script
make os-gate     # ... with the gate-level ALU
make synth       # Yosys: gates, transistor area, iCE40, ECP5
make os-netlist  # boot KiteOS on the synthesized gate-level netlist
make gatesim     # riscv-tests on the netlist (Icarus)
make pnr         # nextpnr-ecp5 place and route, Fmax
make waves       # waveform + pipeline figures
make shell       # interactive KiteOS shell
```

Tools used: Icarus Verilog 12.0, Verilator 5.020, Yosys 0.33, nextpnr-ecp5 0.6, clang/lld
18, Python 3 with matplotlib. All logs referenced in this report are in `results/`, and
synthesis and place-and-route reports are in `synth/out/`.
