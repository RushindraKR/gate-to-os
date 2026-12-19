/* kernel.h -- KiteOS kernel internals */
#ifndef KERNEL_H
#define KERNEL_H
#include "kite.h"
#include "klib.h"

#ifndef TICK_CYCLES
#define TICK_CYCLES 20000u          /* timer interrupt period (cycles) */
#endif

struct trapframe {
    u32 x[32];                      /* x[0] unused, x[2] = sp */
    u32 pc;
};
#define REG_RA 1
#define REG_SP 2
#define REG_A0 10
#define REG_A1 11
#define REG_A2 12
#define REG_A3 13
#define REG_A7 17

enum { W_NONE = 0, W_SLEEP, W_READ, W_CHILD, W_RECV };

struct task {
    struct trapframe tf;            /* saved user context */
    i32  pid, ppid, state, slot;
    char name[16];
    i32  wait_kind;                 /* why the task is blocked */
    u32  wait_arg;                  /* wake tick / child pid / channel */
    u32  rd_buf, rd_len;            /* pending read() */
    u32  ticks, switches;
    u32  ud_base, ud_limit;         /* data window (stack) */
};

extern struct task tasks[MAX_TASKS];
extern struct task idle_task;
extern struct task *current;
extern struct sysinfo stats;
extern const struct app_table *apptab;

/* console.c */
void kputc(char c);
void kputs(const char *s);
int  kprintf(const char *fmt, ...);
void uart_init(void);
void uart_isr(void);
int  rx_pop(void);
int  rx_count(void);

/* sched.c */
void sched_init(void);
int  task_spawn(const char *name, int arg, struct task *parent);
void task_exit(struct task *t, int code);
struct task *schedule(void);
void block(struct task *t, int kind, u32 arg);
void wake(struct task *t, u32 retval);
void timer_tick(void);
struct task *find_task(int pid);
const char *state_name(int s);
int  user_ok(struct task *t, u32 p, u32 len, int write);
void switch_to(struct task *t);

/* syscall.c */
void do_syscall(struct task *t);
void deliver_input(void);

/* kmain.c */
void halt(int code);
#endif
