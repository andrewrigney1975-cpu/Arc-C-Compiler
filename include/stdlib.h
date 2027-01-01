#pragma once
#include <stddef.h>
#define EXIT_SUCCESS 0
#define EXIT_FAILURE 1
#define RAND_MAX 32767
#define MB_CUR_MAX 1
typedef struct { int quot, rem; } div_t;
typedef struct { long quot, rem; } ldiv_t;
typedef struct { long long quot, rem; } lldiv_t;
void abort(void);
int abs(int);
int atexit(void (*)(void));
double atof(const char *);
int atoi(const char *);
long atol(const char *);
long long atoll(const char *);
void *bsearch(const void *, const void *, size_t, size_t, int (*)(const void *, const void *));
void *calloc(size_t, size_t);
div_t div(int, int);
void exit(int);
void _Exit(int);
void free(void *);
char *getenv(const char *);
long labs(long);
ldiv_t ldiv(long, long);
long long llabs(long long);
lldiv_t lldiv(long long, long long);
void *malloc(size_t);
int mblen(const char *, size_t);
size_t mbstowcs(wchar_t *restrict, const char *restrict, size_t);
int mbtowc(wchar_t *restrict, const char *restrict, size_t);
void qsort(void *, size_t, size_t, int (*)(const void *, const void *));
int rand(void);
void *realloc(void *, size_t);
void srand(unsigned);
double strtod(const char *restrict, char **restrict);
float strtof(const char *restrict, char **restrict);
long double strtold(const char *restrict, char **restrict);
long strtol(const char *restrict, char **restrict, int);
unsigned long strtoul(const char *restrict, char **restrict, int);
int system(const char *);
size_t wcstombs(char *restrict, const wchar_t *restrict, size_t);
int wctomb(char *, wchar_t);
// From the DLL that errno belongs to.
long long _strtoi64(const char *, char **, int);
unsigned long long _strtoui64(const char *, char **, int);
static long long strtoll(const char *restrict s, char **restrict end, int base) { return _strtoi64(s, end, base); }
static unsigned long long strtoull(const char *restrict s, char **restrict end, int base) { return _strtoui64(s, end, base); }
#if __STDC_VERSION__ >= 201112L
static void (*__arccc_quick[32])(void);
static int __arccc_quicks;
static int at_quick_exit(void (*f)(void)) { return __arccc_quicks == 32 ? 1 : (__arccc_quick[__arccc_quicks++] = f, 0); } // one list for each source file
static void quick_exit(int code) { while (__arccc_quicks) __arccc_quick[--__arccc_quicks](); _Exit(code); }
// malloc aligns to 16 bytes. `free` could not release anything aligned to more, so that fails.
static void *aligned_alloc(size_t align, size_t size) { return align <= 16 ? malloc(size) : 0; }
#endif
#if __STDC_VERSION__ >= 202311L
#define __STDC_VERSION_STDLIB_H__ 202311L
int _vsnprintf(char *, size_t, const char *, char *);
int _vscprintf(const char *, char *);
static void free_sized(void *p, size_t size) { free(p); }
static void free_aligned_sized(void *p, size_t align, size_t size) { free(p); }
static size_t memalignment(const void *p) { return (size_t)p & -(size_t)p; }
static int strfromd(char *restrict to, size_t size, const char *restrict format, double x) {
    const char *p = format; // only "%", a precision, and one of aefgAEFG
    if (*p++ == '%' && *p == '.') while (*++p >= '0' && *p <= '9') {}
    if (*format != '%' || !((*p | 32) == 'a' || ((*p | 32) >= 'e' && (*p | 32) <= 'g')) || p[1]) { if (size) *to = 0; return -1; }
    if (size) { _vsnprintf(to, size, format, (char *)&x); to[size - 1] = 0; }
    return _vscprintf(format, (char *)&x);
}
static int strfromf(char *restrict to, size_t size, const char *restrict format, float x) { return strfromd(to, size, format, x); }
static int strfroml(char *restrict to, size_t size, const char *restrict format, long double x) { return strfromd(to, size, format, (double)x); }
int *_errno(void);
// Binary numbers, which the DLL does not know. Returns where the digits after 0b start, or 0.
static const char *__arccc_strbits(const char *s, int base, int *minus) {
    if (base && base != 2) return 0;
    while (*s == ' ' || (*s >= 9 && *s <= 13)) s++;
    *minus = *s == '-';
    if (*s == '-' || *s == '+') s++;
    return *s == '0' && (s[1] | 32) == 'b' && (s[2] == '0' || s[2] == '1') ? s + 2 : 0;
}
static unsigned long long __arccc_strbin(const char *p, char **end, int minus, unsigned long long most, unsigned long long least, int wraps) {
    unsigned long long v = 0;
    int over = 0;
    for (; *p == '0' || *p == '1'; p++) { over |= v >> 63; v = v * 2 + (*p - '0'); }
    if (end) *end = (char *)p;
    if (over || v > (minus ? least : most)) { *_errno() = 34; return minus && !wraps ? -least : most; }
    return minus ? -v : v;
}
static long __arccc_strtol(const char *restrict s, char **restrict end, int base) {
    int minus;
    const char *p = __arccc_strbits(s, base, &minus);
    return p ? (long)__arccc_strbin(p, end, minus, 0x7fffffff, 0x80000000, 0) : strtol(s, end, base);
}
static unsigned long __arccc_strtoul(const char *restrict s, char **restrict end, int base) {
    int minus;
    const char *p = __arccc_strbits(s, base, &minus);
    return p ? (unsigned long)__arccc_strbin(p, end, minus, 0xffffffff, 0xffffffff, 1) : strtoul(s, end, base);
}
static long long __arccc_strtoll(const char *restrict s, char **restrict end, int base) {
    int minus;
    const char *p = __arccc_strbits(s, base, &minus);
    return p ? (long long)__arccc_strbin(p, end, minus, 0x7fffffffffffffff, 0x8000000000000000, 0) : strtoll(s, end, base);
}
static unsigned long long __arccc_strtoull(const char *restrict s, char **restrict end, int base) {
    int minus;
    const char *p = __arccc_strbits(s, base, &minus);
    return p ? __arccc_strbin(p, end, minus, 0xffffffffffffffff, 0xffffffffffffffff, 1) : strtoull(s, end, base);
}
#define strtol __arccc_strtol
#define strtoul __arccc_strtoul
#define strtoll __arccc_strtoll
#define strtoull __arccc_strtoull
#endif
