int printf(const char *, ...);
double sqrt(double); double fabs(double); double pow(double, double); double round(double); float sqrtf(float);
typedef union { double d; unsigned long long u; } Bits;
typedef union { float f; unsigned u; } Bits32;
static unsigned long long bits(double d) { Bits b; b.d = d; return b.u; }
static unsigned bits32(float f) { Bits32 b; b.f = f; return b.u; }

double constants[] = {0.1, 1e308, 4.9e-324, 2.2250738585072011e-308, 1.7976931348623157e308, 123456789012345678901234567890.0,
    9007199254740993.0, 0.500000000000000166533453693773481063544750213623046875, 3.14159265358979323846, 1e-5, .5, 5., 0x1.8p3, 0x1.fffffffffffff8p0, 1e23, 8.5e-46, 0e10, 1.5L};
float singles[] = {0.1f, 1e38f, 1.4e-45f, 3.4028235e38f, 16777217.0f, 1.17549435e-38f, 0.3, 7, 1.00000017881393432617187499f};
double folded[] = {1.0 / 3, -2.5 * 4, 1e300 * 1e10, 1.0 - 0.9, 0.1 + 0.2, (float)0.1, (int)-3.99, 7 / 2, 7 / 2., 1 ? 2.5 : 1, -0.0, 1e-300 * 1e-300, 5e-324 / 2, 3u - 4, (unsigned char)200.7, 18446744073709551615ull, 1e16 + 1};
int compared[] = {1.0 < 2, 2.5 >= 2.5, 0.0 == -0.0, 1.5 != 1.5, !0.0, 0.1f == 0.1, (int)1e9, 2.9 > 2 && 1.0};
_Bool truth = 0.25;

static double mean(const double *v, int n) { double s = 0; for (int i = 0; i < n; i++) s += v[i]; return n ? s / n : 0.0; }
static float mixed(int a, float b, double c, char d, float e, double f, long long g) { return a + b * c - d / e + f * g; }
static double newton(double x) { double r = x; for (int i = 0; i < 40; i++) r = 0.5 * (r + x / r); return r; }
static float half(float x) { return x / 2; }
static unsigned long long to_u64(double d) { return d; }
static double from_u64(unsigned long long u) { return u; }
static float from_u64f(unsigned long long u) { return u; }
struct vec { double x, y; }; struct small { float a, b; };
static struct vec scale(struct vec v, double k) { v.x *= k; v.y *= k; return v; }
static struct small swap(struct small s) { struct small r = {s.b, s.a}; return r; }

int main(void) {
    for (int i = 0; i < (int)(sizeof constants / sizeof *constants); i++) printf("%016llx ", bits(constants[i])); printf("\n");
    for (int i = 0; i < (int)(sizeof singles / sizeof *singles); i++) printf("%08x ", bits32(singles[i])); printf("\n");
    for (int i = 0; i < (int)(sizeof folded / sizeof *folded); i++) printf("%016llx ", bits(folded[i])); printf("\n");
    for (int i = 0; i < 8; i++) printf("%d ", compared[i]); printf("%d\n", truth);
    printf("%.10f %.3f %g %s\n", mean(constants + 8, 4), newton(2), sqrt(2.0), fabs(-1.5) == 1.5 ? "abs" : "bad");
    printf("%f %f\n", mixed(1, 2.5f, 3.25, 'a', 0.5f, 1e3, -7), half(3));
    double d = 1e10, z = 0, nan = z / z, inf = 1 / z; float f = 0.1f;
    printf("%d %d %d %d %d %d\n", nan == nan, nan != nan, nan < 1, nan > 1, nan <= 1, !(nan >= 1));
    printf("%d %d %d\n", inf > 1e308, -inf < 0, inf == inf);
    printf("%lld %d %u %d\n", (long long)d, (int)-2.7, (unsigned)4e9, (char)65.9);
    printf("%llu %llu %016llx %016llx %08x\n", to_u64(1.8e19), to_u64(12.5), bits(from_u64(18446744073709551615ull)), bits(from_u64(9223372036854775809ull)), bits32(from_u64f(0x8000008000000001ull)));
    f += 0.2; f *= 3; f -= 1; f /= 7; printf("%08x\n", bits32(f)); f++; --f; d++; d = -d; printf("%08x %.1f\n", bits32(f), d);
    int n = 10; n *= 1.55; n += 0.6; unsigned char c = 200; c *= 1.2; printf("%d %d\n", n, c);
    if (0.5) printf("true "); if (!z && !-z) printf("zero "); while (d < 0) d = 1; printf("%s\n", z ? "nonzero" : "done"); printf("%d %d\n", nan ? 1 : 0, z || 0.1f);
    struct vec v = scale((struct vec){1.5, -2}, 2); struct small s = swap((struct small){1, 2.5}); printf("%g %g %g %g\n", v.x, v.y, s.a, s.b);
    printf("%g %g %g %g\n", pow(2, 0.5), round(2.5), (double)sqrtf(2), (1, 2.5) + 1);
    double grid[2][2] = {{1, 2}, {3}}; grid[1][1] = grid[0][1]++ * grid[1][0]; printf("%g %g\n", grid[0][1], grid[1][1]);
    long double ld = 1.0L / 3; printf("%d %.15g\n", (int)sizeof ld, (double)ld);
    return 0;
}
