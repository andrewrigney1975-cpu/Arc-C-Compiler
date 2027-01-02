/* Floating-point constants as operands, arguments, results and initial values. */
#include <stdio.h>
#include <math.h>
static double table[3] = {1.5, -2.25, 1e10};
static float ftable[] = {0.1f, 2, -3.5};
static double area(double r) { return 3.14159265358979 * r * r; }
static float scale(float x) { return x * 1.1f + .5f; }
static double choose(int n) { return n == 0 ? 0.0 : n == 1 ? -0.0 : n == 2 ? 1e-310 : n == 3 ? 2.5f : 7; }
static int order(double x) { return (x < 0.5) + (0.5 < x) * 2 + (x == 0.75) * 4 + (x >= -1.5) * 8 + (2.0 != x) * 16; }
struct mixed { float f; double d; int i; };
int main(void) {
    volatile double one = 1; volatile float small = 0.1f;
    double x = 2.5, sum = 0, *p = &x, list[4] = {0.25, 1, 1.0 / 3}; float f = 1.25f; int i;
    const char *text = "strings stay in place";
    struct mixed m = {0.3, 0.3f, 3.99};
    x += 1.5; x *= one + 0.5; *p -= 0.125; printf("%.17g %.9g %s\n", x, f, text);
    f += 0.1; printf("%.9g ", f); f = f * 0.1f + small * 0.1; printf("%.9g %d %d\n", f, small == 0.1, small == 0.1f);
    printf("%.17g %.9g %.17g %d\n", m.f + 0.7, m.f + 0.7f, m.d * 1e-3, m.i);
    for (i = 0; i < 5; i++) { sum += choose(i) * 1e300 * 1e-290; sum += order(i * 0.25) * 0.01; sum = sum * 0.5 + 1.0; }
    printf("%.17g %g %g\n", sum, 1 / choose(1) < 0 ? -1.0 : 1.0, fabs(-7.5));
    printf("%.17g %.9g %.17g %.9g\n", area(2.0), scale(3.0f), table[1] * 2.0 + table[2], ftable[0] + ftable[2] * 4.f);
    printf("%.17g %.17g %d %u\n", pow(2.0, 0.5), sqrt(2.0) - 1.4142135623730951, (int)(one * 1234.56), (unsigned)(one * 4e9));
    printf("%.17g %.17g %.17g\n", list[0] + list[1] + list[2] + list[3], -(one * 1e-3), 1.0 - one * 0.9);
    printf("%d %d %d\n", one < 1e308 * 10, 0x1.8p1 == one * 3.0, (one ? 2.5 : 3.5) > 2.25);
    return (int)(one * 3.0);
}
