// Local variables in registers: small types, many of them, parameters of all kinds, recursion, setjmp.
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
typedef struct Node { int v; struct Node *next; } Node; typedef struct { double x, y, z; } V; typedef struct { char c[2]; } Tiny;
static int small(signed char a, unsigned char b, short c, unsigned short d, signed char e, unsigned short f) { int i, s = 0; for (i = 0; i < 3; i++) { s += a + b + c + d + e + f; a += 100; b += 100; c += 30000; d += 30000; e -= 77; f *= 3; } return s + a + b + c + d + e + f; }
static double many(double a, double b, float c, double d, double e, float f, double g, int h, long long i, double j) { double k = a + 1, l = b + 2, m = d * 3, n = e / 4; int t; for (t = 0; t < 4; t++) { k += l * c; l -= m / f; m += n * g; n += j + h; a += k; b -= l; d += m; e -= n; i += t; g += .5; c *= 1.5f; f += 1; h--; j = -j; } return a + b * c + d - e + f + g * h + i + j + k + l + m + n; }
static int total(int n, ...) { va_list l; int s = 0, k = n, i; va_start(l, n); for (i = 0; i < n; i++) { s += va_arg(l, int); n += 0; } va_end(l); for (i = 0; i < k; i++) s += n; return s; }
static double mean(const char *kind, int n, ...) { va_list l; double s = 0; int i; va_start(l, n); for (i = 0; i < n; i++) s += kind[i] == 'd' ? va_arg(l, double) : va_arg(l, int); va_end(l); return s / n; }
static long fib(int n) { long a, b; if (n < 2) return n; a = fib(n - 1); b = fib(n - 2); a += b; b = a; return b; }
static int ackermann(int m, int n) { while (m) { n = n ? ackermann(m, n - 1) : 1; m--; } return n + 1; }
static double sum(const V *v, int n, V by) { V t = {0, 0, 0}; const V *p; for (p = v; p < v + n; p++) { t.x += p->x * by.x; t.y += p->y * by.y; t.z += p->z * by.z; } return t.x + t.y + t.z; }
static V ahead(V p, V d, double t) { int i; for (i = 0; i < 3; i++) { p.x += d.x * t; p.y += d.y * t; p.z += d.z * t; } return p; }
static Node *reversed(Node *n) { Node *r = 0; while (n) { Node *next = n->next; n->next = r; r = n; n = next; } return r; }
static int compare(const void *a, const void *b) { int x = *(const int *)a, y = *(const int *)b, z = x; z += x; return (x > y) - (x < y) + 0 * z; }
static jmp_buf back; static void leave(int n) { int i = n, j = n * 2; while (i > 0) { i--; j++; } longjmp(back, j); }
static int jumps(int n) { int kept = n * 3, i; volatile int count = 0; double d = n + .5; for (i = 0; i < 3; i++) kept += i; d *= d; switch (setjmp(back)) { case 0: count++; leave(n); case 15: count++; leave(n + 1); } return kept * 100 + count + (int)d; }
static unsigned hash(const char *s, unsigned h) { while (*s) { h ^= (unsigned char)*s++; h *= 16777619u; h = h << 5 | h >> 27; } return h; }
static long long wide(int i, unsigned u, int *a) { long long s = 0; int j; for (j = -2; j < 2; j++) { s += a[j + 2] + (long long)i * u; s ^= u; i -= 7; u += i; s += j; s -= (long long)j << 33; } return s; }
static int crowd(int a) { int b = a + 1, c = b * 2, d = c - a, e = d ^ b, f = e + c, g = f - d, h = g * e, i, j; for (i = 0; i < 5; i++) for (j = i; j < 5; j++) { a += b; b ^= c; c += d; d -= e; e += f & g; f += h; g ^= a; h += i * j; } return (a + (b - (c ^ (d + (e & (f - (g + (h ^ (i * j))))))))); }
static Tiny tiny(Tiny t, int n) { while (n-- > 0) { t.c[0]++; t.c[1] += t.c[0]; } return t; }
int main(void) {
    int a[6] = {5, 3, 9, 1, 7, 2}, i, *p; V v[3] = {{1, 2, 3}, {4, 5, 6}, {7, 8, 9}}, w = {1, 10, 100}; Node n[4]; double x; int (*fp)(signed char, unsigned char, short, unsigned short, signed char, unsigned short) = small; unsigned char c; _Bool b;
    printf("%d %d\n", small(100, 200, 30000, 60000, -100, 50000), fp((signed char)0x1fe, (unsigned char)0x1ff, (short)0x18000, (unsigned short)0x1ffff, 3, 4)); printf("%.17g\n", many(1, 2, 3, 4, 5, 6, 7, 8, 9, 10));
    printf("%d %.17g\n", total(5, 1, 2, 3, 4, 5), mean("didi", 4, 1.5, 2, 3.25, 4)); printf("%ld %d\n", fib(20), ackermann(2, 6)); printf("%g\n", sum(v, 3, w)); w = ahead(w, v[1], .5); printf("%g %g %g\n", w.x, w.y, w.z);
    for (i = 0; i < 4; i++) { n[i].v = i * i; n[i].next = i < 3 ? &n[i + 1] : 0; } for (Node *m = reversed(n); m; m = m->next) printf("%d ", m->v); puts(""); qsort(a, 6, sizeof *a, compare); for (p = a; p < a + 6;) printf("%d ", *p++); puts("");
    printf("%d\n", jumps(5)); printf("%08x\n", hash("registers", 2166136261u)); printf("%lld\n", wide(-5, 4000000000u, a)); printf("%d\n", crowd(3)); { Tiny t = {{1, 2}}; t = tiny(t, 100); printf("%d %d\n", t.c[0], t.c[1]); }
    for (c = 250, i = 0; c > 5; c++) i++; printf("%d %d\n", i, c); for (b = 0, i = 0; i < 5; i++) b = !b; b += 5; printf("%d\n", b); for (x = 0, i = 10; i --> 0;) x = x / 2 + i; printf("%.17g\n", x); { int k = 3; k = k++ + 1 ? k * k : 0; printf("%d\n", k > 3); } { short s = 32767; s++; s += 1; s >>= 1; printf("%d\n", s); } { int y = 7, z; y /= 2; y %= 2; y <<= y; z = y++ * 3; z -= --y; y = z = y + z; printf("%d %d\n", y, z); }
    { float f = 1, g = 3; for (i = 0; i < 9; i++) { f /= g; g -= f; f += i; } printf("%.9g %.9g\n", f, g); } { char *s = "walk", *e = s; while (*e) e++; while (e-- > s) putchar(*e); printf(" %d\n", (int)(e - s)); } return 0;
}
