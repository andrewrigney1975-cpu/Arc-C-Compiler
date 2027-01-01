// C11 without the C23 keywords: `bool` and `true` are macros, and `int f()` takes anything.
#include <stdio.h>
#include <stddef.h>
#include <stdbool.h>
#include <stdalign.h>
#include <stdlib.h>
#include <assert.h>
#include <stdnoreturn.h>
_Static_assert(sizeof(long long) == 8, "long long has 8 bytes");
static_assert(_Alignof(double) == alignof(long long), "same alignment");
struct mixed { char c; _Alignas(16) _Alignas(4 * 2) int v; union { int i; struct { short lo, hi; }; }; };
static _Alignas(32) int table[3] = {1, 2, 3};
static int any();
noreturn static void stop(int code) { printf("stop %d\n", code); exit(code); }
static int any() { return 42; }
int main(void) {
    int constexpr = 1, nullptr = 2, typeof_ = 3; // names in C11
    bool yes = true;
    struct mixed m = {1, 2, {.hi = 3}}, *p = &m;
    p->lo = 4;
    printf("%d %d %d %d\n", (int)sizeof m, (int)alignof(struct mixed), (int)offsetof(struct mixed, hi), m.i);
    printf("%d %d %d\n", (int)((size_t)table % 32), (int)((size_t)&m % 16), constexpr + nullptr + typeof_ + yes);
    printf("%d\n", any(6, 7));
    stop(5);
}
