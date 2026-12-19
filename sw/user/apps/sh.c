/* sh.c -- the KiteOS shell (runs in U-mode like every other program) */
#include "../ulib.h"

static int split(char *s, char **argv, int max) {
    int n = 0;
    while (*s && n < max) {
        while (*s == ' ') *s++ = 0;
        if (!*s) break;
        argv[n++] = s;
        while (*s && *s != ' ') s++;
    }
    return n;
}

static void cmd_ps(void) {
    struct ps_entry e[MAX_TASKS + 1];
    int n = ps(e, MAX_TASKS + 1);
    printf("  PID  PPID  STATE    WAIT   SLOT  TICKS  SCHED  NAME\n");
    for (int i = 0; i < n; i++)
        printf("  %3d  %4d  %-7s  %-5s  %4d  %5u  %5u  %s\n", e[i].pid, e[i].ppid,
               e[i].state == T_READY ? "ready" : e[i].state == T_RUNNING ? "run" :
               e[i].state == T_SLEEPING ? "sleep" : e[i].state == T_BLOCKED ? "blocked" : "?",
               e[i].wait, e[i].slot, e[i].ticks, e[i].switches, e[i].name);
}

static void cmd_help(void) {
    printf("builtins: help ps apps run <prog> [arg] [&]  kill <pid>  uptime  perf  echo  halt\n");
    printf("any program name runs it directly, e.g. 'primes 2000' or 'spinner 5 &'\n");
}

static void cmd_apps(void) {
    for (u32 i = 0; i < __app_table.count; i++)
        printf("  %-10s %s\n", __app_table.apps[i].name, __app_table.apps[i].help);
}

static void cmd_perf(void) {
    struct perf p;
    perf(&p);
    printf("mcycle      %u\nminstret    %u\nCPI         ", p.cycle_lo, p.instret_lo);
    print_fixed(p.cycle_lo, p.instret_lo, 3);
    printf("\nmispredicts %u   load-use stalls %u   divider stalls %u\n",
           p.mispredicts, p.hazard_stalls, p.div_stalls);
}

static void run(char **argv, int argc) {
    int bg = 0;
    if (argc > 1 && !strcmp(argv[argc - 1], "&")) { bg = 1; argc--; }
    int arg = argc > 1 ? atoi(argv[1]) : 0;
    int r = spawn(argv[0], arg, bg ? 0 : SPAWN_WAIT);
    if (bg) {
        if (r > 0) printf("[%d] %s started in background\n", r, argv[0]);
        else printf("sh: cannot start %s\n", argv[0]);
    } else if (r == -1) {
        printf("sh: %s: no such program (try 'apps')\n", argv[0]);
    } else if (r == -2) {
        printf("sh: out of task slots\n");
    } else if (r != 0) {
        printf("[%s exited with status %d]\n", argv[0], r);
    }
}

int sh_main(int arg) {
    (void)arg;
    char line[80];
    char *argv[8];
    printf("KiteOS shell. Type 'help'.\n");
    for (;;) {
        printf("kite$ ");
        getline(line, sizeof line);
        int argc = split(line, argv, 8);
        if (!argc) continue;
        char *c = argv[0];
        if (!strcmp(c, "help")) cmd_help();
        else if (!strcmp(c, "ps")) cmd_ps();
        else if (!strcmp(c, "apps")) cmd_apps();
        else if (!strcmp(c, "uptime")) printf("up %u ticks\n", uptime());
        else if (!strcmp(c, "perf")) cmd_perf();
        else if (!strcmp(c, "echo")) {
            for (int i = 1; i < argc; i++) printf("%s%s", argv[i], i + 1 < argc ? " " : "");
            printf("\n");
        }
        else if (!strcmp(c, "kill")) {
            if (argc < 2 || kill(atoi(argv[1])) < 0) printf("kill: no such process\n");
        }
        else if (!strcmp(c, "halt")) { printf("bye\n"); halt(0); }
        else if (!strcmp(c, "run") && argc > 1) run(argv + 1, argc - 1);
        else run(argv, argc);
    }
}
