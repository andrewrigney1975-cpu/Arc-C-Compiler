// Every C99 library header, used the way ordinary programs use them.
#include <assert.h>
#include <ctype.h>
#include <errno.h>
#include <float.h>
#include <inttypes.h>
#include <iso646.h>
#include <limits.h>
#include <locale.h>
#include <math.h>
#include <setjmp.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wchar.h>
#include <wctype.h>
#include <stdio.h>

struct big { int a[5]; };
struct small { char c[4]; };
static int total(int n, ...) {
    va_list ap, copy;
    int s = 0;
    va_start(ap, n);
    va_copy(copy, ap);
    for (int i = 0; i < n; i++) s += va_arg(ap, int);
    s += va_arg(ap, struct big).a[4];
    s += (int)va_arg(ap, double);
    s += va_arg(ap, struct small).c[1];
    s += *va_arg(ap, const char *);
    s *= va_arg(copy, int);
    va_end(ap);
    va_end(copy);
    return s;
}
static int say(char *to, size_t n, const char *f, ...) { va_list ap; va_start(ap, f); int r = vsnprintf(to, n, f, ap); va_end(ap); return r; }
static int by_length(const void *a, const void *b) { size_t x = strlen(*(char *const *)a), y = strlen(*(char *const *)b); return (x > y) - (x < y); }
static jmp_buf env;
static void deep(int n) { if (n == 0) longjmp(env, 42); deep(n - 1); }
static volatile sig_atomic_t caught;
static void handler(int s) { caught = s; }
static void bye(void) { puts("bye"); }
struct layout { char a; double b; short c[3]; struct { char d; int e; } f; };

int main(int argc, char **argv) {
    char text[64], *words[] = {"three", "a", "to", "seventeen", "four"}, *end;
    struct big b = {{1, 2, 3, 4, 50}}; struct small s = {"xyz"};
    printf("%d %d\n", total(3, 2, 3, 4, b, 7.9, s, "A"), argc);
    printf("%d %s|", say(text, 8, "%s-%d", "abcdef", 12345), text); printf("%d %s|", say(text, 64, "%5.2f%%", 3.14159), text); printf("%d\n", snprintf(0, 0, "%d", 1234));
    qsort(words, sizeof words / sizeof *words, sizeof *words, by_length);
    for (int i = 0; i < 5; i++) printf("%s ", words[i]);
    printf("%d %d %d\n", (int)offsetof(struct layout, b), (int)offsetof(struct layout, c), (int)offsetof(struct layout, f.e));
    if (setjmp(env) == 0) deep(5); else puts("jumped");
    int r = setjmp(env); if (r == 0) deep(0); printf("%d\n", r);
    signal(SIGTERM, handler); raise(SIGTERM); printf("%d\n", (int)caught);
    printf("%lld %llu %ld %lu %d %u %d %d\n", LLONG_MIN, ULLONG_MAX, LONG_MIN, ULONG_MAX, INT_MIN, UINT_MAX, SHRT_MIN, CHAR_MAX);
    printf("%" PRId64 " %" PRIx32 " %" PRIu8 " %" PRIuMAX " %d %d\n", INT64_C(-5), UINT32_C(0xffffffff), (uint8_t)300, UINTMAX_MAX, INT8_MIN, (int)sizeof(int_least16_t));
    printf("%d %d %d %d %d\n", isnan(NAN) != 0, isinf(-INFINITY) != 0, isfinite(1.0) != 0, signbit(-0.0) != 0, fpclassify(1e-310) == FP_SUBNORMAL);
    printf("%.6f %.6f %.6f %.3f %.3f\n", sin(1.0), pow(2, 0.5), hypot(3, 4), (double)fabsf(-2.5f), (double)sqrtf(2));
    printf("%d %d %d\n", DBL_MAX > 1e308 and DBL_MIN < 1e-307, FLT_EPSILON == 0x1p-23f, (int)DBL_EPSILON);
    errno = 0; long big = strtol("99999999999999", &end, 10); printf("%d %d %d\n", big == LONG_MAX, errno == ERANGE, *end);
    errno = 0; FILE *none = fopen("no such file", "r"); printf("%d %s\n", none == NULL, errno == ENOENT ? "ENOENT" : "?");
    printf("%d%d%d%c\n", !!isalpha('x'), !!isdigit('x'), !!isblank('\t'), toupper('q'));
    struct tm t = {0}; t.tm_year = 100; t.tm_mon = 1; t.tm_mday = 30; mktime(&t); strftime(text, sizeof text, "%Y-%m-%d %j", &t); puts(text);
    wchar_t w[16]; wcscpy(w, L"wide"); wcscat(w, L"!"); printf("%d %ls %d\n", (int)wcslen(w), w, wcscmp(w, L"wide"));
    div_t q = div(-17, 5); lldiv_t lq = lldiv(1000000000000LL, 7); printf("%d %d %lld %lld %lld\n", q.quot, q.rem, lq.quot, lq.rem, llabs(-3LL));
    bool yes = 5; assert(yes == true); printf("%d %s %d\n", yes, setlocale(LC_ALL, NULL), localeconv()->decimal_point[0]);
    int n; double d; char c; int got = sscanf("12 3.5 z", "%d %lf %c", &n, &d, &c); printf("%d %d %.2f %c\n", got, n, d, c);
    fprintf(stderr, "to stderr\n"); fputs("done\n", stdout); fflush(stdout);
    atexit(bye);
    return time(NULL) > 0 && clock() >= 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
