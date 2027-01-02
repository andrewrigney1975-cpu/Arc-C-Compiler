/* Elements of arrays as operands of an instruction. */
#include <stdio.h>
#define N 24
static int gi[N]; static unsigned gu[N]; static long long gl[N]; static double gd[N]; static float gf[N]; static short gs[N]; static int *gp[N];
struct box { int pad, v[N]; double d[N]; } box;
static int counter;
static int next(void) { return ++counter; }
static int change(int *p, int i) { p[i] += 5; return 1; }
static int find(const int *v, int n, int x) { int i; for (i = 0; i < n; i++) if (v[i] == x) return i; return -1; }
static int where(const int *v, int lo, int hi, int x) { while (lo < hi) { int mid = (lo + hi) / 2; if (v[mid] < x) lo = mid + 1; else hi = mid; } return lo; }
static double dot(const double *a, const double *b, int n) { double s = 0; int i; for (i = 0; i < n; i++) s += a[i] * b[i]; return s; }
static float fdot(const float *a, const float *b, unsigned n) { float s = 0; while (n--) s += a[n] * b[n]; return s; }
static int sums(struct box *b, signed char i, unsigned char j, long long k) {
    int s = 0;
    s += b->v[i]; s -= b->v[j]; s ^= b->v[k]; s |= (b->v[i + 1]); s *= b->v[j - 1]; s &= ~b->v[k * 2];
    return s + (s + b->v[i]) * (3 + b->v[j]) + (b->v[i] < b->v[j]) * 2 + (b->v[k] >= 7) * 4 + (b->v[k] != b->v[i]) * 8;
}
int main(void) {
    int li[N], i, j, k, s = 0, m[5][6]; double ld[N], d = 0; float f = 0; long long l = 0; unsigned u = 0;
    volatile int vi[3] = {1, 2, 3};
    for (i = 0; i < N; i++) {
        li[i] = i * 7 - 40; gi[i] = i * i - 50; gu[i] = i * 2654435761u; gl[i] = (long long)i * i * 1234567891; gd[i] = i * 0.75 - 4; gf[i] = i * 0.5f;
        gs[i] = (short)(i * -300); gp[i] = &gi[N - 1 - i]; ld[i] = 10 - i; box.v[i] = i * 3 + 1; box.d[i] = 1.0 / (i + 1);
    }
    for (i = 0; i < 5; i++) for (j = 0; j < 6; j++) m[i][j] = i * 10 - j;
    for (i = 0; i < N; i++) { s += li[i]; s ^= gi[i]; u += gu[i]; u ^= gu[N - 1 - i]; l += gl[i]; l -= li[i]; s += gs[i]; d += gd[i] * ld[i]; d -= gd[i]; f += gf[i]; f *= 1.0f / (gf[i] + 1); d += gf[i]; l ^= gu[i]; }
    printf("%d %u %lld %.10g %.6g\n", s, u, l, d, f);
    for (i = k = 0; i < N; i++) {
        k = k * 3 + (li[i] < gi[i]) + 2 * (gi[i] > i) + 4 * (gi[i] == 14) + 8 * (gd[i] < ld[i]) + 16 * (gd[i] >= 2.5) + 32 * (gl[i] > 5000000000ll) + 64 * (gu[i] > 2147483648u) + 128 * (gf[i] != 3.0f) + 256 * (1 == gi[i]) + 512 * (gp[i] == &gi[i]) + 1024 * (gp[i] < gp[0]);
        if (gi[i] < 1000 && li[i] > -1000 && !(gl[i] == 0)) k++;
        if (gd[i] == 0.5 || gd[i] != ld[i]) k ^= 5;
        k &= 0xffffff;
    }
    printf("%d %d %d %d\n", k, find(gi, N, 50), find(li, N, 1), where(box.v, 0, N, 40));
    printf("%.10g %.6g %d\n", dot(gd, ld, N), fdot(gf, gf, N), sums(&box, 3, 9, 4));
    for (i = 0, s = 0; i < 5; i++) for (j = 0; j < 6; j++) { int t = 0; for (k = 0; k < 5; k++) t += m[i][k] * m[k][j]; s = s * 3 + t; s &= 0xfffff; }
    printf("%d\n", s);
    i = 2; s = 100;
    s += li[i] + next() * li[i]; s += gi[next()] + gi[next()] - gi[i++]; s += li[i] * (i + 3);
    s = s + li[i] + change(li, 9) * 2; s += (li[i] > gi[i]) + change(gi, i); s -= *(gi + i) + i[gi]; s += vi[i - 1] * vi[i - 2] + (vi[i - 3] < vi[i - 2]);
    printf("%d %d %d\n", s, i, counter);
    for (i = 0; i < 4; i++) { li[i] += li[i + 1]; li[i] *= gi[i + 2]; gd[i] /= ld[i]; gl[i] += li[i]; gs[i] += li[i]; box.v[box.v[i]] -= box.v[i + 2]; }
    for (i = 0, l = 0; i < N; i++) l = (l * 5 + li[i] + gl[i] + gs[i] + box.v[i]) % 1000000007, d += gd[i];
    printf("%lld %.10g\n", l, d);
    return 0;
}
