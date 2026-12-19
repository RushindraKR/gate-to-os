# priv_umode.S -- privilege + protection test (kasm)
#  1. drop to U-mode with MRET, inside UX/UD base-bounds windows
#  2. U-mode ECALL                         -> mcause 8
#  3. U-mode store outside data window     -> mcause 7, mtval = address
#  4. U-mode load of kernel memory         -> mcause 5
#  5. U-mode access to an M-mode CSR       -> mcause 2 (illegal)
#  6. U-mode MRET                          -> mcause 2
#  7. U-mode jump outside code window      -> mcause 1 (fetch access fault)
#  8. U-mode can read the cycle counter (user CSR) without trapping
.equ SYSCON, 0x10001000
_start:
    la   t0, trap
    csrw mtvec, t0
    li   s0, 0                  # s0 = number of traps seen
    la   t0, ucode
    csrw uxbase, t0
    la   t0, ucode_end
    csrw uxlimit, t0
    la   t0, udata
    csrw udbase, t0
    la   t0, udata_end
    csrw udlimit, t0
    la   t0, ucode
    csrw mepc, t0
    li   t0, 0x1800             # MPP = U (clear bits 12:11)
    csrc mstatus, t0
    mret                        # -> U-mode

# expected causes, in order
expect:
    .word 8, 7, 5, 2, 2, 1

trap:
    la   t1, expect
    slli t2, s0, 2
    add  t1, t1, t2
    lw   t1, 0(t1)
    csrr t2, mcause
    bne  t1, t2, fail
    li   t3, 7                  # store fault must report the address
    bne  t2, t3, 1f
    la   t3, kernel_word
    csrr t4, mtval
    bne  t3, t4, fail
1:  csrr t3, mstatus            # MPP must say we came from U
    srli t3, t3, 11
    andi t3, t3, 3
    bnez t3, fail
    addi s0, s0, 1
    li   t3, 6
    beq  s0, t3, pass
    csrr t3, mepc               # skip the faulting instruction
    addi t3, t3, 4
    csrw mepc, t3
    mret

pass:
    li   t0, SYSCON
    sw   zero, 0(t0)
1:  j 1b
fail:
    addi a0, s0, 1
    slli a0, a0, 1
    ori  a0, a0, 1
    li   t0, SYSCON
    sw   a0, 0(t0)
1:  j 1b

kernel_word: .word 0x12345678

.align 4
ucode:
    rdcycle a1                  # allowed
    la   a2, udata
    sw   a1, 0(a2)              # allowed: inside data window
    ecall                       # 1
    la   a3, kernel_word
    sw   a1, 0(a3)              # 2 store fault
    lw   a1, 0(a3)              # 3 load fault
    csrr a1, mstatus            # 4 illegal
    mret                        # 5 illegal
    la   a3, pass
    jr   a3                     # 6 fetch fault (target outside UX)
ucode_end:

.align 4
udata:     .space 64
udata_end:
