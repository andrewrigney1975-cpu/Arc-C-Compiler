// Conditions that jump, nested in all ways, and values whose registers are reused after their last use.
#include <math.h>
#include <stdio.h>
typedef struct { double x, y, z; } V; static int calls; static int t(int v) { calls++; return v; } static int real(int n) { int i, s = 0; for (i = 0; i < n; i++) s += i * n; if (s > 1000000) { printf("big"); return real(n - 1); } return s; } static V mk(double a) { V v; v.x = a; v.y = a * 2; v.z = a * 3; return v; }
static int f(int a, int b, int c, int d) {
    int r = 0; double x = a - 1, n = a == 3 ? 0.0 / (b - b) : 2;
    if (a && b) r |= 1; if (a || b) r |= 2; if (!(a && b)) r |= 4; if (!(a || b)) r |= 8; if ((a && b) || (c && d)) r |= 16; if ((a || b) && (c || d)) r |= 32; if (!a && !(b || !c)) r |= 64; if (a && (b || (c && !d))) r |= 128; else r |= 256; if (!!(a < b && c > d)) r |= 512;
    if ((a && b ? c : d) && a) r |= 1024; if (a && b ? c || d : !c) r |= 2048; if (x < 1 && x > -1) r |= 4096; if (!(n > 1) || n == 2) r |= 8192; if (!(n < 1)) r |= 16384; if ((a || b) == 1 && (c && d) != 1) r |= 32768; if (n != n && !(n <= n)) r |= 65536; if (x && a) r |= 1 << 17;
    r += (a && b) + (c || !d) * 2; r ^= !(a && (b || c)) << 20; if ((a, b) && (r++, c)) r++; if (1 && a) r += 3; if (a || 1) r += 5; if (0 || (b && 1)) r += 7; if (!(0 && a)) r += 9; return r;
}
static int loops(int n) { int i, s = 0, k = 5; for (i = 0; i < n && !(s > 50 || i == 9); i++) { if (i & 1 && n > 3) continue; s += i; } while (s && k-- > 0 && (s & 1 || s > 4)) s -= 3; do { s++; if (s == 7 && n) break; } while (!(s > 20) && (s & 7 || n > 2)); for (;;) if (++s > 40 && s % 3 == 0) break; return s; }
static double reuse(double a, int n) { double b = a + 1, c = b * 2, d = c - a; int i; { double e = d + c, g = e * b; d = g - e; } for (i = 0; i < n; i++) { double h = d * i, k = h + b, l; l = k - c; if (l > 100) d = l / 2; else { double m = l + 1, o = m * 2; d += o; } } { double q = d + 1, u = q * q, v = u - q; c = v; } { V w = mk(c), y = mk(a), z; z = w; z.x += y.x; w = mk(z.x); d += w.y + z.z; } return d + c; }
static int carried(int n) { int s = 0, first = n * 7, last; for (;;) { int k = s + 1; last = k * 2; if (n-- <= 0) break; s = last - first % 3; } return s + last; } static double later(int n) { V v = mk(n), w; double s = 0; int i; w = mk(1); for (i = 0; i < 4; i++) { V u = mk(i); s += w.x; w = u; s += u.y * v.z; } return s + real(n); }
static int back(int n) { int a = n, b = 0, c; again: c = a * 2; { int d = c + b; b = d; } if (--a > 0) goto again; return b + c; } static int which(int k) { int r = 0, a = k * 2; switch (k & 3) { int x; case 0: x = a; r = x; break; case 1: x = 5; case 2: r++; default: { int y = a + 1; r += y; } } return r; }
int main(void) {
    int a, b, c, d, i; volatile double neg = -4; for (a = 0; a < 4; a++) for (b = 0; b < 3; b++) for (c = 0; c < 2; c++) for (d = 0; d < 2; d++) printf("%d ", f(a, b, c, d)); puts(""); for (i = 0; i < 12; i++) printf("%d %.17g %d %.17g %d %d\n", loops(i), reuse(i * .5, i), carried(i), later(i), back(i + 1), which(i));
    if (t(0) && t(1)) puts("no"); if (t(1) || t(0)) printf("%d\n", calls); if (!(t(1) && t(0)) && (t(0) || t(2))) printf("%d\n", calls); printf("%.17g %.17g %g\n", sqrt(2), sqrt(a + sqrt(b * 7.5)) * sqrt(i), sqrt(0.0)); printf("%d\n", sqrt(neg) != sqrt(neg)); { double (*g)(double) = sqrt; printf("%.17g %d\n", g(3), (int)sqrt(17)); } return 0;
}
