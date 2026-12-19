/* klib.c -- printf-style formatting and string routines (no libc) */
#include "klib.h"

static void out_num(putc_fn out, void *ctx, u32 v, int base, int neg, int width,
                    char pad, int upper, int *n) {
    char buf[12];
    const char *dig = upper ? "0123456789ABCDEF" : "0123456789abcdef";
    int i = 0;
    do { buf[i++] = dig[v % base]; v /= base; } while (v);
    if (neg) {
        if (pad == '0') { out(ctx, '-'); (*n)++; width--; }
        else buf[i++] = '-';
    }
    for (int w = i; w < width; w++) { out(ctx, pad); (*n)++; }
    while (i) { out(ctx, buf[--i]); (*n)++; }
}

int vfmt(putc_fn out, void *ctx, const char *f, va_list ap) {
    int n = 0;
    for (; *f; f++) {
        if (*f != '%') { out(ctx, *f); n++; continue; }
        f++;
        char pad = ' ';
        int left = 0, width = 0;
        if (*f == '-') { left = 1; f++; }
        if (*f == '0') { pad = '0'; f++; }
        while (*f >= '0' && *f <= '9') width = width * 10 + (*f++ - '0');
        switch (*f) {
        case 'd': { i32 v = va_arg(ap, i32);
                    out_num(out, ctx, v < 0 ? -(u32)v : (u32)v, 10, v < 0, width, pad, 0, &n); break; }
        case 'u': out_num(out, ctx, va_arg(ap, u32), 10, 0, width, pad, 0, &n); break;
        case 'x': out_num(out, ctx, va_arg(ap, u32), 16, 0, width, pad, 0, &n); break;
        case 'X': out_num(out, ctx, va_arg(ap, u32), 16, 0, width, pad, 1, &n); break;
        case 'p': out(ctx, '0'); out(ctx, 'x'); n += 2;
                  out_num(out, ctx, va_arg(ap, u32), 16, 0, 8, '0', 0, &n); break;
        case 'c': out(ctx, (char)va_arg(ap, int)); n++; break;
        case 's': {
            const char *s = va_arg(ap, const char *);
            if (!s) s = "(null)";
            int len = (int)strlen(s);
            if (!left) for (int w = len; w < width; w++) { out(ctx, ' '); n++; }
            while (*s) { out(ctx, *s++); n++; }
            if (left) for (int w = len; w < width; w++) { out(ctx, ' '); n++; }
            break;
        }
        case '%': out(ctx, '%'); n++; break;
        default:  out(ctx, '%'); out(ctx, *f); n += 2; break;
        }
    }
    return n;
}

struct sbuf { char *p; size_t left; };
static void sb_put(void *ctx, char c) {
    struct sbuf *b = ctx;
    if (b->left > 1) { *b->p++ = c; b->left--; }
}
int snprintf(char *buf, size_t n, const char *fmt, ...) {
    struct sbuf b = { buf, n };
    va_list ap;
    va_start(ap, fmt);
    int r = vfmt(sb_put, &b, fmt, ap);
    va_end(ap);
    if (n) *b.p = 0;
    return r;
}

void *memset(void *d, int c, size_t n) {
    u8 *p = d;
    while (n--) *p++ = (u8)c;
    return d;
}
void *memcpy(void *d, const void *s, size_t n) {
    u8 *a = d; const u8 *b = s;
    while (n--) *a++ = *b++;
    return d;
}
void *memmove(void *d, const void *s, size_t n) {
    u8 *a = d; const u8 *b = s;
    if (a < b) while (n--) *a++ = *b++;
    else { a += n; b += n; while (n--) *--a = *--b; }
    return d;
}
int memcmp(const void *a, const void *b, size_t n) {
    const u8 *x = a, *y = b;
    for (; n; n--, x++, y++) if (*x != *y) return *x - *y;
    return 0;
}
size_t strlen(const char *s) { size_t n = 0; while (s[n]) n++; return n; }
int strcmp(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return (u8)*a - (u8)*b;
}
int strncmp(const char *a, const char *b, size_t n) {
    for (; n; n--, a++, b++) {
        if (*a != *b) return (u8)*a - (u8)*b;
        if (!*a) return 0;
    }
    return 0;
}
char *strncpy(char *d, const char *s, size_t n) {
    size_t i = 0;
    for (; i < n && s[i]; i++) d[i] = s[i];
    for (; i < n; i++) d[i] = 0;
    return d;
}
int atoi(const char *s) {
    int v = 0, neg = 0;
    while (*s == ' ') s++;
    if (*s == '-') { neg = 1; s++; }
    while (*s >= '0' && *s <= '9') v = v * 10 + (*s++ - '0');
    return neg ? -v : v;
}
