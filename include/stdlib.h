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
long long strtoll(const char *restrict, char **restrict, int);
unsigned long strtoul(const char *restrict, char **restrict, int);
unsigned long long strtoull(const char *restrict, char **restrict, int);
int system(const char *);
size_t wcstombs(char *restrict, const wchar_t *restrict, size_t);
int wctomb(char *, wchar_t);
#if __STDC_VERSION__ >= 201112L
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
    if (size) { _vsnprintf(to, size, format, (char *)&x); to[size - 1] = 0; }
    return _vscprintf(format, (char *)&x);
}
static int strfromf(char *restrict to, size_t size, const char *restrict format, float x) { return strfromd(to, size, format, x); }
static int strfroml(char *restrict to, size_t size, const char *restrict format, long double x) { return strfromd(to, size, format, (double)x); }
#endif
