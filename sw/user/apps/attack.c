/* attack.c -- isolation test: each attempt runs in its own child task and
 * must be stopped by the hardware (base/bounds windows, privilege checks). */
#include "../ulib.h"

static const char *what[] = {
    "read kernel memory (0x80000100)",
    "write another task's stack slot",
    "write the machine trap vector CSR (mtvec)",
    "jump into kernel code",
    "write the kernel through the write() syscall pointer check",
};

int attack_main(int which) {
    if (which == 0) {
        printf("attack: launching %d isolation attacks, each in its own task\n", 5);
        int stopped = 0;
        for (int i = 1; i <= 5; i++) {
            printf("  [%d] %-46s ", i, what[i - 1]);
            int r = spawn("attack", i, SPAWN_WAIT);
            if (r != 0) stopped++;
            printf("-> %s (status %d)\n", r != 0 ? "BLOCKED" : "NOT BLOCKED!", r);
        }
        printf("attack: %d/5 attacks blocked, kernel still alive\n", stopped);
        return stopped == 5 ? 0 : 1;
    }
    volatile u32 *p;
    switch (which) {
    case 1: p = (volatile u32 *)0x80000100u; return (int)*p * 0;          /* load fault */
    case 2: p = (volatile u32 *)(SLOT_BASE + 0 * SLOT_SIZE + 64); *p = 0xBAD; return 0; /* store fault: shell slot */
    case 3: __asm__ volatile("csrw mtvec, zero"); return 0;                /* illegal */
    case 4: ((void (*)(void))0x80000000u)(); return 0;                     /* fetch fault */
    case 5: {
        int r = read(0, (void *)0x80000200u, 16);                          /* kernel refuses */
        return r == -14 ? 14 : 0;
    }
    }
    return 0;
}
