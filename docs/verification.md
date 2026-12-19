# Verification

![flow](img/verif.png)

| Campaign | Command | Log | Result |
|---|---|---|---|
| Gate-level adder / ALU equivalence | `make test-unit` | `results/unit_gate_alu.log` | 22,880 vectors, 0 errors |
| riscv-tests rv32ui + rv32um, RTL | `make test-riscv` | `results/riscv_tests.log` | 50 / 50 |
| riscv-tests, gate-level ALU | `make test-riscv` | `results/riscv_tests_gate_alu.log` | 50 / 50 |
| Kite tests (hello, priv_umode, irq_timer, uart_irq, wave_demo) | `make test-priv` | `results/kite_tests.log` | 5 / 5 (+ ISS cross-check of 2) |
| Random co-simulation RTL vs ISS | `make cosim` | `results/cosim.log` | 150 / 150 seeds, 168,133 instructions |
| Random co-simulation, gate-level ALU | `make cosim` | `results/cosim_gate_alu.log` | 20 / 20 seeds |
| Gate-level netlist (Icarus, 4-state) | `make gatesim` | `results/gatesim.log` | 35 / 35 |
| KiteOS on RTL / gate ALU / netlist / no BTB | `make os os-gate os-netlist os-nobp` | `results/kiteos_demo*.log` | all complete, identical output |

## What each test proves

* **riscv-tests** (`tests/riscv-tests/`, environment in `tests/riscv-tests/env/riscv_test.h`):
  instruction semantics, including forwarding corner cases (the `*_src*_bypass` and
  `*_dest_bypass` cases), every load/store width and offset, `FENCE.I` self-modifying code,
  and M-extension edge values. `ma_data` is excluded: it requires misaligned accesses to
  succeed or be emulated, while Kite traps them.
* **priv_umode.S**: MRET into U-mode, U-mode ECALL, store/load/fetch outside the windows
  (with `mtval` checked), M-mode CSR access and MRET from U-mode, `mstatus.MPP` after
  each trap, user access to `cycle`.
* **irq_timer.S**: vectored `mtvec`, timer and software interrupts arriving in the middle
  of a mul/rem/branch loop; a checksum proves no instruction was lost or duplicated.
* **uart_irq.S**: bytes arrive on the RX *pin* from the testbench UART model, raise MEI,
  are drained by the handler and echoed on TX.
* **Co-simulation**: dense RAW chains drawn from 15 registers, load-use pairs, loops,
  JAL/JALR, all mul/div variants with edge operands, CSR read-modify-write on `mscratch`,
  reads of `instret`, and about 3% faulting instructions (misaligned, illegal, ECALL,
  EBREAK, read-only CSR writes). Every retired instruction's pc, encoding, destination and
  value, and every trap's cause and pc, must match the ISS.
* **Gate netlist**: proves synthesis preserved behaviour, and exercises the design in 4-state
  logic without any behavioural RTL in the core.
* **KiteOS session**: system-level behaviour: interrupts at arbitrary points, context
  switches, U-mode faults, blocking I/O, IPC.

## Harness self-check

Planting a bug in the behavioural ALU (`SUB` adds `b[0]`) makes `rv32ui-sub` fail at test 3
(exit code 7), so the harness does detect failures.
