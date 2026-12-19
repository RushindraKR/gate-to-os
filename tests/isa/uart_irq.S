# uart_irq.S -- UART receive path + machine external interrupt (kasm)
# The testbench types "Kite!" into the RX pin (+uart_in). Each byte raises
# MEI; the handler drains the FIFO into a buffer. The main loop sleeps in WFI
# until five bytes have arrived, then echoes them back and checks them.
.equ UART,   0x10000000
.equ SYSCON, 0x10001000
_start:
    la   t0, trap
    csrw mtvec, t0
    la   s0, buf                # write pointer
    li   a1, UART
    li   t0, 1
    sw   t0, 12(a1)             # RX interrupt enable
    li   t0, 0x800              # MEIE
    csrw mie, t0
    csrsi mstatus, 8
    la   s1, buf
    addi s1, s1, 5
wait:
    wfi
    bltu s0, s1, wait
    csrci mstatus, 8
    la   a0, buf                # check + echo
    la   a2, expect
    li   a3, 5
1:  lbu  t0, 0(a0)
    lbu  t1, 0(a2)
    bne  t0, t1, fail
    sw   t0, 0(a1)
    addi a0, a0, 1
    addi a2, a2, 1
    addi a3, a3, -1
    bnez a3, 1b
    li   t0, 10
    sw   t0, 0(a1)
2:  lw   t0, 8(a1)
    andi t0, t0, 4
    beqz t0, 2b
    li   t0, SYSCON
    sw   zero, 0(t0)
3:  j 3b
fail:
    li   t0, SYSCON
    li   a0, 3
    sw   a0, 0(t0)
4:  j 4b

trap:
    csrr t0, mcause
    li   t1, 0x8000000B
    bne  t0, t1, fail
1:  lw   t0, 4(a1)              # pop until empty
    bltz t0, 2f
    sb   t0, 0(s0)
    addi s0, s0, 1
    j    1b
2:  mret

expect: .ascii "Kite!"
.align 2
buf: .space 16
