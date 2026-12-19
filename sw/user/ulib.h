/* ulib.h -- KiteOS user-space library (system call wrappers + stdio) */
#ifndef ULIB_H
#define ULIB_H
#include "kite.h"
#include "klib.h"

static inline u32 __sc(u32 n, u32 a, u32 b, u32 c) {
    register u32 a0 __asm__("a0") = a;
    register u32 a1 __asm__("a1") = b;
    register u32 a2 __asm__("a2") = c;
    register u32 a7 __asm__("a7") = n;
    __asm__ volatile("ecall" : "+r"(a0) : "r"(a1), "r"(a2), "r"(a7) : "memory");
    return a0;
}

static inline void exit(int c)            { __sc(SYS_EXIT, (u32)c, 0, 0); for (;;) ; }
static inline int  write(int fd, const void *b, u32 n) { return (int)__sc(SYS_WRITE, (u32)fd, (u32)b, n); }
static inline int  read(int fd, void *b, u32 n)        { return (int)__sc(SYS_READ, (u32)fd, (u32)b, n); }
static inline void yield(void)            { __sc(SYS_YIELD, 0, 0, 0); }
static inline void sleep(u32 ticks)       { __sc(SYS_SLEEP, ticks, 0, 0); }
static inline int  getpid(void)           { return (int)__sc(SYS_GETPID, 0, 0, 0); }
static inline u32  uptime(void)           { return __sc(SYS_UPTIME, 0, 0, 0); }
static inline int  spawn(const char *n, int arg, u32 fl) { return (int)__sc(SYS_SPAWN, (u32)n, (u32)arg, fl); }
static inline int  wait(int pid)          { return (int)__sc(SYS_WAIT, (u32)pid, 0, 0); }
static inline int  kill(int pid)          { return (int)__sc(SYS_KILL, (u32)pid, 0, 0); }
static inline int  ps(struct ps_entry *e, u32 max) { return (int)__sc(SYS_PS, (u32)e, max, 0); }
static inline int  send(u32 ch, u32 v)    { return (int)__sc(SYS_SEND, ch, v, 0); }
static inline u32  recv(u32 ch)           { return __sc(SYS_RECV, ch, 0, 0); }
static inline int  sysinfo(struct sysinfo *s) { return (int)__sc(SYS_SYSINFO, (u32)s, 0, 0); }
static inline void halt(int code)         { __sc(SYS_HALT, (u32)code, 0, 0); }
static inline int  perf(struct perf *p)   { return (int)__sc(SYS_PERF, (u32)p, 0, 0); }

static inline u32 rdcycle(void)   { u32 v; __asm__ volatile("rdcycle %0" : "=r"(v)); return v; }
static inline u32 rdinstret(void) { u32 v; __asm__ volatile("rdinstret %0" : "=r"(v)); return v; }

int  printf(const char *fmt, ...);
int  puts(const char *s);
int  getline(char *buf, int max);
void print_fixed(u32 num, u32 den, int decimals);   /* num/den as d.ddd */

extern const struct app_table __app_table;
#endif
