/* kite.h -- Kite SoC hardware definitions + KiteOS ABI shared by kernel and user */
#ifndef KITE_H
#define KITE_H

typedef unsigned int   u32;
typedef signed int     i32;
typedef unsigned short u16;
typedef unsigned char  u8;
typedef unsigned long long u64;
typedef unsigned int   size_t;
#define NULL ((void *)0)

/* ------------------------------------------------------------------ memory map */
#define RAM_BASE      0x80000000u
#define RAM_SIZE      0x00020000u           /* 128 KiB */
#define KERNEL_BASE   0x80000000u           /* 64 KiB kernel */
#define USER_TEXT     0x80010000u           /* 32 KiB shared user code (UX window) */
#define USER_TEXT_END 0x80018000u
#define SLOT_BASE     0x80018000u           /* 8 x 4 KiB task slots (UD windows) */
#define SLOT_SIZE     0x1000u
#define MAX_TASKS     8

#define CLINT_MSIP     (*(volatile u32 *)0x02000000u)
#define CLINT_MTIMECMP ((volatile u32 *)0x02004000u)
#define CLINT_MTIME    ((volatile u32 *)0x0200BFF8u)

#define UART_TX       (*(volatile u32 *)0x10000000u)
#define UART_RX       (*(volatile u32 *)0x10000004u)
#define UART_STATUS   (*(volatile u32 *)0x10000008u)
#define UART_CTRL     (*(volatile u32 *)0x1000000Cu)
#define UART_DIVR     (*(volatile u32 *)0x10000010u)
#define UART_TX_FULL  1u
#define UART_RX_AVAIL 2u
#define UART_TX_IDLE  4u

#define SYSCON_EXIT   (*(volatile u32 *)0x10001000u)
#define SYSCON_LEDS   (*(volatile u32 *)0x10001004u)
#define SYSCON_SW     (*(volatile u32 *)0x10001008u)
#define SYSCON_RAMSZ  (*(volatile u32 *)0x1000100Cu)

/* ------------------------------------------------------------------ CSRs */
#define csr_read(csr) ({ u32 __v; __asm__ volatile("csrr %0, " #csr : "=r"(__v)); __v; })
#define csr_write(csr, v) __asm__ volatile("csrw " #csr ", %0" :: "rK"(v))
#define csr_set(csr, v)   __asm__ volatile("csrs " #csr ", %0" :: "rK"(v))
#define csr_clear(csr, v) __asm__ volatile("csrc " #csr ", %0" :: "rK"(v))
/* Kite custom CSRs (user base/bounds windows) and HPM counters by number */
#define CSR_UXBASE  0x7C0
#define CSR_UXLIMIT 0x7C1
#define CSR_UDBASE  0x7C2
#define CSR_UDLIMIT 0x7C3

#define MSTATUS_MIE  (1u << 3)
#define MSTATUS_MPIE (1u << 7)
#define MSTATUS_MPP  (3u << 11)
#define MIE_MSIE (1u << 3)
#define MIE_MTIE (1u << 7)
#define MIE_MEIE (1u << 11)

/* ------------------------------------------------------------------ syscalls */
enum {
    SYS_EXIT = 0, SYS_WRITE, SYS_READ, SYS_YIELD, SYS_SLEEP, SYS_GETPID,
    SYS_UPTIME, SYS_SPAWN, SYS_WAIT, SYS_KILL, SYS_PS, SYS_SEND, SYS_RECV,
    SYS_SYSINFO, SYS_APPS, SYS_HALT, SYS_PERF,
    NSYSCALLS
};
#define SPAWN_WAIT 1u           /* spawn flag: block until the child exits */

enum { T_UNUSED = 0, T_READY, T_RUNNING, T_SLEEPING, T_BLOCKED, T_ZOMBIE };

struct ps_entry {               /* SYS_PS record */
    i32  pid, ppid, state, slot;
    u32  ticks;                 /* timer ticks spent running */
    u32  switches;              /* times scheduled */
    char name[16];
    char wait[8];               /* what a blocked task waits for */
};

struct sysinfo {                /* SYS_SYSINFO record */
    u32 misa, mhartid, ram_size, tick_cycles;
    u32 uptime_ticks, ntasks, ctx_switches, syscalls, irqs_timer, irqs_uart, faults;
    u32 kernel_end, user_text_end;
};

struct perf {                   /* SYS_PERF record (machine-mode counters) */
    u32 cycle_lo, cycle_hi, instret_lo, instret_hi;
    u32 mispredicts, hazard_stalls, div_stalls;
};

/* ------------------------------------------------------------------ app table */
#define APP_MAGIC 0x4B495445u   /* "KITE" */
struct app {
    char name[12];
    int (*main)(int arg);
    const char *help;
};
struct app_table {
    u32 magic;
    void (*start)(int (*fn)(int), int arg);   /* user-mode task trampoline */
    u32 count;
    const struct app *apps;
};

#endif
