/* Floating-point values that must outlive a call before they are used. */
#include <stdio.h>
#include <math.h>
typedef struct { double x, y, z; } Vec;
static int calls;
static double dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static double half(double x) { calls++; return x / 2; }
static float third(float x) { return x / 4; }
static int whole(double x) { return (int)x; }
static double pick(double a, int n) { if (n & 1) return a + 1; if (n & 2) return a * half(a); return -a; }
double (*pointer)(double) = half;
static double deep(double x, int n) { return n ? x * 1.5 - deep(x + 1, n - 1) * 0.5 : x; }          /* calls itself */
static double wide(double a) {                                                                     /* more than there are registers */
    return (a + 1) * ((a + 2) * ((a + 3) * ((a + 4) * ((a + 5) * ((a + 6) * ((a + 7) * ((a + 8) * ((a + 9) * ((a + 10) * ((a + 11) * ((a + 12)
        * deep(a, 2) - 1) - 2) - 3) - 4) - 5) - 6) - 7) - 8) - 9) - 10) - 11) - 12;
}
static double fact(double n) { return n < 2 ? 1 : n * fact(n - 1); }
static double both(double x) { return x * x - half(x) + (x - 1) * half(x + 1); }
static double back(double x) { int i = 0; double s = 0; again: s += x * i - half(s); if (++i < 5) goto again; return s; }
/* The inlined body comes between reading the left operand's variable for the last time and the operator. */
static double busy(double a) { double b = a + 1, c = b * a, d = c - b, e = d * 2 + a, f = e - c; return b * c + d * e - f * (a + d); }
static int ibusy(int a) { int b = a + 1, c = b * a, d = c - b, e = d * 2 + a, f = e - c; return b * c + d * e - f * (a + d); }
static double ends(double x) { double p = x + 1, q = p * 3, r = q - x; return r * busy(q) + q * busy(p) - p * busy(r); }
static int iends(int x) { int p = x + 1, q = p * 3, r = q - x; return r * ibusy(q) + q * ibusy(p) - p * ibusy(r); }
static double power(double x, int n) { double r = 1; for (; n; n >>= 1, x *= x) if (n & 1) r *= x; return r; }
int main(void) {
    volatile double one = 1; volatile float small = 0.75f; volatile int three = 3;
    Vec d, e; double a, b, s = 0, v[4]; float f = small; int i, j, n = three;
    d.x = one; d.y = 2; d.z = -3; e.x = 0.5; e.y = d.x * 4; e.z = d.y;
    a = dot(d, e); b = a * a - dot(d, d) + 1; printf("%g %g\n", a, b);
    printf("%g %g %g\n", both(3), both(a) * 2 - both(b), -(a * b) * half(-a));
    printf("%g %.0f %.0f\n", deep(2, 5), wide(one), fact(10));
    f = f * f - third(f) * 2; f = (float)(f * 2 + half(f)) - third(f + 1); printf("%g\n", f);
    i = whole(a * b) + (int)(a * 2 - half(b)); printf("%d %d\n", i, (a * b > half(a)) + 2 * (a + b < half(b) - dot(d, e)));
    for (i = 0; i < 4; i++) { v[i] = i * one - half(i); for (j = 0; j < 3; j++) { s += v[i] * v[i] - pick(v[i] + j, i + j); v[i] = s * 0.25 - half(v[i]) * (j + one); } }
    printf("%g %g %g %g %g\n", s, v[0], v[1], v[2], v[3]);
    a = (s * 2) + (s > 0 ? half(s) : pick(s, n)); b = (a - 1) * (n && half(a) < a) + (a + 2) * pick(a, 2); printf("%g %g\n", a, b);
    a = (one + 2) * pointer(a) - sqrt(one + 3) * pow(one + 1, n); printf("%g %g\n", a, back(one));
    { double x = one; x = (x + 1) * half(3) > 2 ? 5 : 6; s = (x * 2) - ((x - 1) * half(x) - (x + 1) * half(x)); s -= x * s - half(s); s *= (x + s) - half(x); printf("%g %g\n", x, s); }
    { int k = 7; long long l = three; s = k * 0.5 + half(k) * l - (k + 0.25) * whole(half(l * 5)); printf("%g %d\n", s, calls); }
    for (i = 0; i < 4; i++) printf("%.0f %d %g\n", ends(i * one), iends(i * three), power(i + 0.5, 5 + i));
    i = 1; j = (i++, i *= 3, i + 1); a = (b = i, b -= 2, b * 2); printf("%d %d %g %g\n", i, j, a, b);
    return 0;
}
