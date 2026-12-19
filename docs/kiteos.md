# KiteOS

A preemptive multitasking kernel for the Kite SoC. Kernel: `sw/kernel/` (M-mode).
User library and programs: `sw/user/`, `sw/lib/` (U-mode). ABI header shared by both:
`sw/include/kite.h`.

## Design rules

1. The kernel runs only inside traps (non-reentrant, interrupts masked, one 4 KiB stack).
2. Every program, including the shell and the idle loop, is a U-mode task.
3. A task may execute and read the shared user image (UX window) and read/write its own
   4 KiB slot (UD window) and nothing else; the CPU enforces this, the kernel reprograms
   the UD window on every switch.
4. User programs have no writable globals (the user linker script asserts it).

![memory map](img/fig_memmap.png)

## Boot

`start.S` sets the kernel stack, clears `.bss`, installs `trap_entry` in `mtvec` and calls
`kmain`, which prints the banner, checks the user image magic (`"KITE"` at 0x80010000),
creates the idle task and the shell, sets the UX window, arms the timer, enables MTI/MEI/MSI,
sets `mstatus.MPP = U, MPIE = 1` and enters the first task through `trap_return`.

## Trap path

```
U-mode task --trap--> trap_entry: csrrw sp, mscratch, sp      (sp = &task->tf)
                                  save x1..x31, mepc -> tf
                                  sp = kernel stack
                                  a0 = trap_handler(tf)        (C: dispatch, maybe schedule)
                      trap_return: mscratch = a0, restore regs from a0, mret
```

## Scheduler

Round-robin over 8 task slots; idle (pid 0) runs when nothing is ready. Timer tick =
`TICK_CYCLES` (20,000 cycles = 1 ms at 20 MHz; `make -C sw TICK=...`).

![task states](img/tasks.png)

## System calls (`a7` = number, `a0..a2` = arguments, result in `a0`)

| # | Name | Semantics |
|---|---|---|
| 0 | exit(code) | terminate; a parent blocked on this pid receives `code` |
| 1 | write(fd, buf, n) | fd 1/2 to UART; `buf` must be inside the caller's windows (-14 otherwise) |
| 2 | read(fd, buf, n) | fd 0; blocks until at least one byte arrived (UART RX interrupt) |
| 3 | yield() | give up the CPU |
| 4 | sleep(ticks) | block for `ticks` timer ticks |
| 5 | getpid() | |
| 6 | uptime() | ticks since boot |
| 7 | spawn(name, arg, flags) | start program `name` with `arg`; `SPAWN_WAIT` blocks until it exits and returns its status |
| 8 | wait(pid) | block until `pid` exits |
| 9 | kill(pid) | terminate a task (status -9) |
| 10 | ps(buf, max) | fill `struct ps_entry[]` |
| 11 | send(chan, word) | channels 0-3, 8-word queues; hands the word straight to a blocked receiver; -11 when full |
| 12 | recv(chan) | blocks while empty |
| 13 | sysinfo(buf) | `struct sysinfo` statistics |
| 14 | apps() | number of programs in the user image |
| 15 | halt(code) | print statistics, end simulation with `code` |
| 16 | perf(buf) | machine counters: mcycle, minstret, mispredicts, stalls |

Faulting tasks are killed with status `-(100 + mcause)`.

## Programs

`sh`, `idle`, `hello`, `primes`, `fib`, `matmul`, `bench`, `spinner`, `hog`, `prodcons`,
`consumer`, `attack`, `sysinfo`. Run `apps` in the shell for the list; any program name runs
it (`primes 2000`), `&` runs it in the background.

## Building

```bash
make -C sw            # -> build/sw/kiteos.hex (kernel @0x80000000 + user image @0x80010000)
```
