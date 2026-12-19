/* crt.c -- user image header: the program table the kernel loads tasks from,
 * and the trampoline every task starts in (U-mode). */
#include "ulib.h"

int sh_main(int), idle_main(int), hello_main(int), primes_main(int), fib_main(int),
    matmul_main(int), bench_main(int), spinner_main(int), hog_main(int),
    prodcons_main(int), consumer_main(int), attack_main(int), sysinfo_main(int);

static const struct app apps[] = {
    { "sh",       sh_main,       "the shell" },
    { "idle",     idle_main,     "idle loop (pid 0)" },
    { "hello",    hello_main,    "hello world from user mode" },
    { "primes",   primes_main,   "sieve of Eratosthenes up to N (default 3000)" },
    { "fib",      fib_main,      "recursive Fibonacci(N) (default 18)" },
    { "matmul",   matmul_main,   "12x12 integer matrix multiply" },
    { "bench",    bench_main,    "CPU micro-benchmarks with CPI + pipeline counters" },
    { "spinner",  spinner_main,  "background task: prints every N ticks" },
    { "hog",      hog_main,      "CPU hog for N ticks (shows preemption)" },
    { "prodcons", prodcons_main, "producer/consumer over kernel channels" },
    { "consumer", consumer_main, "(spawned by prodcons)" },
    { "attack",   attack_main,   "tries to break isolation; the kernel must stop it" },
    { "sysinfo",  sysinfo_main,  "kernel statistics" },
};

static void task_start(int (*fn)(int), int arg) { exit(fn(arg)); }

__attribute__((section(".apptable"), used))
const struct app_table __app_table = {
    APP_MAGIC, task_start, sizeof apps / sizeof apps[0], apps
};
