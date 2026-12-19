# hello.S -- smallest possible "it boots" program: print over the UART (kasm)
.equ UART, 0x10000000
_start:
    la   a0, msg
    li   a1, UART
1:  lbu  a2, 0(a0)
    beqz a2, 3f
2:  lw   a3, 8(a1)              # wait while TX FIFO full
    andi a3, a3, 1
    bnez a3, 2b
    sw   a2, 0(a1)
    addi a0, a0, 1
    j    1b
3:  lw   a3, 8(a1)              # wait for TX idle
    andi a3, a3, 4
    beqz a3, 3b
    li   a1, 0x10001000
    sw   zero, 0(a1)
4:  j 4b
msg: .asciz "Hello from Kite RV32IM!\n"
