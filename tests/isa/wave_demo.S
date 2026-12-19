# wave_demo.S -- short program used to produce the pipeline waveform figures.
# It hits every pipeline mechanism once: load-use stall, MEM->EX and WB->EX
# forwarding, branch mispredict + BTB learning, multi-cycle divide, a trap
# (ECALL) with handler + MRET, and a UART write.
.equ SYSCON, 0x10001000
_start:
    la   t0, trap
    csrw mtvec, t0
    la   s0, data
    lw   a0, 0(s0)          # load ...
    add  a1, a0, a0         # ... used immediately: 1-cycle load-use bubble
    addi a2, a1, 1          # MEM->EX forwarding
    xor  a3, a2, a1         # WB->EX + MEM->EX forwarding
    li   t1, 4
loop:
    addi t1, t1, -1
    bnez t1, loop           # mispredicted first, then predicted by the BTB
    li   t2, 7
    div  a4, a3, t2         # 33-cycle iterative divide stalls EX
    ecall                   # precise trap taken in MEM
    li   t0, 0x10000000
    li   t3, 75             # 'K'
    sw   t3, 0(t0)          # UART TX
    li   t0, SYSCON
    sw   zero, 0(t0)
1:  j 1b
trap:
    csrr t2, mepc
    addi t2, t2, 4
    csrw mepc, t2
    mret
.align 2
data: .word 21
