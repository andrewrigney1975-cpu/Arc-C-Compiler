#pragma once
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <wctype.h>
#define WCHAR_MIN 0
#define WCHAR_MAX 65535
#ifndef __ARCCC_MBSTATE
#define __ARCCC_MBSTATE
typedef struct { unsigned long part; unsigned short byte, state; } mbstate_t;
#endif
struct tm;
wint_t btowc(int);
wint_t fgetwc(FILE *);
wchar_t *fgetws(wchar_t *restrict, int, FILE *restrict);
wint_t fputwc(wchar_t, FILE *);
int fputws(const wchar_t *restrict, FILE *restrict);
int fwprintf(FILE *restrict, const wchar_t *restrict, ...);
int fwscanf(FILE *restrict, const wchar_t *restrict, ...);
wint_t getwc(FILE *);
wint_t getwchar(void);
size_t mbrlen(const char *restrict, size_t, mbstate_t *restrict);
size_t mbrtowc(wchar_t *restrict, const char *restrict, size_t, mbstate_t *restrict);
size_t mbsrtowcs(wchar_t *restrict, const char **restrict, size_t, mbstate_t *restrict);
wint_t putwc(wchar_t, FILE *);
wint_t putwchar(wchar_t);
int swscanf(const wchar_t *restrict, const wchar_t *restrict, ...);
wint_t ungetwc(wint_t, FILE *);
int vfwprintf(FILE *restrict, const wchar_t *restrict, va_list);
int vwprintf(const wchar_t *restrict, va_list);
size_t wcrtomb(char *restrict, wchar_t, mbstate_t *restrict);
wchar_t *wcscat(wchar_t *restrict, const wchar_t *restrict);
wchar_t *wcschr(const wchar_t *, wchar_t);
int wcscmp(const wchar_t *, const wchar_t *);
int wcscoll(const wchar_t *, const wchar_t *);
wchar_t *wcscpy(wchar_t *restrict, const wchar_t *restrict);
size_t wcscspn(const wchar_t *, const wchar_t *);
size_t wcsftime(wchar_t *restrict, size_t, const wchar_t *restrict, const struct tm *restrict);
size_t wcslen(const wchar_t *);
wchar_t *wcsncat(wchar_t *restrict, const wchar_t *restrict, size_t);
int wcsncmp(const wchar_t *, const wchar_t *, size_t);
wchar_t *wcsncpy(wchar_t *restrict, const wchar_t *restrict, size_t);
wchar_t *wcspbrk(const wchar_t *, const wchar_t *);
wchar_t *wcsrchr(const wchar_t *, wchar_t);
size_t wcsrtombs(char *restrict, const wchar_t **restrict, size_t, mbstate_t *restrict);
size_t wcsspn(const wchar_t *, const wchar_t *);
wchar_t *wcsstr(const wchar_t *, const wchar_t *);
double wcstod(const wchar_t *restrict, wchar_t **restrict);
long wcstol(const wchar_t *restrict, wchar_t **restrict, int);
unsigned long wcstoul(const wchar_t *restrict, wchar_t **restrict, int);
size_t wcsxfrm(wchar_t *restrict, const wchar_t *restrict, size_t);
int wctob(wint_t);
int wprintf(const wchar_t *restrict, ...);
int wscanf(const wchar_t *restrict, ...);

// Strings can hold all numbers that these return, so the DLL's errors are those of the functions it has.
long long _wcstoi64(const wchar_t *, wchar_t **, int);
unsigned long long _wcstoui64(const wchar_t *, wchar_t **, int);
float wcstof(const wchar_t *restrict, wchar_t **restrict);
static long double wcstold(const wchar_t *restrict s, wchar_t **restrict end) { return wcstod(s, end); }
static long long wcstoll(const wchar_t *restrict s, wchar_t **restrict end, int base) { return _wcstoi64(s, end, base); }
static unsigned long long wcstoull(const wchar_t *restrict s, wchar_t **restrict end, int base) { return _wcstoui64(s, end, base); }
// The DLL's own swprintf has no size.
int _vsnwprintf(wchar_t *, size_t, const wchar_t *, va_list);
static int vswprintf(wchar_t *restrict to, size_t size, const wchar_t *restrict format, va_list args) {
    int n = size ? _vsnwprintf(to, size, format, args) : -1;
    if (n >= 0 && (size_t)n < size) return n;
    if (size) to[size - 1] = 0;
    return -1;
}
static int swprintf(wchar_t *restrict to, size_t size, const wchar_t *restrict format, ...) {
    va_list args;
    va_start(args, format);
    return vswprintf(to, size, format, args);
}
// The arguments of scanf are all pointers, so they can be passed on one by one.
static int __arccc_wtargets(const wchar_t *f, va_list args, void **to) {
    int n = 0;
    while (*f) {
        if (*f++ != '%') continue;
        if (*f == '%') { f++; continue; }
        int skip = *f == '*';
        while (*f == '*' || (*f >= '0' && *f <= '9') || *f == 'h' || *f == 'l' || *f == 'j' || *f == 'z' || *f == 't' || *f == 'L') f++;
        if (*f == '[') { f += f[1] == '^'; if (*++f == ']') f++; while (*f && *f != ']') f++; }
        if (!*f++) break;
        if (!skip) { if (n == 24) return -1; to[n++] = va_arg(args, void *); }
    }
    return n;
}
#define __ARCCC_24(a) a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9], a[10], a[11], a[12], a[13], a[14], a[15], a[16], a[17], a[18], a[19], a[20], a[21], a[22], a[23]
static int vfwscanf(FILE *restrict file, const wchar_t *restrict format, va_list args) {
    void *a[24] = {0};
    return __arccc_wtargets(format, args, a) < 0 ? -1 : fwscanf(file, format, __ARCCC_24(a));
}
static int vswscanf(const wchar_t *restrict from, const wchar_t *restrict format, va_list args) {
    void *a[24] = {0};
    return __arccc_wtargets(format, args, a) < 0 ? -1 : swscanf(from, format, __ARCCC_24(a));
}
static int vwscanf(const wchar_t *restrict format, va_list args) { return vfwscanf(stdin, format, args); }
static int fwide(FILE *file, int mode) { return (mode > 0) - (mode < 0); } // streams here take both kinds of text
static int mbsinit(const mbstate_t *s) { return !s || !s->part; }
static wchar_t *wcstok(wchar_t *restrict s, const wchar_t *restrict set, wchar_t **restrict next) {
    if (!s) s = *next;
    if (!s) return 0;
    s += wcsspn(s, set);
    if (!*s) return *next = 0;
    wchar_t *end = s + wcscspn(s, set);
    *next = *end ? end + 1 : 0;
    *end = 0;
    return s;
}
static wchar_t *wmemchr(const wchar_t *s, wchar_t c, size_t n) { for (; n--; s++) if (*s == c) return (wchar_t *)s; return 0; }
static int wmemcmp(const wchar_t *a, const wchar_t *b, size_t n) { for (; n--; a++, b++) if (*a != *b) return *a < *b ? -1 : 1; return 0; }
static wchar_t *wmemcpy(wchar_t *restrict to, const wchar_t *restrict from, size_t n) { for (size_t i = 0; i < n; i++) to[i] = from[i]; return to; }
static wchar_t *wmemmove(wchar_t *to, const wchar_t *from, size_t n) {
    if (to < from) for (size_t i = 0; i < n; i++) to[i] = from[i];
    else while (n--) to[n] = from[n];
    return to;
}
static wchar_t *wmemset(wchar_t *to, wchar_t c, size_t n) { for (size_t i = 0; i < n; i++) to[i] = c; return to; }
#if __STDC_VERSION__ >= 202311L
#define __STDC_VERSION_WCHAR_H__ 202311L
int *_errno(void);
// Binary numbers, which the DLL does not know. Returns where the digits after 0b start, or 0.
static const wchar_t *__arccc_wbits(const wchar_t *s, int base, int *minus) {
    if (base && base != 2) return 0;
    while (*s == ' ' || (*s >= 9 && *s <= 13)) s++;
    *minus = *s == '-';
    if (*s == '-' || *s == '+') s++;
    return *s == '0' && (s[1] | 32) == 'b' && (s[2] == '0' || s[2] == '1') ? s + 2 : 0;
}
static unsigned long long __arccc_wstrbin(const wchar_t *p, wchar_t **end, int minus, unsigned long long most, unsigned long long least, int wraps) {
    unsigned long long v = 0;
    int over = 0;
    for (; *p == '0' || *p == '1'; p++) { over |= v >> 63; v = v * 2 + (*p - '0'); }
    if (end) *end = (wchar_t *)p;
    if (over || v > (minus ? least : most)) { *_errno() = 34; return minus && !wraps ? -least : most; }
    return minus ? -v : v;
}
static long __arccc_wcstol(const wchar_t *restrict s, wchar_t **restrict end, int base) {
    int minus;
    const wchar_t *p = __arccc_wbits(s, base, &minus);
    return p ? (long)__arccc_wstrbin(p, end, minus, 0x7fffffff, 0x80000000, 0) : wcstol(s, end, base);
}
static unsigned long __arccc_wcstoul(const wchar_t *restrict s, wchar_t **restrict end, int base) {
    int minus;
    const wchar_t *p = __arccc_wbits(s, base, &minus);
    return p ? (unsigned long)__arccc_wstrbin(p, end, minus, 0xffffffff, 0xffffffff, 1) : wcstoul(s, end, base);
}
static long long __arccc_wcstoll(const wchar_t *restrict s, wchar_t **restrict end, int base) {
    int minus;
    const wchar_t *p = __arccc_wbits(s, base, &minus);
    return p ? (long long)__arccc_wstrbin(p, end, minus, 0x7fffffffffffffff, 0x8000000000000000, 0) : wcstoll(s, end, base);
}
static unsigned long long __arccc_wcstoull(const wchar_t *restrict s, wchar_t **restrict end, int base) {
    int minus;
    const wchar_t *p = __arccc_wbits(s, base, &minus);
    return p ? __arccc_wstrbin(p, end, minus, 0xffffffffffffffff, 0xffffffffffffffff, 1) : wcstoull(s, end, base);
}
#define wcstol __arccc_wcstol
#define wcstoul __arccc_wcstoul
#define wcstoll __arccc_wcstoll
#define wcstoull __arccc_wcstoull
#endif
