# Kite architecture reference

![SoC](img/soc_block.png)

## ISA

RV32I + M + Zicsr, privilege modes M and U. `ECALL`, `EBREAK`, `MRET`, `WFI` (no-op),
`FENCE` (no-op), `FENCE.I` (pipeline flush). No compressed instructions, no misaligned
access support (misaligned loads/stores/targets trap). `misa = 0x40101100`.

## Pipeline

![pipeline](img/pipeline.png)

| Stage | Registers out | Responsibilities |
|---|---|---|
| IF | `IF/ID`: pc, inst, BTB prediction, fetch fault | next-PC mux (priority: reset > MEM flush > EX stall > EX redirect > ID stall > BTB > pc+4); instruction RAM is addressed with `pc_next` |
| ID | `ID/EX`: decoded controls, rs1/rs2 values, immediate, exception tag | decoder, register file read with WB write-through, hazard unit |
| EX | `EX/MEM`: result, store data, CSR source, exception tag | forwarding, ALU / gate ALU, mul/div, branch compare, redirect, BTB training, misalignment and window checks |
| MEM | `MEM/WB` | trap / interrupt decision, CSR access, MRET, data bus request (store commit) |
| WB | register file | load extraction, retirement, trace port |

### Stall and flush matrix

| Condition | PC | IF/ID | ID/EX | EX/MEM |
|---|---|---|---|---|
| MEM flush (trap, MRET, CSR write, FENCE.I) | trap vector / mepc / pc+4 | bubble | bubble | bubble |
| divider busy (`stall_ex`) | hold | hold | hold | bubble |
| EX redirect (mispredict) | correct target | bubble | bubble | advance |
| load/CSR-use (`stall_id`) | hold | hold | bubble | advance |

Penalties: load-use 1 cycle, mispredict 2 cycles, divide 33 cycles, trap / MRET / CSR
write 3 cycles.

## Traps

Priority inside the MEM stage: interrupt (taken before the instruction) > exception tag
from earlier stages > illegal CSR access or MRET in U-mode > bus decode fault.

| mcause | Source | mtval |
|---|---|---|
| 0 | taken branch/jump to a non-word-aligned target | target |
| 1 | fetch outside RAM, or U-mode fetch outside UX window | pc |
| 2 | illegal instruction / CSR / U-mode MRET | instruction |
| 3 | EBREAK | pc |
| 4 / 6 | misaligned load / store | address |
| 5 / 7 | load / store outside windows (U) or to an unmapped address | address |
| 8 / 11 | ECALL from U / M | 0 |
| 0x80000003 | CLINT msip | 0 |
| 0x80000007 | mtime >= mtimecmp | 0 |
| 0x8000000B | UART RX data available (CTRL.0 = 1) | 0 |

`mtvec` mode 1 (vectored) sends interrupts to `base + 4 * cause`.

## CSRs

| Name | Addr | Access | Notes |
|---|---|---|---|
| mstatus | 0x300 | MRW | MIE[3], MPIE[7], MPP[12:11] (U or M) |
| misa | 0x301 | MRO | 0x40101100 |
| mie | 0x304 | MRW | MSIE[3], MTIE[7], MEIE[11] |
| mtvec | 0x305 | MRW | base, mode[0] |
| mcounteren, mstatush | 0x306, 0x310 | MRW | read as 0 |
| mscratch, mepc, mcause, mtval | 0x340-0x343 | MRW | |
| mip | 0x344 | MRO | MSIP, MTIP, MEIP |
| mcycle(h), minstret(h) | 0xB00/0xB80, 0xB02/0xB82 | MRW | minstret reads include the instruction retiring in WB |
| mhpmcounter3/4/5 | 0xB03-0xB05 | MRW | mispredicts, load-use stall cycles, divider stall cycles |
| cycle, time, instret (+h) | 0xC00-0xC02, 0xC80-0xC82 | URO | time = CLINT mtime |
| mvendorid, marchid, mimpid, mhartid | 0xF11-0xF14 | MRO | 0 |
| uxbase, uxlimit | 0x7C0, 0x7C1 | MRW | U-mode code window `[base, limit)`: fetch + load |
| udbase, udlimit | 0x7C2, 0x7C3 | MRW | U-mode data window: load + store |

## Memory map

| Base | Size | Device | Registers |
|---|---|---|---|
| 0x0200_0000 | 64 KiB | CLINT | +0x0000 msip, +0x4000/4 mtimecmp lo/hi, +0xBFF8/C mtime lo/hi |
| 0x1000_0000 | 256 B | UART | +0x00 TX (W), +0x04 RX (R, bit31 = empty, pops), +0x08 STATUS {tx_idle, rx_avail, tx_full}, +0x0C CTRL {rx_ie}, +0x10 DIV |
| 0x1000_1000 | 256 B | SYSCON | +0x00 exit code (W, ends simulation), +0x04 LEDs, +0x08 switches, +0x0C RAM size |
| 0x8000_0000 | 128 KiB | RAM | dual-port: A = fetch, B = data with byte enables |

## Parameters

| Module | Parameter | Default |
|---|---|---|
| kite_core | `RESET_PC`, `IMEM_BASE`, `IMEM_SIZE` | 0x80000000, 0x80000000, 128 KiB |
| kite_core | `BP_ENABLE` | 1 (0 = static not-taken) |
| kite_bpu | `IDX_BITS` | 6 (64 entries) |
| kite_soc | `UART_DIV`, `TIMER_DIV`, `RAM_WORDS`, `RAM_INIT` | 868, 1, 32768, "" |
| defines | `KITE_GATE_ALU`, `KITE_GATE_NETLIST` | use gate-level ALU / synthesized core netlist |
