# irq_timer.S -- machine timer + software interrupts (kasm)
#  * vectored mtvec: MTI enters at base + 4*7, MSI at base + 4*3
#  * the main loop keeps running dependent arithmetic while interrupts arrive;
#    a running checksum proves no instruction was lost or replayed
.equ SYSCON,   0x10001000
.equ CLINT,    0x02000000
.equ MTIMECMP, 0x02004000
.equ MTIME,    0x0200BFF8
_start:
    la   t0, vectors
    ori  t0, t0, 1              # vectored mode
    csrw mtvec, t0
    li   s1, 0                  # timer interrupt count
    li   s2, 0                  # software interrupt count
    li   t0, 0x88               # MTIE | MSIE
    csrw mie, t0
    jal  arm_timer
    csrsi mstatus, 8            # MIE

    li   s3, 0                  # checksum
    li   s4, 0                  # i
loop:
    addi s4, s4, 1
    mul  t5, s4, s4
    add  s3, s3, t5             # s3 = sum i^2
    li   t6, 25                 # raise a software interrupt every 25 iterations
    rem  t6, s4, t6
    bnez t6, 1f
    li   t6, CLINT
    li   a0, 1
    sw   a0, 0(t6)
1:  li   t6, 400
    blt  s4, t6, loop

    csrci mstatus, 8
    # sum_{i=1}^{400} i^2 = 400*401*801/6 = 21413400
    li   t0, 21413400
    bne  s3, t0, fail
    li   t0, 16
    bne  s2, t0, fail           # 400/25 software interrupts
    li   t0, 3
    blt  s1, t0, fail           # several timer interrupts happened
    li   t0, SYSCON
    sw   zero, 0(t0)
1:  j 1b
fail:
    li   t0, SYSCON
    li   a0, 3
    sw   a0, 0(t0)
1:  j 1b

arm_timer:                      # mtimecmp = mtime + 300
    li   t0, MTIME
    lw   t1, 0(t0)
    addi t1, t1, 300
    li   t0, MTIMECMP
    li   t2, -1
    sw   t2, 4(t0)
    sw   t1, 0(t0)
    sw   zero, 4(t0)
    ret

.align 6
vectors:
    j    fail                   # 0: exceptions are unexpected here
    j    fail
    j    fail
    j    msi_handler            # 3
    j    fail
    j    fail
    j    fail
    j    mti_handler            # 7

mti_handler:
    csrr t0, mcause
    li   t1, 0x80000007
    bne  t0, t1, fail
    addi s1, s1, 1
    mv   a7, ra
    jal  arm_timer
    mv   ra, a7
    mret
msi_handler:
    csrr t0, mcause
    li   t1, 0x80000003
    bne  t0, t1, fail
    addi s2, s2, 1
    li   t0, CLINT
    sw   zero, 0(t0)            # clear msip
    mret
