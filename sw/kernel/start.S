/* start.S -- KiteOS boot code and trap entry/exit
 *
 * Boot: set up the kernel stack, clear .bss, install the trap vector, call kmain.
 *
 * Trap model: every task runs in U-mode; the kernel only runs inside traps
 * (non-reentrant, interrupts masked). While a task runs, mscratch holds a
 * pointer to that task's struct trapframe. On a trap we swap sp<->mscratch,
 * spill all 31 registers + mepc into the frame, call the C dispatcher on the
 * kernel stack, and resume whatever frame it returns (possibly another task:
 * that IS the context switch).
 */
    .section .text.start
    .globl _start
_start:
    la    sp, __kstack_top
    la    t0, __bss_start
    la    t1, __bss_end
1:  bgeu  t0, t1, 2f
    sw    zero, 0(t0)
    addi  t0, t0, 4
    j     1b
2:  la    t0, trap_entry
    csrw  mtvec, t0
    csrw  mscratch, zero
    call  kmain
3:  j     3b

/* struct trapframe { u32 x[32]; u32 pc; }  -- x[0] slot unused */
    .text
    .align 4
    .globl trap_entry
trap_entry:
    csrrw sp, mscratch, sp          /* sp = frame, mscratch = task sp */
    sw    x1,   1*4(sp)
    sw    x3,   3*4(sp)
    sw    x4,   4*4(sp)
    sw    x5,   5*4(sp)
    sw    x6,   6*4(sp)
    sw    x7,   7*4(sp)
    sw    x8,   8*4(sp)
    sw    x9,   9*4(sp)
    sw    x10, 10*4(sp)
    sw    x11, 11*4(sp)
    sw    x12, 12*4(sp)
    sw    x13, 13*4(sp)
    sw    x14, 14*4(sp)
    sw    x15, 15*4(sp)
    sw    x16, 16*4(sp)
    sw    x17, 17*4(sp)
    sw    x18, 18*4(sp)
    sw    x19, 19*4(sp)
    sw    x20, 20*4(sp)
    sw    x21, 21*4(sp)
    sw    x22, 22*4(sp)
    sw    x23, 23*4(sp)
    sw    x24, 24*4(sp)
    sw    x25, 25*4(sp)
    sw    x26, 26*4(sp)
    sw    x27, 27*4(sp)
    sw    x28, 28*4(sp)
    sw    x29, 29*4(sp)
    sw    x30, 30*4(sp)
    sw    x31, 31*4(sp)
    csrr  t0, mscratch
    sw    t0,   2*4(sp)             /* task sp */
    csrr  t0, mepc
    sw    t0,  32*4(sp)             /* task pc */
    mv    a0, sp
    la    sp, __kstack_top
    call  trap_handler              /* a0 = frame to resume */
    .globl trap_return
trap_return:
    csrw  mscratch, a0
    mv    sp, a0
    lw    t0,  32*4(sp)
    csrw  mepc, t0
    lw    x1,   1*4(sp)
    lw    x3,   3*4(sp)
    lw    x4,   4*4(sp)
    lw    x5,   5*4(sp)
    lw    x6,   6*4(sp)
    lw    x7,   7*4(sp)
    lw    x8,   8*4(sp)
    lw    x9,   9*4(sp)
    lw    x10, 10*4(sp)
    lw    x11, 11*4(sp)
    lw    x12, 12*4(sp)
    lw    x13, 13*4(sp)
    lw    x14, 14*4(sp)
    lw    x15, 15*4(sp)
    lw    x16, 16*4(sp)
    lw    x17, 17*4(sp)
    lw    x18, 18*4(sp)
    lw    x19, 19*4(sp)
    lw    x20, 20*4(sp)
    lw    x21, 21*4(sp)
    lw    x22, 22*4(sp)
    lw    x23, 23*4(sp)
    lw    x24, 24*4(sp)
    lw    x25, 25*4(sp)
    lw    x26, 26*4(sp)
    lw    x27, 27*4(sp)
    lw    x28, 28*4(sp)
    lw    x29, 29*4(sp)
    lw    x30, 30*4(sp)
    lw    x31, 31*4(sp)
    lw    sp,   2*4(sp)
    mret
