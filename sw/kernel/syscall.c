/* syscall.c -- KiteOS system calls (ECALL from U-mode)
 * ABI: a7 = number, a0..a3 = arguments, a0 = return value.
 * Every user pointer is validated against the caller's protection windows.
 */
#include "kernel.h"

#define NCHAN   4
#define CHAN_SZ 8
static u32 chan_buf[NCHAN][CHAN_SZ];
static u32 chan_head[NCHAN], chan_tail[NCHAN];

static void ret(struct task *t, u32 v) { t->tf.x[REG_A0] = v; }

/* complete a blocked read() for whoever is waiting on the console */
void deliver_input(void) {
    for (int i = 0; i < MAX_TASKS; i++) {
        struct task *t = &tasks[i];
        if (t->state == T_BLOCKED && t->wait_kind == W_READ && rx_count() > 0) {
            u32 n = 0;
            u8 *dst = (u8 *)t->rd_buf;
            while (n < t->rd_len && rx_count() > 0) dst[n++] = (u8)rx_pop();
            wake(t, n);
        }
    }
}

static void sys_write(struct task *t, u32 fd, u32 buf, u32 len) {
    if (fd != 1 && fd != 2) { ret(t, (u32)-1); return; }
    if (!user_ok(t, buf, len, 0)) { ret(t, (u32)-14); return; }   /* -EFAULT */
    const char *p = (const char *)buf;
    for (u32 i = 0; i < len; i++) kputc(p[i]);
    ret(t, len);
}

static void sys_read(struct task *t, u32 fd, u32 buf, u32 len) {
    if (fd != 0 || len == 0) { ret(t, (u32)-1); return; }
    if (!user_ok(t, buf, len, 1)) { ret(t, (u32)-14); return; }
    t->rd_buf = buf;
    t->rd_len = len;
    block(t, W_READ, 0);
    deliver_input();                         /* data may already be buffered */
}

static void sys_spawn(struct task *t, u32 name, u32 arg, u32 flags) {
    char nm[16];
    if (!user_ok(t, name, 1, 0)) { ret(t, (u32)-14); return; }
    u32 i = 0;
    for (; i < sizeof nm - 1 && user_ok(t, name + i, 1, 0) && ((char *)name)[i]; i++)
        nm[i] = ((char *)name)[i];
    nm[i] = 0;
    int pid = task_spawn(nm, (int)arg, t);
    if (pid > 0 && (flags & SPAWN_WAIT)) block(t, W_CHILD, (u32)pid);
    else ret(t, (u32)pid);
}

static void sys_ps(struct task *t, u32 buf, u32 max) {
    if (!user_ok(t, buf, max * sizeof(struct ps_entry), 1)) { ret(t, (u32)-14); return; }
    struct ps_entry *e = (struct ps_entry *)buf;
    u32 n = 0;
    struct task *list[MAX_TASKS + 1];
    list[0] = &idle_task;
    for (int i = 0; i < MAX_TASKS; i++) list[i + 1] = &tasks[i];
    for (int i = 0; i <= MAX_TASKS && n < max; i++) {
        struct task *k = list[i];
        if (k->state == T_UNUSED) continue;
        e[n].pid = k->pid; e[n].ppid = k->ppid; e[n].state = k->state; e[n].slot = k->slot;
        e[n].ticks = k->ticks; e[n].switches = k->switches;
        strncpy(e[n].name, k->name, 16);
        const char *w = k->wait_kind == W_SLEEP ? "timer" : k->wait_kind == W_READ ? "uart" :
                        k->wait_kind == W_CHILD ? "child" : k->wait_kind == W_RECV ? "chan" : "-";
        strncpy(e[n].wait, w, 8);
        n++;
    }
    ret(t, n);
}

static void sys_send(struct task *t, u32 ch, u32 val) {
    if (ch >= NCHAN) { ret(t, (u32)-1); return; }
    /* a receiver already waiting gets the value directly */
    for (int i = 0; i < MAX_TASKS; i++) {
        struct task *r = &tasks[i];
        if (r->state == T_BLOCKED && r->wait_kind == W_RECV && r->wait_arg == ch) {
            wake(r, val);
            ret(t, 0);
            return;
        }
    }
    if (chan_head[ch] - chan_tail[ch] >= CHAN_SZ) { ret(t, (u32)-11); return; } /* -EAGAIN */
    chan_buf[ch][chan_head[ch]++ % CHAN_SZ] = val;
    ret(t, 0);
}

static void sys_recv(struct task *t, u32 ch) {
    if (ch >= NCHAN) { ret(t, (u32)-1); return; }
    if (chan_head[ch] != chan_tail[ch]) { ret(t, chan_buf[ch][chan_tail[ch]++ % CHAN_SZ]); return; }
    block(t, W_RECV, ch);
}

void do_syscall(struct task *t) {
    u32 *x = t->tf.x;
    u32 a0 = x[REG_A0], a1 = x[REG_A1], a2 = x[REG_A2];
    stats.syscalls++;
    switch (x[REG_A7]) {
    case SYS_EXIT:   task_exit(t, (int)a0); break;
    case SYS_WRITE:  sys_write(t, a0, a1, a2); break;
    case SYS_READ:   sys_read(t, a0, a1, a2); break;
    case SYS_YIELD:  t->state = T_READY; ret(t, 0); break;
    case SYS_SLEEP:  ret(t, 0); if (a0) block(t, W_SLEEP, stats.uptime_ticks + a0); break;
    case SYS_GETPID: ret(t, (u32)t->pid); break;
    case SYS_UPTIME: ret(t, stats.uptime_ticks); break;
    case SYS_SPAWN:  sys_spawn(t, a0, a1, a2); break;
    case SYS_WAIT: {
        struct task *c = find_task((int)a0);
        if (!c || c == t || c->pid == 0) ret(t, (u32)-1);
        else block(t, W_CHILD, a0);
        break;
    }
    case SYS_KILL: {
        struct task *v = find_task((int)a0);
        if (!v || v->pid == 0) { ret(t, (u32)-1); break; }
        kprintf("[kernel] pid %d (%s) killed by pid %d\n", v->pid, v->name, t->pid);
        ret(t, 0);
        task_exit(v, -9);
        break;
    }
    case SYS_PS:     sys_ps(t, a0, a1); break;
    case SYS_SEND:   sys_send(t, a0, a1); break;
    case SYS_RECV:   sys_recv(t, a0); break;
    case SYS_SYSINFO:
        if (!user_ok(t, a0, sizeof(struct sysinfo), 1)) { ret(t, (u32)-14); break; }
        stats.misa = csr_read(misa);
        stats.mhartid = csr_read(mhartid);
        memcpy((void *)a0, &stats, sizeof stats);
        ret(t, 0);
        break;
    case SYS_APPS:   ret(t, apptab->count); break;
    case SYS_HALT:   halt((int)a0); break;
    case SYS_PERF: {
        if (!user_ok(t, a0, sizeof(struct perf), 1)) { ret(t, (u32)-14); break; }
        struct perf *p = (struct perf *)a0;
        p->cycle_hi = csr_read(mcycleh);
        p->cycle_lo = csr_read(mcycle);
        p->instret_hi = csr_read(minstreth);
        p->instret_lo = csr_read(minstret);
        p->mispredicts = csr_read(mhpmcounter3);
        p->hazard_stalls = csr_read(mhpmcounter4);
        p->div_stalls = csr_read(mhpmcounter5);
        ret(t, 0);
        break;
    }
    default:
        kprintf("[kernel] pid %d: bad syscall %u\n", t->pid, x[REG_A7]);
        ret(t, (u32)-38);                    /* -ENOSYS */
    }
}
