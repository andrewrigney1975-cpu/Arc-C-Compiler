/* The layout of loops: the test comes after the body, whatever ends there as well. */
#include <stdio.h>
static int calls;
static int last(int n) { calls++; while (n) return n; }
static int last_for(int n) { for (; n < 100; n++) if (n % 7 == 0) return n; return -1; }
static int last_deep(int n) { for (;;) while (n) for (; n; n--) return n + 1; }
static int last_do(int n) { do { n += 3; if (n > 20) return n; } while (1); }
static int both(int a, int b) { int n = 0; while (a > 0 && b > 0) { n += a < b; a -= 2; b--; } return n * 100 + a * 10 + b; }
static int either(int a, int b) { int n = 0; for (; a > 0 || b > 0; a--, b -= 2) n++; return n; }
static int inverse(int a, int b) { int n = 0; while (!(a > 9 || !(b > 3))) a++, b--, n++; return n; }
static int small(int n) { int s = 0; while (n) { s += n & 1; n >>= 1; } return s; }
static int text(const char *s) { const char *p = s; while (*p) p++; return p - s; }
static int collatz(int n) { int k = 0; for (; n != 1; k++) n = n % 2 ? 3 * n + 1 : n / 2; return k; }
static int fill(int k) { /* jumps over much code */
    unsigned s = 0; int i, j;
    for (i = 0; i < 3; i++) {
        if (k == i) continue;
        for (j = 0; j < 4; j++) {
            if (j == 2) { if (k > 5) break; else continue; }
            s = s * 3 + i * j + k; s ^= s >> 3; s += s << 2; s ^= 0x1234567; s -= k * i; s = s * 31 + 7; s ^= s >> 5; s += j;
            s = s * 3 + i * j + k; s ^= s >> 3; s += s << 2; s ^= 0x1234567; s -= k * i; s = s * 31 + 7; s ^= s >> 5; s += j;
            s = s * 3 + i * j + k; s ^= s >> 3; s += s << 2; s ^= 0x1234567; s -= k * i; s = s * 31 + 7; s ^= s >> 5; s += j;
            s &= 0xffffff;
        }
    }
    return s;
}
struct big { int a[6]; };
static struct big make(int n) { struct big b; int i; for (i = 0; i < 6; i++) b.a[i] = n * i; return b; }
static int sw(int n) {
    int s = 0;
    while (n--) switch (n % 5) { case 0: s += 1; case 1: s += 10; break; case 2: continue; default: for (;;) { s += 100; break; } }
    return s;
}
int main(void) {
    int i, j, k = 0, n = 0, t;
    n = last(7); printf("%d %d\n", n, calls); n = 0;
    printf("%d %d %d\n", last_for(15), last_for(99), last_deep(5));
    printf("%d\n", last_do(0));
    printf("%d %d %d\n", both(9, 6), either(5, 20), inverse(2, 9));
    printf("%d %d %d\n", small(12345), text("a few words"), collatz(27));
    for (i = -1; i < 8; i++) printf("%d ", fill(i));
    printf("\n%d %d\n", sw(23), sw(0));
    for (i = 0; i < 5; i++) for (j = i; j < 5; j++) if (j & 1) for (k = 0; k < j; k++) n += i * j + k; else while (k > 0) k--, n--;
    printf("%d\n", n);
    for (i = 0, n = 0; i < make(i + 2).a[1]; i += make(2).a[2]) if (++n > 50) break; /* calls in the test and the step */
    printf("%d %d\n", i, n);
    for (int x = 0, y = 10; x < y; x++, y--) for (int z = x; z < y; z++) n += z;
    printf("%d\n", n);
    while (0) n = -1;
    for (; 0;) n = -2;
    do n++; while (0);
    for (i = 0; ; i++) { if (i == 4) continue; if (i > 6) break; n += i; }
    if (n > 3) while (n > 3) n -= 3; else n = 1000;
    printf("%d\n", n);
    i = 0;
again:
    while (i < 30) { i++; if (i == 10) { i = 20; goto again; } if (i == 25) goto out; }
out:
    for (t = 0; t < 2; t++) { int u = t * 5; while (u < 8) { int v = u * u; u += v % 3 + 1; n += v; } }
    printf("%d %d\n", i, n);
    return 0;
}
