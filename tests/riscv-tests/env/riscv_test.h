// riscv_test.h -- Kite SoC test environment for the official riscv-tests.
// Pass: write 0 to SYSCON exit register. Fail: write (TESTNUM << 1) | 1.
// Any unexpected trap fails with 0x1000 | mcause.
#ifndef KITE_RISCV_TEST_H
#define KITE_RISCV_TEST_H

#define SYSCON_EXIT 0x10001000

#define RVTEST_RV32U .macro init; .endm
#define RVTEST_RV64U RVTEST_RV32U
#define RVTEST_RV32UF RVTEST_RV32U
#define RVTEST_RV32M .macro init; .endm
#define TESTNUM gp

#define RVTEST_CODE_BEGIN                                   \
        .section .text.init;                                \
        .align  6;                                          \
        .globl _start;                                      \
_start:                                                     \
        la      t0, trap_vector;                            \
        csrw    mtvec, t0;                                  \
        j       reset_vector;                               \
        .align 2;                                           \
trap_vector:                                                \
        csrr    a0, mcause;                                 \
        li      t1, 0x1000;                                 \
        or      a0, a0, t1;                                 \
        slli    a0, a0, 1;                                  \
        ori     a0, a0, 1;                                  \
        li      t0, SYSCON_EXIT;                            \
        sw      a0, 0(t0);                                  \
1:      j       1b;                                         \
reset_vector:                                               \
        li      TESTNUM, 0;                                 \
        init;

#define RVTEST_CODE_END   unimp

#define RVTEST_PASS                                         \
        fence;                                              \
        li      a0, 0;                                      \
        li      t0, SYSCON_EXIT;                            \
        sw      a0, 0(t0);                                  \
1:      j       1b;

#define RVTEST_FAIL                                         \
        fence;                                              \
1:      beqz    TESTNUM, 1b;                                \
        sll     a0, TESTNUM, 1;                             \
        or      a0, a0, 1;                                  \
        li      t0, SYSCON_EXIT;                            \
        sw      a0, 0(t0);                                  \
2:      j       2b;

#define EXTRA_DATA
#define RVTEST_DATA_BEGIN EXTRA_DATA .pushsection .tohost,"aw",@progbits; \
        .align 6; .global tohost; tohost: .dword 0; .size tohost, 8;      \
        .align 6; .global fromhost; fromhost: .dword 0; .size fromhost, 8;\
        .popsection; .align 4; .global begin_signature; begin_signature:
#define RVTEST_DATA_END .align 4; .global end_signature; end_signature:

#endif
