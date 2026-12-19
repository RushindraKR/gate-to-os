/* bench.c -- micro-benchmarks that exercise each pipeline mechanism and
 * report CPI together with the core's hardware performance counters. */
#include "../ulib.h"

struct result { u32 cyc, ins, mis, haz, div; };

static void snap(struct perf *p) { perf(p); }

static u32 k_alu(u32 n) {                 /* dependent ALU chain: forwarding */
    u32 x = 1, y = 3;
    for (u32 i = 0; i < n; i++) { x = x + y; y = y ^ (x << 1); x = x - (y >> 3); }
    return x + y;
}
static u32 k_branch(u32 n) {              /* data-dependent, hard-to-predict branches */
    u32 s = 0, lfsr = 0xACE1u;
    for (u32 i = 0; i < n; i++) {
        lfsr = (lfsr >> 1) ^ (-(lfsr & 1u) & 0xB400u);
        if (lfsr & 1) s += i; else s ^= i;
    }
    return s;
}
static u32 k_loop(u32 n) {                /* regular loop: predictor-friendly */
    u32 s = 0;
    for (u32 i = 0; i < n; i++) s += i & 7;
    return s;
}
static u32 k_mem(u32 n) {                 /* load-use heavy (linked walk) */
    u32 buf[64];
    for (u32 i = 0; i < 64; i++) buf[i] = (i * 37 + 11) & 63;
    u32 p = 0, s = 0;
    for (u32 i = 0; i < n; i++) { p = buf[p]; s += p; }
    return s;
}
static u32 k_mul(u32 n) {
    u32 x = 12345, s = 0;
    for (u32 i = 0; i < n; i++) { x = x * 1103515245u + 12345u; s += x >> 16; }
    return s;
}
static u32 k_div(u32 n) {
    u32 s = 0;
    for (u32 i = 1; i <= n; i++) s += 1000000u / i + 1000000u % i;
    return s;
}
extern int fib(int);
static u32 k_call(u32 n) { return (u32)fib((int)n); }

int bench_main(int arg) {
    (void)arg;
    struct { const char *name; u32 (*fn)(u32); u32 n; const char *what; } k[] = {
        { "alu",    k_alu,    400, "dependent ALU ops (forwarding)" },
        { "loop",   k_loop,   400, "counted loop (BTB-friendly)" },
        { "branch", k_branch, 400, "random branches (mispredicts)" },
        { "mem",    k_mem,    400, "pointer chasing (load-use)" },
        { "mul",    k_mul,    400, "multiply (1-cycle)" },
        { "div",    k_div,    100, "divide (iterative, 33 cycles)" },
        { "call",   k_call,    13, "recursive calls (jal/jalr)" },
    };
    printf("kernel   cycles  instret    CPI  mispred  ld-use  div-stall   %s\n", "description");
    u32 tc = 0, ti = 0;
    for (u32 i = 0; i < sizeof k / sizeof k[0]; i++) {
        struct perf a, b;
        snap(&a);
        volatile u32 r = k[i].fn(k[i].n);
        (void)r;
        snap(&b);
        u32 cy = b.cycle_lo - a.cycle_lo, in = b.instret_lo - a.instret_lo;
        tc += cy; ti += in;
        printf("%-6s %8u %8u  ", k[i].name, cy, in);
        print_fixed(cy, in, 2);
        printf("  %7u  %6u  %9u   %s\n", b.mispredicts - a.mispredicts,
               b.hazard_stalls - a.hazard_stalls, b.div_stalls - a.div_stalls, k[i].what);
    }
    printf("total  %8u %8u  ", tc, ti);
    print_fixed(tc, ti, 3);
    printf("   (includes timer interrupts / scheduling)\n");
    return 0;
}
