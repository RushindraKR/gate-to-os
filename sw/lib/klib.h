/* klib.h -- freestanding mini libc shared by the kernel and user programs */
#ifndef KLIB_H
#define KLIB_H
#include "kite.h"
typedef __builtin_va_list va_list;
#define va_start(v, l) __builtin_va_start(v, l)
#define va_end(v)      __builtin_va_end(v)
#define va_arg(v, t)   __builtin_va_arg(v, t)

typedef void (*putc_fn)(void *ctx, char c);
int   vfmt(putc_fn out, void *ctx, const char *fmt, va_list ap);
int   snprintf(char *buf, size_t n, const char *fmt, ...);
void *memset(void *d, int c, size_t n);
void *memcpy(void *d, const void *s, size_t n);
void *memmove(void *d, const void *s, size_t n);
int   memcmp(const void *a, const void *b, size_t n);
size_t strlen(const char *s);
int   strcmp(const char *a, const char *b);
int   strncmp(const char *a, const char *b, size_t n);
char *strncpy(char *d, const char *s, size_t n);
int   atoi(const char *s);
#endif
