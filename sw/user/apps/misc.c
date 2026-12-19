/* misc.c -- small demonstration programs */
#include "../ulib.h"

int idle_main(int arg) {
    (void)arg;
    for (;;) __asm__ volatile("wfi");
}

int hello_main(int arg) {
    printf("Hello from user mode! pid=%d arg=%d, my stack is at %p\n", getpid(), arg, (u32)&arg);
    return 0;
}

int fib(int n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }

int fib_main(int n) {
    if (n <= 0) n = 18;
    u32 c0 = rdcycle(), i0 = rdinstret();
    int r = fib(n);
    u32 c = rdcycle() - c0, i = rdinstret() - i0;
    printf("fib(%d) = %d   [%u cycles, %u instructions, CPI ", n, r, c, i);
    print_fixed(c, i, 3);
    printf("]\n");
    return 0;
}

int primes_main(int n) {
    if (n <= 0 || n > 3000) n = 3000;
    u8 sieve[3001];
    u32 c0 = rdcycle();
    memset(sieve, 1, (u32)n + 1);
    sieve[0] = sieve[1] = 0;
    for (int i = 2; i * i <= n; i++)
        if (sieve[i])
            for (int j = i * i; j <= n; j += i) sieve[j] = 0;
    int cnt = 0, last = 0;
    for (int i = 2; i <= n; i++) if (sieve[i]) { cnt++; last = i; }
    printf("%d primes <= %d, largest %d   [%u cycles]\n", cnt, n, last, rdcycle() - c0);
    return 0;
}

int matmul_main(int arg) {
    (void)arg;
    enum { N = 12 };
    int a[N][N], b[N][N], c[N][N];
    for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) { a[i][j] = i + j; b[i][j] = i - j; }
    u32 c0 = rdcycle(), i0 = rdinstret();
    for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) {
            int s = 0;
            for (int k = 0; k < N; k++) s += a[i][k] * b[k][j];
            c[i][j] = s;
        }
    u32 cy = rdcycle() - c0, in = rdinstret() - i0;
    int sum = 0;
    for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) sum += c[i][j];
    printf("matmul %dx%d: checksum %d   [%u cycles, %u instructions, CPI ", N, N, sum, cy, in);
    print_fixed(cy, in, 3);
    printf("]\n");
    return sum == 20592 ? 0 : 1;
}

int spinner_main(int n) {
    if (n <= 0) n = 5;
    for (int i = 1; i <= n; i++) {
        sleep(10);
        printf("[spinner pid %d] tick %d/%d at uptime %u\n", getpid(), i, n, uptime());
    }
    return 0;
}

int hog_main(int n) {
    if (n <= 0) n = 20;
    u32 end = uptime() + (u32)n;
    u32 spins = 0;
    while (uptime() < end) spins++;
    struct ps_entry e[MAX_TASKS + 1];
    int k = ps(e, MAX_TASKS + 1), me = getpid();
    u32 sched = 0;
    for (int i = 0; i < k; i++) if (e[i].pid == me) sched = e[i].switches;
    printf("[hog pid %d] spun for %d ticks (%u uptime() calls); scheduled in %u times while sharing the CPU\n",
           me, n, spins, sched);
    return 0;
}

int consumer_main(int count) {
    int sum = 0;
    for (int i = 0; i < count; i++) {
        int v = (int)recv(0);
        sum += v;
    }
    printf("[consumer pid %d] received %d values, sum = %d\n", getpid(), count, sum);
    send(1, (u32)sum);
    return 0;
}

int prodcons_main(int n) {
    if (n <= 0) n = 20;
    int c = spawn("consumer", n, 0);
    printf("[producer pid %d] started consumer pid %d, sending 1..%d over channel 0\n", getpid(), c, n);
    for (int i = 1; i <= n; i++)
        while (send(0, (u32)i) < 0) yield();           /* channel full: back off */
    int sum = (int)recv(1);
    int expect = n * (n + 1) / 2;
    printf("[producer] consumer reported %d (expected %d) -> %s\n", sum, expect, sum == expect ? "OK" : "WRONG");
    return sum == expect ? 0 : 1;
}

int sysinfo_main(int arg) {
    (void)arg;
    struct sysinfo s;
    sysinfo(&s);
    printf("misa          %p\nhart          %u\nRAM           %u KiB\nkernel end    %p\n",
           s.misa, s.mhartid, s.ram_size / 1024, s.kernel_end);
    printf("tick          %u cycles\nuptime        %u ticks\ntasks created %u\n",
           s.tick_cycles, s.uptime_ticks, s.ntasks);
    printf("ctx switches  %u\nsyscalls      %u\ntimer irqs    %u\nuart irqs     %u\nfaults        %u\n",
           s.ctx_switches, s.syscalls, s.irqs_timer, s.irqs_uart, s.faults);
    return 0;
}
