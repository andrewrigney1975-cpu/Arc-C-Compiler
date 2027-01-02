/* Results computed where they go, and copies that share a register with the original. */
#include <stdio.h>
typedef struct { double x, y, z; } Vec;
typedef struct { int a; long long b; unsigned char c; float f; } Mix;
static Vec vec(double x, double y, double z) { Vec v; v.x = x; v.y = y; v.z = z; return v; }
static Vec turn(Vec a) { return vec(a.y, a.z, a.x); }
static Vec sub(Vec a, Vec b) { return vec(a.x - b.x, a.y - b.y, a.z - b.z); }
static double dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static double twice(double x) { double r = x * 2; return r + x; }
static double deep(double x) { return twice(twice(x) - x); }
static double pick(double a, double b, int n) { if (n > 2) return a; if (n > 1) return b; if (n) return b - a; return 7; }
static int ipick(int a, int b, int n) { if (n > 2) return a; if (n > 1) return b; if (n) return b - a; return 7; }
static int count(int n) { int k = 0; while (n) { n &= n - 1; k++; } return k; }    /* changes its parameter */
static int ends(int a, int b) { a += b; b = a - b; a -= b; return a * 1000 + b; }    /* swaps them */
static long long widen(int a, unsigned b) { long long l = a; unsigned long long u = b; l += u; return l; }
static unsigned char low(int n) { return n; }
static float half(double d) { return d / 2; }
static Mix mix(int a, long long b, unsigned char c, float f) { Mix m; m.a = a; m.b = b; m.c = c; m.f = f; return m; }
static Mix swap(Mix m) { Mix r; r.a = (int)m.b; r.b = m.a; r.c = m.c + 1; r.f = m.f * 2; return r; }
static int fib(int n) { int a = 0, b = 1, t; while (n-- > 0) { t = a; a = b; b = t + b; } return a; }
static double dfib(int n) { double a = 0, b = 1; while (n-- > 0) { double t = a; a = b; b = t + b; } return a; }
static int gcd(int a, int b) { while (b) { int t = a % b; a = b; b = t; } return a; }
static int nested(int a) { int b = a, c = b, d = c; a++; b += 2; c *= 3; return a + b * 10 + c * 100 + d * 1000; }
static int kept(int a) { int b = a; int c = b + a; b = c; c = a; return b * 100 + c * 10 + a; }
int main(void) {
    volatile int one = 1; volatile double half_one = 0.5;
    int i, j, n = one, s = 0; double x = half_one, y = x, z;
    Vec a = vec(x, 2, 3), b, c; Mix m;
    x = y - x; y = x - y; x = x * x - y; y = y - (x = y * 3);
    printf("%g %g\n", x, y);
    x = 3; x = twice(x) - x; z = twice(x); x = deep(x); y = twice(y) + twice(z); z = z - y;
    printf("%g %g %g\n", x, y, z);
    b = turn(a); c = a; a = b; b = c; a = turn(a); a = turn(turn(a)); c = sub(c, a); a = sub(a, c);
    printf("%g %g %g|%g %g %g|%g %g %g\n", a.x, a.y, a.z, b.x, b.y, b.z, c.x, c.y, c.z);
    a.x = a.y; a.y = a.z; a.z = a.x; a = vec(a.z, a.x, a.y + a.x); b.x = dot(a, b); b.y = dot(b, a) - b.x; b = vec(b.y, b.x, dot(b, b));
    printf("%g %g %g|%g %g %g\n", a.x, a.y, a.z, b.x, b.y, b.z);
    for (i = 0; i < 5; i++) { x = pick(x, y, i); y = pick(y, x, 4 - i); n = ipick(n, i, i); s = s * 7 + ipick(i, n, 4 - i) + ipick(s, s, 1); printf("%g %g %d %d\n", x, y, n, s); }
    for (i = 0, n = 0; i < 20; i++) { int k = i * 37, old = k; k = count(k); n += k * old; k = old; n ^= count(k + 1) + k; }
    printf("%d %d %d %d\n", n, ends(3, 8), ends(n & 7, n & 7), count(count(255) + count(7)));
    n = 5; n = ends(n, n + 1); n = n - ends(1, n); s = n; n = s + 1; s = n + s;
    printf("%d %d\n", n, s);
    printf("%lld %d %g\n", widen(-5, 4000000000u), low(0x1ff), half(2.5) + half(half_one));
    m = mix(1, 1LL << 33, 255, 1.5f); m = swap(m); m = swap(swap(m)); { Mix q = m, r = q; q.a++; m = r; s = q.a; }
    printf("%d %lld %d %g %d\n", m.a, m.b, m.c, m.f, s);
    printf("%d %.0f %d %d %d %d\n", fib(30), dfib(40), gcd(1071, 462), nested(4), kept(3), gcd(fib(12), ends(1, 44)));
    for (i = 0, s = 0; i < 6; i++) for (j = 0; j < 3; j++) { int p = i, q = j, r = p; p = q; q = r; s = s * 3 + p - q; if (s & 1) { r = s; s = p; p = r; } s += p & 15; }
    printf("%d\n", s);
    { long long l = one; int k = (int)l; unsigned char ch = k + 255; short sh = ch; l = sh - 2; k = l < 0; l = (long long)k << 40; printf("%d %d %lld\n", ch, k, l); }
    x = one ? y : z; y = one && x > 0 ? x + 1 : z; n = one || x; s = !n; n = -n; s = ~s; n = (s, n + 1); { int *p = &i, *q = p; *q = 9; p = q + 1; n += (int)(p - q) + i; }
    printf("%g %g %d %d\n", x, y, n, s);
    n = i++; i = n + i; n = --i; i = i; s = i = n + 1; printf("%d %d %d\n", i, n, s);
    return 0;
}
