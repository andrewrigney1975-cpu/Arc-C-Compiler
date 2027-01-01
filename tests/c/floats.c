// Floating-point values in registers: across calls, through conversions, and mixed with integers.
#include <math.h>
#include <stdio.h>
static int calls; static double twice(double x) { calls++; return 2 * x; }
static float single(float x, int n, double y, float z) { return x * n + (float)y - z; }
static double six(double a, float b, double c, float d, double e, float f) { return a + 10 * b + 100 * c + 1000 * d + 10000 * e + 100000 * f; }
static double mixed(int a, double b, int c, double d, int e, double f) { return a - b + c * d - e / f; }
static int count(double x) { return (int)x; }
static float narrow(double x) { return x; } static double widen(float x) { return x; } static long long big(double x) { return x; }
static double pick(int n, double a, double b) { return n ? a : b; }
int main(void) {
    double a = 1.5, b = -2.25, c = 3, d[4] = {1, 2, 3, 4}, *p = d; float f = 0.1f, g = 7; int i = 3; unsigned long long u = 18446744073709551615ull; double (*fn)(double) = twice;
    printf("%.17g\n", a + twice(b) * twice(c)); printf("%.17g\n", (a + b) * (a - twice(c)) / (b - twice(a) * (c + 1))); printf("%.17g\n", twice(twice(a) + twice(b)) - fn(c) * (a + fn(b)));
    printf("%.17g\n", six(a, f, b, g, c, f)); printf("%.17g\n", six(a + b, f * g, a * b, f + g, a - b, f - g)); printf("%.17g\n", six(twice(a), f, twice(b) + 1, g, twice(c), f)); printf("%.17g\n", mixed(1, a, 2, b, 3, c)); printf("%.17g\n", mixed(i, a * b, i + 1, b * c, count(c), twice(c)));
    printf("%.9g %.9g\n", single(f, i, a, g), single(f * g, i * 2, a * b, f + f)); printf("%.17g %.17g\n", a * i + f, ((double)(f * i) + u) / 1e15); printf("%.17g %lld %d\n", widen(narrow(0.1)) + 1, big(-1e15) / 7, count(a * 10) + count(b));
    printf("%g %g %g\n", a + (b, c), a * (i ? b : c), (i > 5 ? a : b) * (i < 5 ? 2 : 3.5)); printf("%g %g\n", pick(a > b, a + 1, b + 1), pick(a < b, a + 1, b + 1)); printf("%g %g\n", ((((a)) + ((b)))), -(a + b) - -c);
    a += b * c; b -= f; c *= a + b; f += a; f /= 3; g = a = b + 1; printf("%.17g %.17g %.17g %.9g %.9g\n", a, b, c, f, g); i += a * 10; i *= 1.5; printf("%d\n", i); a = (b += 2) * 2; printf("%g %g\n", a, b); a++; --b; f++; printf("%g %g %g\n", a++, --b, f--); printf("%g\n", f);
    for (i = 0; i < 4; i++) { p[i] = p[3 - i] * p[i] + i; d[i] += *p++ / 2; p--; } printf("%g %g %g %g\n", d[0], d[1], d[2], d[3]); printf("%d %d %d %d\n", a * b > c, a + b <= twice(b), !(a - a), (a && b) + (f || 0.0));
    printf("%.17g\n", 1 - (2 - (3 - (4 - (5 - (6 - (7 - (8 - (9 - a) * b) * b) * b) * b) * b) * b) * b) * b); printf("%.17g\n", ((a + b) * (a - b) + (a * b - c) * (b - c)) / (((a + 1) * (b + 2) - (c + 3) * (a + 4)) * ((a - 1) / (b - 2) + (c - 3) / (a - 4)))); printf("%.17g %.17g\n", sqrt(a * a + b * b), fabs(-a) + floor(b) * pow(2, 0.5));
    { double x = 0.0, z = -x, n = x / z; printf("%d %d %d %d\n", n == n, n != n, x == z, 1 / z < -1e300); printf("%d %d\n", (n < 1) + (n > 1) * 2, a < n || b > n); double s = 0; while (s < 1e3) s = s * 1.5 + 1; do s /= 3; while (s > 1); printf("%.17g\n", s); } printf("%d\n", calls); (void)(a + b); a + b; return (int)(twice(a) * 0);
}
