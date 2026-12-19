# Toolchain

## kasm: assembler (`tools/kasm.py`)

```bash
python3 tools/kasm.py prog.S -o prog.hex -l prog.lst -m prog.map [-b prog.bin] [--base 0x80000000]
```

* All RV32IM / Zicsr / privileged instructions; CSR names including the Kite custom ones.
* Pseudo-instructions: `li la mv not neg nop j jr ret call tail beqz bnez blez bgez bltz bgtz
  bgt ble bgtu bleu seqz snez sltz sgtz csrr csrw csrs csrc csrwi csrsi csrci rdcycle rdtime
  rdinstret` plus one-operand `jal`/`jalr`.
* Directives: `.org .align .balign .p2align .word .half .byte .ascii .asciz .string .space
  .zero .equ .set` (section directives are accepted and laid out linearly).
* Expressions with symbols, `.`, character literals, `%hi()`, `%lo()`; local labels `1:`, `1b`, `1f`.

## kiss: golden ISS (`tools/kiss.py`)

Architectural model of the SoC (CPU, privilege, protection windows, RAM, UART TX, CLINT
registers, SYSCON). `--trace` writes the retirement trace format the testbench also writes:

```
<pc> <inst> <rd> <value>
TRAP <mcause> <pc>
```

## Random co-simulation (`tools/rvgen.py`, `tools/cosim.py`)

```bash
python3 tools/cosim.py --seeds 1-150             # RTL vs ISS
python3 tools/cosim.py --seeds 1-20 --defines=-DKITE_GATE_ALU
```

## C flow

clang 18 + lld, `--target=riscv32 -march=rv32im_zicsr -mabi=ilp32 -mcmodel=medany
-mno-relax -ffreestanding -fno-builtin -nostdlib`. See `sw/Makefile`; `tools/mkimage.py`
places the user image at offset 0x10000 and `tools/elf2hex.py` writes the `$readmemh` image.

## Simulators

* `sim/tb/tb_soc.v` (Icarus): `+firmware= +trace= +vcd= +max_cycles= +uart_in= +quiet`.
* `sim/verilator/sim_main.cpp` (Verilator board): `+firmware=`, `--script file --prompt 'kite$ '`,
  `--interactive`, `--vcd file --vcd-start N --vcd-cycles N`, `--log file`, `--max-cycles N`.
  The UART is decoded and driven at bit level, exactly as a terminal on the pins would.
* `tools/make_waves.py`: runs `tests/isa/wave_demo.S` with a VCD dump and renders
  `docs/img/wave_pipeline.png` and `docs/img/wave_signals.png`.
