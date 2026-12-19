/* ulib.c -- user-space stdio on top of the write/read system calls */
#include "ulib.h"

struct obuf { char b[96]; int n; };
static void ob_put(void *ctx, char c) {
    struct obuf *o = ctx;
    if (c == '\n') { if (o->n == (int)sizeof o->b) { write(1, o->b, o->n); o->n = 0; } o->b[o->n++] = '\r'; }
    if (o->n == (int)sizeof o->b) { write(1, o->b, o->n); o->n = 0; }
    o->b[o->n++] = c;
}

int printf(const char *fmt, ...) {
    struct obuf o;
    o.n = 0;
    va_list ap;
    va_start(ap, fmt);
    int r = vfmt(ob_put, &o, fmt, ap);
    va_end(ap);
    if (o.n) write(1, o.b, o.n);
    return r;
}

int puts(const char *s) { return printf("%s\n", s); }

/* line editor: echo, backspace, Ctrl-U */
int getline(char *buf, int max) {
    int n = 0;
    for (;;) {
        char c;
        if (read(0, &c, 1) != 1) continue;
        if (c == '\r' || c == '\n') { write(1, "\r\n", 2); break; }
        if ((c == 8 || c == 127)) {
            if (n > 0) { n--; write(1, "\b \b", 3); }
            continue;
        }
        if (c == 21) { while (n > 0) { n--; write(1, "\b \b", 3); } continue; }
        if (c < 32 || n >= max - 1) continue;
        buf[n++] = c;
        write(1, &c, 1);
    }
    buf[n] = 0;
    return n;
}

void print_fixed(u32 num, u32 den, int decimals) {
    u32 ip = num / den, rem = num % den;
    printf("%u.", ip);
    for (int i = 0; i < decimals; i++) {
        rem *= 10;
        printf("%u", rem / den);
        rem %= den;
    }
}
