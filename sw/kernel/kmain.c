/* kmain.c -- KiteOS entry point and trap dispatcher */
#include "kernel.h"

struct sysinfo stats;
const struct app_table *apptab = (const struct app_table *)USER_TEXT;
extern char __kernel_end[];
extern void trap_return(struct trapframe *tf) __attribute__((noreturn));
static u64 next_tick;

static const char *cause_str(u32 c) {
    switch (c) {
    case 0: return "instruction address misaligned";
    case 1: return "instruction access fault";
    case 2: return "illegal instruction";
    case 3: return "breakpoint";
    case 4: return "load address misaligned";
    case 5: return "load access fault";
    case 6: return "store address misaligned";
    case 7: return "store access fault";
    default: return "unknown";
    }
}

void halt(int code) {
    u32 cyc = csr_read(mcycle), ins = csr_read(minstret);
    kprintf("\n[kernel] halt(%d): uptime %u ticks, %u context switches, %u syscalls, "
            "%u timer irqs, %u uart irqs, %u faults\n",
            code, stats.uptime_ticks, stats.ctx_switches, stats.syscalls,
            stats.irqs_timer, stats.irqs_uart, stats.faults);
    kprintf("[kernel] cpu: %u cycles, %u instructions retired\n", cyc, ins);
    while (!(UART_STATUS & UART_TX_IDLE)) ;
    SYSCON_EXIT = (u32)code;
    for (;;) ;
}

static void timer_arm(void) {
    next_tick += TICK_CYCLES;
    CLINT_MTIMECMP[1] = 0xFFFFFFFFu;             /* no spurious match while updating */
    CLINT_MTIMECMP[0] = (u32)next_tick;
    CLINT_MTIMECMP[1] = (u32)(next_tick >> 32);
}

struct trapframe *trap_handler(struct trapframe *tf) {
    u32 cause = csr_read(mcause);
    struct task *t = current;
    int resched = 0;

    if (csr_read(mstatus) & MSTATUS_MPP) {
        kprintf("\n[kernel] PANIC: trap in M-mode, mcause=%x mepc=%p mtval=%p\n",
                cause, csr_read(mepc), csr_read(mtval));
        halt(0xDEAD);
    }
    (void)tf;

    if (cause & 0x80000000u) {
        switch (cause & 0x1F) {
        case 7:                                   /* machine timer */
            stats.irqs_timer++;
            timer_arm();
            timer_tick();
            resched = 1;                          /* preemption */
            break;
        case 11:                                  /* external: UART RX */
            uart_isr();
            resched = (t == &idle_task);
            break;
        case 3:                                   /* software */
            CLINT_MSIP = 0;
            resched = 1;
            break;
        }
    } else if (cause == 8) {                      /* ecall from U-mode */
        t->tf.pc += 4;
        do_syscall(t);
    } else {                                      /* fault: kill the task, keep going */
        stats.faults++;
        kprintf("\n[kernel] pid %d (%s) killed: %s at pc=%p (mtval=%p)\n",
                t->pid, t->name, cause_str(cause), t->tf.pc, csr_read(mtval));
        if (t == &idle_task) halt(0xDEAD);
        task_exit(t, -(int)(cause + 100));
    }

    if (resched || current->state != T_RUNNING)
        switch_to(schedule());
    return &current->tf;
}

void kmain(void) {
    uart_init();
    kputs("\n"
          "  _  ___ _        ___  ___\n"
          " | |/ (_) |_ ___ / _ \\/ __|\n"
          " | ' <| |  _/ -_) (_) \\__ \\\n"
          " |_|\\_\\_|\\__\\___|\\___/|___/   gate-to-OS stack\n\n");
    u32 misa = csr_read(misa);
    kprintf("KiteOS 1.0 on Kite RV32IM -- 5-stage pipeline, BTB, M/U privilege\n");
    kprintf("[boot] misa=%p (RV32%s%s%s) hart %u\n", misa,
            (misa & (1u << 8)) ? "I" : "", (misa & (1u << 12)) ? "M" : "",
            (misa & (1u << 20)) ? "U" : "", csr_read(mhartid));
    kprintf("[boot] RAM %u KiB @ %p, kernel image %p-%p\n",
            SYSCON_RAMSZ / 1024, RAM_BASE, KERNEL_BASE, (u32)__kernel_end);
    if (apptab->magic != APP_MAGIC) {
        kprintf("[boot] no user image at %p\n", USER_TEXT);
        halt(1);
    }
    kprintf("[boot] user image @ %p: %u programs, %u task slots x %u KiB\n",
            USER_TEXT, apptab->count, MAX_TASKS, SLOT_SIZE / 1024);
    stats.ram_size = SYSCON_RAMSZ;
    stats.tick_cycles = TICK_CYCLES;
    stats.kernel_end = (u32)__kernel_end;
    stats.user_text_end = USER_TEXT_END;

    sched_init();
    int pid = task_spawn("sh", 0, NULL);
    kprintf("[boot] timer tick %u cycles, UART RX interrupt on; starting sh (pid %d)\n\n",
            TICK_CYCLES, pid);

    /* user code may only execute from the shared user image */
    __asm__ volatile("csrw 0x7C0, %0" :: "r"(USER_TEXT));
    __asm__ volatile("csrw 0x7C1, %0" :: "r"(USER_TEXT_END));

    next_tick = ((u64)CLINT_MTIME[1] << 32) | CLINT_MTIME[0];
    timer_arm();
    csr_write(mie, MIE_MTIE | MIE_MEIE | MIE_MSIE);
    csr_clear(mstatus, MSTATUS_MPP);             /* mret -> U-mode */
    csr_set(mstatus, MSTATUS_MPIE);              /* interrupts on in U-mode */

    switch_to(schedule());
    trap_return(&current->tf);
}
