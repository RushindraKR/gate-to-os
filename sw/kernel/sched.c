/* sched.c -- task table and preemptive round-robin scheduler
 *
 * Every task is a U-mode program from the user image. Task i owns the 4 KiB
 * RAM slot SLOT_BASE + i*SLOT_SIZE (its stack) and may write nothing else:
 * the CPU's UD base/bounds window is reprogrammed on every context switch.
 * All tasks share the read/execute-only UX window holding the user code.
 */
#include "kernel.h"

struct task tasks[MAX_TASKS];
struct task idle_task;
struct task *current;
static i32 next_pid = 1;
static u8 idle_stack[256] __attribute__((aligned(16)));

const char *state_name(int s) {
    static const char *n[] = { "unused", "ready", "run", "sleep", "blocked", "zombie" };
    return (s >= 0 && s <= T_ZOMBIE) ? n[s] : "?";
}

static const struct app *find_app(const char *name) {
    for (u32 i = 0; i < apptab->count; i++)
        if (!strcmp(apptab->apps[i].name, name)) return &apptab->apps[i];
    return NULL;
}

static void task_setup(struct task *t, const struct app *a, int arg, u32 stack_lo, u32 stack_hi) {
    memset(&t->tf, 0, sizeof t->tf);
    t->tf.pc = (u32)apptab->start;                /* user trampoline */
    t->tf.x[REG_A0] = (u32)a->main;
    t->tf.x[REG_A1] = (u32)arg;
    t->tf.x[REG_SP] = stack_hi - 16;
    t->ud_base = stack_lo;
    t->ud_limit = stack_hi;
    strncpy(t->name, a->name, sizeof t->name - 1);
    t->name[sizeof t->name - 1] = 0;
    t->ticks = t->switches = 0;
    t->wait_kind = W_NONE;
    t->state = T_READY;
}

void sched_init(void) {
    memset(tasks, 0, sizeof tasks);
    const struct app *idle = find_app("idle");
    if (!idle) { kprintf("[kernel] no idle app in user image\n"); halt(0xDEAD); }
    task_setup(&idle_task, idle, 0, (u32)idle_stack, (u32)idle_stack + sizeof idle_stack);
    idle_task.pid = 0;
    idle_task.slot = -1;
    current = &idle_task;
}

int task_spawn(const char *name, int arg, struct task *parent) {
    const struct app *a = find_app(name);
    if (!a || !strcmp(name, "idle")) return -1;
    for (int i = 0; i < MAX_TASKS; i++) {
        struct task *t = &tasks[i];
        if (t->state != T_UNUSED) continue;
        u32 lo = SLOT_BASE + (u32)i * SLOT_SIZE;
        memset((void *)lo, 0, SLOT_SIZE);          /* no data leaks between tasks */
        task_setup(t, a, arg, lo, lo + SLOT_SIZE);
        t->pid = next_pid++;
        t->ppid = parent ? parent->pid : 0;
        t->slot = i;
        stats.ntasks++;
        return t->pid;
    }
    return -2;                                     /* no free slot */
}

struct task *find_task(int pid) {
    if (pid == 0) return &idle_task;
    for (int i = 0; i < MAX_TASKS; i++)
        if (tasks[i].state != T_UNUSED && tasks[i].pid == pid) return &tasks[i];
    return NULL;
}

void block(struct task *t, int kind, u32 arg) {
    t->state = T_BLOCKED;
    if (kind == W_SLEEP) t->state = T_SLEEPING;
    t->wait_kind = kind;
    t->wait_arg = arg;
}

void wake(struct task *t, u32 retval) {
    t->tf.x[REG_A0] = retval;
    t->wait_kind = W_NONE;
    t->state = T_READY;
}

void task_exit(struct task *t, int code) {
    /* hand the exit code to a parent blocked in spawn(..., SPAWN_WAIT) / wait() */
    for (int i = 0; i < MAX_TASKS; i++) {
        struct task *p = &tasks[i];
        if ((p->state == T_BLOCKED) && p->wait_kind == W_CHILD && p->wait_arg == (u32)t->pid)
            wake(p, (u32)code);
        if (p->state != T_UNUSED && p->ppid == t->pid) p->ppid = 0;   /* orphan */
    }
    t->state = T_UNUSED;
    t->pid = -1;
}

void timer_tick(void) {
    stats.uptime_ticks++;
    if (current) current->ticks++;
    for (int i = 0; i < MAX_TASKS; i++) {
        struct task *t = &tasks[i];
        if (t->state == T_SLEEPING && (i32)(stats.uptime_ticks - t->wait_arg) >= 0)
            wake(t, 0);
    }
}

/* round robin: next READY task after the current one, else idle */
struct task *schedule(void) {
    int start = (current && current->slot >= 0) ? current->slot + 1 : 0;
    for (int k = 0; k < MAX_TASKS; k++) {
        struct task *t = &tasks[(start + k) % MAX_TASKS];
        if (t->state == T_READY || t->state == T_RUNNING) return t;
    }
    return &idle_task;
}

void switch_to(struct task *t) {
    if (current && current->state == T_RUNNING) current->state = T_READY;
    if (t != current) {
        stats.ctx_switches++;
        t->switches++;
    }
    current = t;
    t->state = T_RUNNING;
    /* program the hardware protection windows for this task */
    __asm__ volatile("csrw 0x7C2, %0" :: "r"(t->ud_base));
    __asm__ volatile("csrw 0x7C3, %0" :: "r"(t->ud_limit));
}

int user_ok(struct task *t, u32 p, u32 len, int write) {
    if (p + len < p) return 0;
    if (p >= t->ud_base && p + len <= t->ud_limit) return 1;
    if (!write && p >= USER_TEXT && p + len <= USER_TEXT_END) return 1;
    return 0;
}
