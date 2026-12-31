// Runs the GPU's soft-float code on the CPU and compares it with the hardware
// and strtod. Build with Clang from the repository root:
//   clang -O1 -ffp-model=precise -Ikernels tools/models/softfp.c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <stdbool.h>
typedef unsigned uint; typedef unsigned char uchar; typedef unsigned long long u64;
#define ulong u64
#define long long long
#define global
#define clz(x) (sizeof(x) == 8 ? ((x) ? __builtin_clzll(x) : 64) : ((x) ? __builtin_clz((uint)(x)) : 32))
#define mul_hi(a, b) (u64)((unsigned __int128)(a) * (b) >> 64)
#define min(a, b) ((a) < (b) ? (a) : (b))
#define UL ULL
#include "softfp.h"
#include "decimal.h"
static u64 seed = 88172645463325252ull;
static u64 rnd(void) { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return seed; }
static u64 pick(void) {
    static const u64 odd[] = {0, 1, 0x8000000000000000, 0x7ff0000000000000, 0xfff0000000000000, 0x7ff8000000000000, 0x000fffffffffffff, 0x0010000000000000, 0x7fefffffffffffff, 0x3ff0000000000000};
    if (rnd() % 8 == 0) return odd[rnd() % 10];
    u64 r = rnd();
    if (rnd() % 2) r = (r & 0x800fffffffffffff) | (1023 - 60 + rnd() % 120) << 52; // comparable sizes
    if (rnd() % 4 == 0) r &= ~0u;
    return r;
}
static double d(u64 b) { double x; memcpy(&x, &b, 8); return x; }
static u64 b(double x) { u64 r; memcpy(&r, &x, 8); return r; }
static uint fb(float x) { uint r; memcpy(&r, &x, 4); return r; }
static int bad;
static void check(const char *what, u64 x, u64 y, u64 got, u64 want, bool nan) {
    if (nan ? isnan(d(got)) : got == want) return;
    if (bad++ < 20) printf("%s %016llx %016llx: got %016llx want %016llx\n", what, x, y, got, want);
}
int main(void) {
    for (int i = 0; i < 3000000; i++) {
        u64 x = pick(), y = pick(); volatile double p = d(x), q = d(y), r;
        r = p + q; check("add", x, y, real_add(x, y), b(r), isnan(r));
        r = p * q; check("mul", x, y, real_mul(x, y), b(r), isnan(r));
        r = p / q; check("div", x, y, real_div(x, y), b(r), isnan(r));
        check("cmp", x, y, real_compare(x, y), p < q ? -1 : p > q ? 1 : p == q ? 0 : 2, false);
        if (!isnan(p)) check("narrow", x, 0, real_resize(x, false, true), fb((float)p), false);
        check("int", x, 0, real_from_int(x, true, false), b((double)(long)x), false);
        check("uint", x, 0, real_from_int(x, false, false), b((double)x), false);
        check("uintf", x, 0, real_from_int(x, false, true), fb((float)x), false);
        if (fabs(p) < 9e18) check("toint", x, 0, real_to_int(x), (u64)(long)p, false);
    }
    for (int i = 0; i < 300000; i++) {
        char s[80]; int n = 0, digits = 1 + rnd() % 40, dot = rnd() % (digits + 1);
        for (int k = 0; k < digits; k++) { if (k == dot) s[n++] = '.'; s[n++] = '0' + rnd() % 10; }
        if (dot == digits) s[n++] = '.';
        s[n] = 0;
        if (rnd() % 4) n += sprintf(s + n, "e%d", (int)(rnd() % 700) - 350);
        if (rnd() % 8 == 0) n = sprintf(s, "0x%llx.%llxp%d", rnd() >> rnd() % 60, rnd() >> rnd() % 60, (int)(rnd() % 2200) - 1100);
        u64 got; bool single = rnd() % 2;
        if (!read_real((const uchar *)s, 0, n, single, &got)) { printf("rejected %s\n", s); bad++; continue; }
        u64 want = single ? fb(strtof(s, 0)) : b(strtod(s, 0));
        if (got != want && bad++ < 20) printf("%s: got %016llx want %016llx\n", s, got, want);
    }
    printf("%d wrong\n", bad);
    return bad != 0;
}
