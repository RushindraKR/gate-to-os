/* console.c -- UART console: polled transmit, interrupt-driven receive */
#include "kernel.h"

#define RXBUF 256
static u8  rxbuf[RXBUF];
static u32 rx_head, rx_tail;

void kputc(char c) {
    if (c == '\n') kputc('\r');
    while (UART_STATUS & UART_TX_FULL) ;
    UART_TX = (u8)c;
}

void kputs(const char *s) { while (*s) kputc(*s++); }

static void kputc_cb(void *ctx, char c) { (void)ctx; kputc(c); }

int kprintf(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    int n = vfmt(kputc_cb, NULL, fmt, ap);
    va_end(ap);
    return n;
}

void uart_init(void) {
    rx_head = rx_tail = 0;
    UART_CTRL = 1;                      /* RX interrupt enable */
}

/* external interrupt: drain the hardware FIFO into the software ring */
void uart_isr(void) {
    for (;;) {
        u32 v = UART_RX;
        if (v & 0x80000000u) break;     /* FIFO empty */
        if (rx_head - rx_tail < RXBUF) rxbuf[rx_head++ % RXBUF] = (u8)v;
    }
    stats.irqs_uart++;
    deliver_input();
}

int rx_count(void) { return (int)(rx_head - rx_tail); }
int rx_pop(void)   { return rx_head == rx_tail ? -1 : rxbuf[rx_tail++ % RXBUF]; }
