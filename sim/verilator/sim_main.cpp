// =============================================================================
// sim_main.cpp -- Verilator harness for the Kite SoC ("the virtual board")
// -----------------------------------------------------------------------------
// Runs the cycle-accurate RTL at several MHz of simulated clock and acts as a
// serial terminal on the UART pins (bit-level 8N1 decode / encode).
//
//   ./Vkite_soc +firmware=<hex> [options]
//     --max-cycles N      stop after N cycles (default 200M)
//     --script FILE       type the lines of FILE into the UART; each line is
//                         sent only after the prompt (--prompt) appears
//     --prompt STR        prompt to wait for in script mode (default "$ ")
//     --interactive       forward stdin to the UART (raw terminal)
//     --vcd FILE          dump a waveform; --vcd-start/--vcd-cycles to window
//     --log FILE          copy all UART output to FILE
// Exit status = program exit code (SYSCON) or 2 on timeout.
// =============================================================================
#include <verilated.h>
#include "Vkite_soc.h"
#if VM_TRACE
#include <verilated_vcd_c.h>
#endif
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <string>
#include <vector>
#include <chrono>
#include <termios.h>
#include <unistd.h>
#include <fcntl.h>

#ifndef UART_DIV
#define UART_DIV 8
#endif

static struct termios g_old_tio;
static bool g_raw = false;
static void restore_tty() { if (g_raw) tcsetattr(0, TCSANOW, &g_old_tio); }

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    uint64_t max_cycles = 200000000ULL;
    std::string script, prompt = "$ ", vcd, logf;
    uint64_t vcd_start = 0, vcd_cycles = 200000;
    bool interactive = false;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&](void) -> std::string { return (i + 1 < argc) ? argv[++i] : ""; };
        if (a == "--max-cycles") max_cycles = std::stoull(next());
        else if (a == "--script") script = next();
        else if (a == "--prompt") prompt = next();
        else if (a == "--interactive") interactive = true;
        else if (a == "--vcd") vcd = next();
        else if (a == "--vcd-start") vcd_start = std::stoull(next());
        else if (a == "--vcd-cycles") vcd_cycles = std::stoull(next());
        else if (a == "--log") logf = next();
    }

    std::deque<std::string> lines;
    if (!script.empty()) {
        std::ifstream f(script);
        std::string l;
        while (std::getline(f, l)) lines.push_back(l + "\r");
    }
    FILE* log = logf.empty() ? nullptr : fopen(logf.c_str(), "w");

    if (interactive && isatty(0)) {
        struct termios t;
        tcgetattr(0, &g_old_tio);
        t = g_old_tio;
        t.c_lflag &= ~(ICANON | ECHO);
        tcsetattr(0, TCSANOW, &t);
        g_raw = true;
        atexit(restore_tty);
    }
    if (interactive) fcntl(0, F_SETFL, fcntl(0, F_GETFL) | O_NONBLOCK);

    auto* top = new Vkite_soc;
#if VM_TRACE
    VerilatedVcdC* tfp = nullptr;
    if (!vcd.empty()) {
        Verilated::traceEverOn(true);
        tfp = new VerilatedVcdC;
        top->trace(tfp, 99);
        tfp->open(vcd.c_str());
    }
#endif

    top->uart_rx = 1;
    top->switches = 0x5A;
    top->rst = 1;
    uint64_t cyc = 0, retired = 0;

    // UART TX decoder state
    int rx_state = 0, rx_cnt = 0, rx_bit = 0, rx_byte = 0;
    std::string out_window;            // recent output for prompt matching
    // UART RX driver state
    std::deque<uint8_t> tx_q;
    int tx_cnt = 0, tx_bit = -1, tx_byte = 0;
    bool waiting_prompt = true;
    uint64_t idle_since = 0;

    auto t0 = std::chrono::steady_clock::now();
    int exit_code = 2;

    while (!Verilated::gotFinish() && cyc < max_cycles) {
        if (cyc == 10) top->rst = 0;
        top->clk = 0; top->eval();
#if VM_TRACE
        if (tfp && cyc >= vcd_start && cyc < vcd_start + vcd_cycles) tfp->dump(cyc * 10);
#endif
        top->clk = 1; top->eval();
#if VM_TRACE
        if (tfp && cyc >= vcd_start && cyc < vcd_start + vcd_cycles) tfp->dump(cyc * 10 + 5);
#endif
        cyc++;
        if (top->trace_valid) retired++;

        // ---- decode TX pin ----
        int tx = top->uart_tx;
        switch (rx_state) {
            case 0: if (!tx) { rx_state = 1; rx_cnt = UART_DIV + UART_DIV / 2; rx_bit = 0; rx_byte = 0; } break;
            case 1:
                if (--rx_cnt == 0) {
                    rx_byte |= tx << rx_bit;
                    rx_cnt = UART_DIV;
                    if (++rx_bit == 8) rx_state = 2;
                }
                break;
            case 2:
                if (--rx_cnt == 0) {
                    char c = (char)rx_byte;
                    putchar(c); fflush(stdout);
                    if (log) { fputc(c, log); fflush(log); }
                    out_window += c;
                    if (out_window.size() > 256) out_window.erase(0, 128);
                    idle_since = cyc;
                    rx_state = 0;
                }
                break;
        }

        // ---- feed script / stdin ----
        if (!lines.empty() && tx_q.empty() && tx_bit < 0) {
            bool ready = out_window.size() >= prompt.size() &&
                         out_window.compare(out_window.size() - prompt.size(), prompt.size(), prompt) == 0;
            if (ready && cyc - idle_since > 2000) {
                for (char c : lines.front()) tx_q.push_back((uint8_t)c);
                lines.pop_front();
                out_window.clear();
            }
        }
        if (interactive && (cyc & 0x3FFF) == 0) {
            char c;
            while (read(0, &c, 1) == 1) tx_q.push_back((uint8_t)(c == '\n' ? '\r' : c));
        }

        // ---- drive RX pin (8N1) ----
        if (tx_bit < 0 && !tx_q.empty()) {
            tx_byte = tx_q.front(); tx_q.pop_front();
            tx_bit = 0; tx_cnt = UART_DIV; top->uart_rx = 0;     // start bit
        } else if (tx_bit >= 0) {
            if (--tx_cnt == 0) {
                tx_cnt = UART_DIV;
                if (tx_bit < 8)       { top->uart_rx = (tx_byte >> tx_bit) & 1; tx_bit++; }
                else if (tx_bit == 8) { top->uart_rx = 1; tx_bit++; }         // stop bit
                else if (tx_bit < 12) { tx_bit++; }                            // idle gap
                else                  { tx_bit = -1; }
            }
        }

        if (top->sim_exit) { exit_code = (int)top->sim_exit_code; break; }
    }
    double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    fprintf(stderr, "\n[verilator] %s after %llu cycles, %llu instructions (CPI %.3f), "
                    "%.2f s wall, %.2f MHz simulated\n",
            exit_code == 2 ? "TIMEOUT" : (exit_code == 0 ? "exit 0" : "exit !=0"),
            (unsigned long long)cyc, (unsigned long long)retired,
            retired ? (double)cyc / retired : 0.0, secs, cyc / secs / 1e6);
#if VM_TRACE
    if (tfp) tfp->close();
#endif
    if (log) fclose(log);
    top->final();
    delete top;
    return exit_code;
}
