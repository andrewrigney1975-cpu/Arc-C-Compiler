/* int variables used as indexes, and every way of storing one. */
#include <stdio.h>
static int data[64], *mid = data + 32;
static int pass(int i) { return mid[i]; }
static int change(int i, int by) { i += by; return mid[i] + mid[-i]; }
static int next(int i) { return i - 1; }
static long long wide(int i) { return i; }
static int late(int a, int b, int c, int d, int e, signed char f) { int k = f; return mid[e] * 1000 + mid[f] * 10 + mid[k] + (a + b + c + d); }
static void sort(unsigned *v, int lo, int hi) {
    while (lo < hi) {
        int i = lo, j = hi; unsigned m = v[(lo + hi) / 2], t;
        while (i <= j) { while (v[i] < m) i++; while (v[j] > m) j--; if (i <= j) { t = v[i]; v[i++] = v[j]; v[j--] = t; } }
        if (j - lo < hi - i) { sort(v, lo, j); lo = i; } else { sort(v, i, hi); hi = j; }
    }
}
int main(void) {
    volatile int minus = -3; volatile unsigned big = 4294967293u; volatile short small = -7; volatile signed char tiny = -2; volatile double real = -4.9;
    int table[4] = {-5, 6, -7, 8}, i, j, k, n = 0; unsigned v[50]; long long l; unsigned long long u; int *p = table; struct { int a, b; } s = {-4, 5};
    for (i = 0; i < 64; i++) data[i] = i * i - 100;
    i = minus; printf("%d %d ", mid[i], pass(i)); i = big; printf("%d ", mid[i]); i = small; printf("%d ", mid[i]); i = tiny; printf("%d ", mid[i]);
    i = real; printf("%d ", mid[i]); i = p[2]; printf("%d ", mid[i]); i = s.a; printf("%d ", mid[i]); i = -1; printf("%d\n", mid[i]);
    i = j = minus; printf("%d %d ", mid[i], mid[j]); i = (j = -2) * 2; printf("%d %d ", mid[i], mid[j]); i = next(j); printf("%d ", mid[i]); i = j; j = 5; printf("%d %d\n", mid[i], mid[j]);
    i = 7; i -= 10; printf("%d ", mid[i]); i += 2; printf("%d ", mid[i]); i *= 5; printf("%d ", mid[i]); i /= 2; printf("%d ", mid[i]); i = -i; i <<= 2; i = -i; printf("%d ", mid[i]); i >>= 1; printf("%d ", mid[i]);
    i ^= 3; printf("%d ", mid[i]); i |= -8; printf("%d ", mid[i]); i &= ~1; printf("%d ", mid[i]); i %= 5; printf("%d ", mid[i]); i += 4294967295u; printf("%d ", mid[i]); i -= 2.5; printf("%d ", mid[i]); i += 3LL; printf("%d\n", mid[i]);
    i = 0; printf("%d ", mid[--i]); printf("%d ", mid[i--]); printf("%d ", mid[i]); printf("%d ", mid[++i]); printf("%d %d\n", mid[i++], mid[-3]);
    for (i = -9; i < 9; i += 3) for (j = i; j > -10; j -= 4) { k = i < j ? i : -j; n = n * 3 + mid[i] * mid[j] + mid[k] + change(i, j & 3); n &= 0xffffff; }
    printf("%d %d\n", n, late(1, 2, 3, 4, minus, tiny));
    i = minus; l = i; u = i; printf("%lld %llu %lld %g %d\n", l, u, wide(i) * 2, i * 1.5, (unsigned)i > 5u); l = (unsigned)i; printf("%lld %u %d\n", l, (unsigned)i / 2, i == -3);
    for (i = 0; i < 50; i++) v[i] = (i * 7919u + 13) % 101 * 40000000u; sort(v, 0, 49); for (i = 1, k = 0; i < 50; i++) k += v[i - 1] <= v[i]; printf("%d %u %u\n", k, v[0], v[49]);
    i = -6; do { j = i; i = mid[i] < 0 ? i + 1 : i + 2; n += mid[j]; } while (i < 6); printf("%d\n", n);
    return 0;
}
