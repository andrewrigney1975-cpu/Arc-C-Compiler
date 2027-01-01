// Operands that are used where they are, and the cases in which they must not be.
#include <stdio.h>
#include <math.h>
struct In { short s[3]; signed char c; unsigned f : 5, g : 9; double d; };
struct Out { int n; struct In in[2]; struct Out *next; };
static int g = 5; static double gd = 2.5; static struct Out so = {1, {{{1, 2, 3}, -4, 5, 6, 7.5}, {{-8, -9, 10}, 11, 12, 13, 14.5}}, 0};
static int bump(void) { g += 10; gd *= 2; so.in[1].s[1]--; return 1; }
static double scale(double x, float y, int n, long long m, signed char c, double z, float w) { return x * y + n - (double)m + c * z - w; }
static int order(int a, int b) { return a * 1000 + b; }
int main(void) {
    struct Out o = so, *p = &o; signed char c = -3; unsigned char uc = 250; short s = -300; unsigned u = 4000000000u; long long ll = -5000000000; float f = 1.5f; double d = -0.5, n = NAN; int i = 3, a[5] = {1, 2, 3, 4, 5}, *q = a + 1;
    o.next = &o;
    printf("%d\n", g + bump()); printf("%d\n", bump() + g); printf("%d\n", g - bump() * g); // the left side is read first
    printf("%g\n", gd + bump()); printf("%g\n", gd * bump());
    printf("%d\n", so.in[1].s[1] + bump()); printf("%d\n", p->next->in[1].s[1] + bump());
    printf("%lld %lld %lld %lld\n", c + ll, ll + u, (long long)s * uc, ll - c);
    printf("%d %d %d %d %d\n", a[c + 4], q[-1], *(q + uc - 249), (&a[4])[c], 2[a]);
    printf("%d %d %u %u\n", p->in[1].s[2], p->next->next->in[0].c, o.in[1].f, p->in[i - 2].g);
    o.in[i - 2].g += 500; o.in[0].f++; p->in[1].s[i - 1] -= 7; p->in[0].c *= -2; p->next->in[0].d /= 3; printf("%u %u %d %d %g\n", o.in[1].g, o.in[0].f, o.in[1].s[2], o.in[0].c, o.in[0].d);
    printf("%d%d%d%d%d%d\n", n < d, n > d, n <= d, n >= d, n == n, n != n);
    printf("%d%d%d%d\n", n < d ? 1 : 2, n >= d ? 1 : 2, !(n > d) ? 1 : 2, d == d ? 1 : 2);
    if (n < 1) puts("no"); else puts("unordered"); while (n > 1) puts("no"); if (!(d < 0 && n != 0)) puts("no");
    printf("%d %d %d\n", u > 5 ? 1 : 2, (int)u > 5 ? 1 : 2, c < uc && s < c || puts("no")); printf("%d %d\n", (i && d) + 1, (0 || ll) + (!f || !i));
    printf("%.10g\n", scale(d, f, i, ll, c, gd, 0.25f)); printf("%d %d\n", order(i, i + 1), order(a[i], *q));
    { int k = 5, t = k++ + 1; t += k--; t -= ++k; *q++ = k; *--q += 2; printf("%d %d %d %d\n", t, k, *q, (int)(q - a)); }
    { int k = i = 7; k = (i += 2, i * 2); printf("%d %d\n", k, i); printf("%d\n", (k = i) + 1); o = *p->next; *p = so; printf("%d\n", o.in[0].s[2]); printf("%d\n", (o = so).in[1].s[0]); }
    printf("%d %d %d\n", u >> 31, s >> 3, (int)(ll >> 32)); printf("%u %d %d %d\n", u % 7, s % 7, -s / 9, (int)(ll / 1000000)); printf("%d\n", (int)sizeof(a) / 4 + (1 ? 2 : g++) + (0 && g++)); printf("%d\n", g);
    { double m[3][3] = {{1, 2, 3}, {4, 5, 6}, {7, 8, 9}}, sum = 0; for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) sum += m[y][x] * m[x][y] - m[1][1] / (m[y][2] + 1); printf("%.12g\n", sum); }
    { unsigned char b[4] = {1, 2, 3, 4}; b[1] = b[2] + 254; b[3] ^= 0xff; b[0] <<= 7; b[2] = -1; printf("%d %d %d %d\n", b[0], b[1], b[2], b[3]); _Bool t = 5; t += 0.25; printf("%d\n", t); }
    printf("%d\n", ((((((((1 + i) * 2 + i) * 3 + i) * (i + (2 * i - (i + (3 * i - (i + (4 * i - (i + (5 * i - (i + 6 * (i - c))))))))))))))) ); // more slots than registers
    return 0;
}
