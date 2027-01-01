// What C11 and C23 add to declarations and statements.
#include <stdio.h>
#include <stddef.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdalign.h>
#include <string.h>
#include <assert.h>
#define AT(t, m) printf(#t "." #m " %d\n", (int)offsetof(t, m))
#define SIZE(t) printf(#t " %d %d\n", (int)sizeof(t), (int)alignof(t))

static_assert(1);
static_assert(sizeof(int) == 4, "an int has four " "bytes");
_Static_assert(sizeof((1, 2)) > 1 || true, "x");

struct tree {
    int kind;
    union { int i; double d; struct { short lo, hi; }; };
    struct { char c; struct { unsigned a : 3, b : 7; int : 4; unsigned e : 9; }; } ;
    static_assert(sizeof(double) == 8);
    struct named { int x; } n;
    const char *name;
};
struct wide { char c; alignas(16) int v; char d; };
struct twice { char c; alignas(8) alignas(double) alignas(2 * 2) short v; };
#pragma pack(push, 1)
struct tight { char c; alignas(4) int v; char d; double e; };
struct holds { char c; struct tight t; char e; struct wide w; };
#pragma pack(pop)
struct tree trees[] = { {1, {2}, {3, {4, 5, 6}}, {7}, "a"}, {.kind = 8, .d = 1.5, .c = 9, .b = 100, .e = 300, .n.x = 10, .name = "b"}, {.hi = 11, .lo = 12, .a = 5, .name = "c"}, {} };
alignas(64) char big = 1; alignas(4096) static char page; alignas(double) char eight[3]; alignas(0) int plain;

[[nodiscard("because")]] static int sum [[maybe_unused]] (int n, ...);
[[deprecated, gnu::unused]] extern int other[[]];
int other = {5};
static int sum(int n, ...) {
    va_list ap; int s = 0;
    va_start(ap, n);
    while (n--) s += va_arg(ap, int);
    va_end(ap);
    return s;
}
static double reals(...) { va_list ap; va_start(ap); double d = va_arg(ap, double) + va_arg(ap, int); va_end(ap); return d; }
static struct tree hidden(int a, double, char b, int, int c, ...) { va_list ap; va_start(ap); struct tree t = {.kind = a + b + c, .d = va_arg(ap, double)}; t.name = va_arg(ap, char *); return t; }
static int none() { return 42; }
_Noreturn static void stop(int);
enum [[maybe_unused]] color { RED [[deprecated]] = 1, GREEN };

static int labels(int n) {
    switch (n) {
        case 1: int x = 10; return x + n;
        case 2: static_assert(true); [[fallthrough]];
        case 3: [[maybe_unused]] int y = n; goto end;
        default:
    }
    for ([[maybe_unused]] int i = 0; i < 2; i++) if (i) { [[likely]] goto more; more: }
    { goto end; }
    end:
}
static void locals(int depth) {
    char a = 1; alignas(16) char b = 2; double d = depth; alignas(16) struct tight t = {3, 4, 5, 6}; struct wide w = {7, 8, 9}; int e[3] = {}; double z = {}; struct tree s = {}; int *p = {};
    bool good = (size_t)&b % 16 == 0 && (size_t)&t % 16 == 0 && (size_t)&w % 16 == 0 && !e[0] && !e[2] && z == 0 && !s.name && !p;
    printf("%d %d %d %g %d %g %d %d\n", good, a, b, d, t.v, t.e, w.v, w.d);
    if (depth) locals(depth - 1);
}
int main(void) {
    bool yes = true, no = false, many = 5;
    printf("%d %d %d %d %d %d\n", yes, no, many, (int)sizeof true, true + true, (int)sizeof(bool));
    SIZE(struct tree); SIZE(struct wide); SIZE(struct twice); SIZE(struct tight); SIZE(struct holds); SIZE(int[3]); SIZE(char *); SIZE(double);
    AT(struct tree, d); AT(struct tree, hi); AT(struct tree, c); AT(struct tree, n); AT(struct tree, name); AT(struct holds, t); AT(struct holds, t.v); AT(struct holds, w); AT(struct holds, w.v); AT(struct tight, e);
    for (int i = 0; i < 4; i++) {
        struct tree t = trees[i], *q = &t;
        q->a += 1; t.b ^= 3; (*q).lo++;
        printf("%d %d %d %d %d %d %d %d %d %s\n", t.kind, t.i, t.lo, q->hi, t.c, t.a, q->b, t.e, t.n.x, t.name ? t.name : "-");
    }
    printf("%g %d %d\n", trees[1].d, trees[2].hi, (int)(&trees[0].lo - (short *)&trees[0].i));
    printf("%d %d %d\n", (int)((size_t)&big % 64), (int)((size_t)&page % 4096), (int)((size_t)eight % 8) + plain);
    printf("%d %g %d %d\n", sum(4, 1, 2, 3, 4), reals(1.25, 2), none(), other);
    struct tree h = hidden(1, 2.5, 3, 4, 5, 6.5, "seven");
    printf("%d %g %s\n", h.kind, h.d, h.name);
    printf("%d %d\n", labels(1), (labels(0), labels(2), labels(3), GREEN));
    locals(2);
    struct { union { struct { union { int deep; }; }; char c; }; } nest = {.deep = 0x4142}; printf("%c\n", nest.c);
    return 0;
}
