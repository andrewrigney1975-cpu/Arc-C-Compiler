#pragma once
#define HUGE_VAL (1e300 * 1e300)
#undef INFINITY // <float.h> has these too in C23
#undef NAN
#define INFINITY ((float)HUGE_VAL)
#define HUGE_VALF INFINITY
#define HUGE_VALL ((long double)HUGE_VAL)
#define FP_ILOGB0 (-2147483647 - 1)
#define FP_ILOGBNAN 2147483647
#define MATH_ERRNO 1
#define MATH_ERREXCEPT 2
#define math_errhandling MATH_ERREXCEPT
#define NAN (-(float)(INFINITY * 0.0F))
typedef float float_t;
typedef double double_t;
double acos(double);
double acosh(double);
double asin(double);
double asinh(double);
double atan(double);
double atanh(double);
double cbrt(double);
double ceil(double);
double cos(double);
double cosh(double);
double erf(double);
double erfc(double);
double exp(double);
double exp2(double);
double expm1(double);
double fabs(double);
double floor(double);
double lgamma(double);
double log(double);
double log10(double);
double log1p(double);
double log2(double);
double logb(double);
double nearbyint(double);
double rint(double);
double round(double);
double sin(double);
double sinh(double);
double sqrt(double);
double tan(double);
double tanh(double);
double tgamma(double);
double trunc(double);
double atan2(double, double);
double copysign(double, double);
double fdim(double, double);
double fmax(double, double);
double fmin(double, double);
double fmod(double, double);
double hypot(double, double);
double nextafter(double, double);
double pow(double, double);
double remainder(double, double);
double fma(double, double, double);
double frexp(double, int *);
int ilogb(double);
double ldexp(double, int);
double modf(double, double *);
double nan(const char *);
double remquo(double, double, int *);
double scalbn(double, int);
long lrint(double);
long lround(double);
long long llrint(double);
long long llround(double);
float acosf(float);
float asinf(float);
float atanf(float);
float cbrtf(float);
float ceilf(float);
float cosf(float);
float coshf(float);
float expf(float);
float exp2f(float);
float floorf(float);
float logf(float);
float log10f(float);
float log2f(float);
float rintf(float);
float roundf(float);
float sinf(float);
float sinhf(float);
float sqrtf(float);
float tanf(float);
float tanhf(float);
float truncf(float);
float atan2f(float, float);
float copysignf(float, float);
float fmaxf(float, float);
float fminf(float, float);
float fmodf(float, float);
float powf(float, float);
float fmaf(float, float, float);
float modff(float, float *);
float acoshf(float);
float asinhf(float);
float atanhf(float);
float erff(float);
float erfcf(float);
float expm1f(float);
float lgammaf(float);
float log1pf(float);
float logbf(float);
float nearbyintf(float);
float tgammaf(float);
float fdimf(float, float);
float remainderf(float, float);
float nextafterf(float, float);
float nanf(const char *);
float nexttowardf(float, long double);
float remquof(float, float, int *);
float scalblnf(float, long);
float scalbnf(float, int);
int ilogbf(float);
long lrintf(float);
long lroundf(float);
long long llrintf(float);
long long llroundf(float);
double nexttoward(double, long double);
double scalbln(double, long);
// The DLLs do not export these. long double is double here.
static float fabsf(float x) { return (float)fabs(x); }
static float hypotf(float x, float y) { return (float)hypot(x, y); }
static float frexpf(float x, int *e) { return (float)frexp(x, e); }
static float ldexpf(float x, int e) { return (float)ldexp(x, e); }
static long double acosl(long double x) { return acos((double)x); }
static long double acoshl(long double x) { return acosh((double)x); }
static long double asinl(long double x) { return asin((double)x); }
static long double asinhl(long double x) { return asinh((double)x); }
static long double atanl(long double x) { return atan((double)x); }
static long double atanhl(long double x) { return atanh((double)x); }
static long double cbrtl(long double x) { return cbrt((double)x); }
static long double ceill(long double x) { return ceil((double)x); }
static long double cosl(long double x) { return cos((double)x); }
static long double coshl(long double x) { return cosh((double)x); }
static long double erfl(long double x) { return erf((double)x); }
static long double erfcl(long double x) { return erfc((double)x); }
static long double expl(long double x) { return exp((double)x); }
static long double exp2l(long double x) { return exp2((double)x); }
static long double expm1l(long double x) { return expm1((double)x); }
static long double fabsl(long double x) { return fabs((double)x); }
static long double floorl(long double x) { return floor((double)x); }
static long double lgammal(long double x) { return lgamma((double)x); }
static long double logl(long double x) { return log((double)x); }
static long double log10l(long double x) { return log10((double)x); }
static long double log1pl(long double x) { return log1p((double)x); }
static long double log2l(long double x) { return log2((double)x); }
static long double logbl(long double x) { return logb((double)x); }
static long double nearbyintl(long double x) { return nearbyint((double)x); }
static long double rintl(long double x) { return rint((double)x); }
static long double roundl(long double x) { return round((double)x); }
static long double sinl(long double x) { return sin((double)x); }
static long double sinhl(long double x) { return sinh((double)x); }
static long double sqrtl(long double x) { return sqrt((double)x); }
static long double tanl(long double x) { return tan((double)x); }
static long double tanhl(long double x) { return tanh((double)x); }
static long double tgammal(long double x) { return tgamma((double)x); }
static long double truncl(long double x) { return trunc((double)x); }
static long double atan2l(long double x, long double y) { return atan2((double)x, (double)y); }
static long double copysignl(long double x, long double y) { return copysign((double)x, (double)y); }
static long double fdiml(long double x, long double y) { return fdim((double)x, (double)y); }
static long double fmaxl(long double x, long double y) { return fmax((double)x, (double)y); }
static long double fminl(long double x, long double y) { return fmin((double)x, (double)y); }
static long double fmodl(long double x, long double y) { return fmod((double)x, (double)y); }
static long double hypotl(long double x, long double y) { return hypot((double)x, (double)y); }
static long double nextafterl(long double x, long double y) { return nextafter((double)x, (double)y); }
static long double powl(long double x, long double y) { return pow((double)x, (double)y); }
static long double remainderl(long double x, long double y) { return remainder((double)x, (double)y); }
static long double fmal(long double x, long double y, long double z) { return fma((double)x, (double)y, (double)z); }
static long double frexpl(long double x, int *e) { return frexp((double)x, e); }
static long double ldexpl(long double x, int e) { return ldexp((double)x, e); }
static long double modfl(long double x, long double *whole) { double w, part = modf((double)x, &w); *whole = w; return part; }
static long double nanl(const char *s) { return nan(s); }
static long double nexttowardl(long double x, long double y) { return nextafter((double)x, (double)y); }
static long double remquol(long double x, long double y, int *q) { return remquo((double)x, (double)y, q); }
static long double scalblnl(long double x, long n) { return scalbln((double)x, n); }
static long double scalbnl(long double x, int n) { return scalbn((double)x, n); }
static int ilogbl(long double x) { return ilogb((double)x); }
static long lrintl(long double x) { return lrint((double)x); }
static long lroundl(long double x) { return lround((double)x); }
static long long llrintl(long double x) { return llrint((double)x); }
static long long llroundl(long double x) { return llround((double)x); }

// A float keeps its class as a double, except that a subnormal float becomes normal.
int _fpclass(double);
int _isnan(double);
int _finite(double);
#define FP_INFINITE 1
#define FP_NAN 2
#define FP_NORMAL (-1)
#define FP_SUBNORMAL (-2)
#define FP_ZERO 0
static int __arccc_class(double x, double least) {
    if (_isnan(x)) return FP_NAN;
    if (!_finite(x)) return FP_INFINITE;
    return x == 0 ? FP_ZERO : fabs(x) < least ? FP_SUBNORMAL : FP_NORMAL;
}
#define fpclassify(x) __arccc_class(x, sizeof(x) == 4 ? 1.1754943508222875e-38 : 2.2250738585072014e-308)
#define isfinite(x) (_finite(x) != 0)
#define isinf(x) (fpclassify(x) == FP_INFINITE)
#define isnan(x) (_isnan(x) != 0)
#define isnormal(x) (fpclassify(x) == FP_NORMAL)
#define signbit(x) (copysign(1.0, x) < 0)
#define isunordered(x, y) (_isnan(x) || _isnan(y))
#define isgreater(x, y) ((x) > (y))
#define isgreaterequal(x, y) ((x) >= (y))
#define isless(x, y) ((x) < (y))
#define islessequal(x, y) ((x) <= (y))
#define islessgreater(x, y) ((x) < (y) || (x) > (y))
#if __STDC_VERSION__ >= 202311L
#define __STDC_VERSION_MATH_H__ 202311L
#define iszero(x) ((x) == 0)
#define issubnormal(x) (fpclassify(x) == FP_SUBNORMAL)
static double exp10(double x) { return pow(10, x); }
static float exp10f(float x) { return (float)pow(10, x); }
static double roundeven(double x) { return fabs(x) < 4503599627370496 ? copysign(x - remainder(x, 1), x) : x; }
static float roundevenf(float x) { return (float)roundeven(x); }
// A NaN is the result of the first two functions, and ignored by the other two. -0 is less than 0.
static double fmaximum(double x, double y) { return _isnan(x) ? x : _isnan(y) ? y : x > y || (x == y && copysign(1, x) > 0) ? x : y; }
static double fminimum(double x, double y) { return _isnan(x) ? x : _isnan(y) ? y : x < y || (x == y && copysign(1, x) < 0) ? x : y; }
static double fmaximum_num(double x, double y) { return _isnan(x) ? y : _isnan(y) ? x : fmaximum(x, y); }
static double fminimum_num(double x, double y) { return _isnan(x) ? y : _isnan(y) ? x : fminimum(x, y); }
static float fmaximumf(float x, float y) { return (float)fmaximum(x, y); }
static float fminimumf(float x, float y) { return (float)fminimum(x, y); }
static float fmaximum_numf(float x, float y) { return (float)fmaximum_num(x, y); }
static float fminimum_numf(float x, float y) { return (float)fminimum_num(x, y); }
#define __ARCCC_PI 3.14159265358979323846
#define FP_INT_UPWARD 0
#define FP_INT_DOWNWARD 1
#define FP_INT_TOWARDZERO 2
#define FP_INT_TONEARESTFROMZERO 3
#define FP_INT_TONEAREST 4
#define FP_LLOGB0 (-2147483647L - 1)
#define FP_LLOGBNAN 2147483647L
#define iscanonical(x) ((void)sizeof(x), 1)
#define issignaling(x) _Generic((x), float: __arccc_signalf((float)(x)), default: __arccc_signal((double)(x)))
#define iseqsig(x, y) ((x) <= (y) && (x) >= (y))
static unsigned long long __arccc_bits(double x) { return *(unsigned long long *)&x; }
static double __arccc_from(unsigned long long v) { return *(double *)&v; }
static int __arccc_signal(double x) { unsigned long long v = __arccc_bits(x); return _isnan(x) && !(v >> 51 & 1); }
static int __arccc_signalf(float x) { unsigned v = *(unsigned *)&x; return (v & 0x7fffffff) > 0x7f800000 && !(v >> 22 & 1); }
static double acospi(double x) { return acos(x) / __ARCCC_PI; }
static double asinpi(double x) { return asin(x) / __ARCCC_PI; }
static double atanpi(double x) { return atan(x) / __ARCCC_PI; }
static double atan2pi(double y, double x) { return atan2(y, x) / __ARCCC_PI; }
// fmod is exact, so large multiples of pi lose nothing, and multiples of a quarter turn are exact.
static double sinpi(double x) {
    if (!_finite(x)) return x - x;
    double r = fabs(fmod(x, 2)), v; // from 0 up to 2
    int minus = r >= 1;
    if (minus) r -= 1;
    if (r > 0.5) r = 1 - r;
    v = r == 0.5 ? 1 : r > 0.25 ? cos((0.5 - r) * __ARCCC_PI) : sin(r * __ARCCC_PI);
    return r == 0 ? copysign(0, x) : minus != (x < 0) ? -v : v;
}
static double cospi(double x) {
    if (!_finite(x)) return x - x;
    double r = fabs(fmod(x, 2)), v;
    if (r > 1) r = 2 - r;
    int minus = r > 0.5;
    if (minus) r = 1 - r;
    v = r == 0.5 ? 0 : r > 0.25 ? sin((0.5 - r) * __ARCCC_PI) : cos(r * __ARCCC_PI);
    return minus ? -v : v;
}
static double tanpi(double x) {
    if (!_finite(x)) return x - x;
    double r = fmod(x, 1), a = fabs(r);
    if (a == 0) return copysign(0, fmod(x, 2) == 0 ? x : -x);
    if (a == 0.5) return (fabs(fmod(x, 2)) == 0.5) == (x > 0) ? HUGE_VAL : -HUGE_VAL;
    if (a == 0.25 || a == 0.75) return (a == 0.25) == (x > 0) ? 1 : -1;
    return sinpi(r) / cospi(r);
}
static double exp2m1(double x) { return fabs(x) < 1 ? expm1(x * 0.693147180559945309417) : exp2(x) - 1; }
static double exp10m1(double x) { return fabs(x) < 0.3 ? expm1(x * 2.30258509299404568402) : pow(10, x) - 1; }
static double logp1(double x) { return log1p(x); }
static double log2p1(double x) { return fabs(x) < 0.5 ? log1p(x) / 0.693147180559945309417 : log2(1 + x); }
static double log10p1(double x) { return fabs(x) < 0.5 ? log1p(x) / 2.30258509299404568402 : log10(1 + x); }
static double rsqrt(double x) { return 1 / sqrt(x); }
static double nextup(double x) { return nextafter(x, HUGE_VAL); }
static double nextdown(double x) { return nextafter(x, -HUGE_VAL); }
static float nextupf(float x) { return nextafterf(x, INFINITY); }
static float nextdownf(float x) { return nextafterf(x, -INFINITY); }
static double pown(double x, long long n) {
    if (n >= -9007199254740992 && n <= 9007199254740992) return pow(x, (double)n);
    return n & 1 ? copysign(pow(fabs(x), (double)n), x) : pow(x, (double)n); // a double loses that n is odd
}
static double powr(double x, double y) {
    if (_isnan(x) || _isnan(y)) return x + y;
    if (x < 0 || (x == 0 && y == 0) || (x == HUGE_VAL && y == 0) || (x == 1 && !_finite(y))) return NAN;
    return pow(fabs(x), y);
}
static double rootn(double x, long long n) {
    if (!n || (x < 0 && !(n & 1))) return _isnan(x) ? x : NAN;
    if (n == 1) return x;
    double a = fabs(x), r = n == 2 ? sqrt(a) : n == 3 ? cbrt(a) : pow(a, 1.0 / (double)n);
    if (_finite(r) && r != 0 && n > 3 && n < 1024) { // 1/n is not exact: one step of Newton's method
        double p = pow(r, (double)(n - 1));
        if (_finite(p) && p > 1e-290) r -= (r - a / p) / (double)n;
    }
    return n & 1 ? copysign(r, x) : r;
}
static double compoundn(double x, long long n) {
    if (x < -1) return NAN;
    return !n ? 1 : n == 1 ? 1 + x : exp((double)n * log1p(x));
}
static long llogb(double x) { return ilogb(x); }
static double __arccc_fromfp(double x, int way, unsigned width, int sign) {
    double r = way == FP_INT_UPWARD ? ceil(x) : way == FP_INT_DOWNWARD ? floor(x) : way == FP_INT_TOWARDZERO ? trunc(x) : way == FP_INT_TONEARESTFROMZERO ? round(x) : roundeven(x);
    if (!width || !_finite(x)) return NAN;
    double top = width > 1100 ? HUGE_VAL : ldexp(1, (int)width - sign); // one past the largest
    return r >= top || r < (sign ? -top : 0) ? NAN : r;
}
static double fromfp(double x, int way, unsigned width) { return __arccc_fromfp(x, way, width, 1); }
static double ufromfp(double x, int way, unsigned width) { return __arccc_fromfp(x, way, width, 0); }
#define fromfpx fromfp // the flag for an inexact result may always be raised
#define ufromfpx ufromfp
#define fromfpxf fromfpf
#define ufromfpxf ufromfpf
#define fromfpxl fromfpl
#define ufromfpxl ufromfpl
static double fmaximum_mag(double x, double y) { double a = fabs(x), b = fabs(y); return a > b ? x : b > a ? y : fmaximum(x, y); }
static double fminimum_mag(double x, double y) { double a = fabs(x), b = fabs(y); return a < b ? x : b < a ? y : fminimum(x, y); }
static double fmaximum_mag_num(double x, double y) { return _isnan(x) ? y : _isnan(y) ? x : fmaximum_mag(x, y); }
static double fminimum_mag_num(double x, double y) { return _isnan(x) ? y : _isnan(y) ? x : fminimum_mag(x, y); }
static int canonicalize(double *to, const double *x) { *to = *x; return 0; }
static int canonicalizef(float *to, const float *x) { *to = *x; return 0; }
static int canonicalizel(long double *to, const long double *x) { *to = *x; return 0; }
static long long __arccc_order(unsigned long long v) { return v >> 63 ? -(long long)(v & 0x7fffffffffffffff) - 1 : (long long)v; }
static int totalorder(const double *x, const double *y) { return __arccc_order(__arccc_bits(*x)) <= __arccc_order(__arccc_bits(*y)); }
static int totalordermag(const double *x, const double *y) { return (__arccc_bits(*x) & 0x7fffffffffffffff) <= (__arccc_bits(*y) & 0x7fffffffffffffff); }
static double getpayload(const double *x) { return _isnan(*x) ? (double)(__arccc_bits(*x) & 0x7ffffffffffff) : -1; }
static int setpayload(double *to, double v) {
    int ok = v >= 0 && v < 2251799813685248 && v == trunc(v);
    *to = ok ? __arccc_from(0x7ff8000000000000 | (unsigned long long)v) : 0;
    return !ok;
}
static int setpayloadsig(double *to, double v) {
    int ok = v > 0 && v < 2251799813685248 && v == trunc(v);
    *to = ok ? __arccc_from(0x7ff0000000000000 | (unsigned long long)v) : 0;
    return !ok;
}
static float acospif(float x) { return (float)acospi(x); }
static long double acospil(long double x) { return (long double)acospi(x); }
static float asinpif(float x) { return (float)asinpi(x); }
static long double asinpil(long double x) { return (long double)asinpi(x); }
static float atanpif(float x) { return (float)atanpi(x); }
static long double atanpil(long double x) { return (long double)atanpi(x); }
static float cospif(float x) { return (float)cospi(x); }
static long double cospil(long double x) { return (long double)cospi(x); }
static float sinpif(float x) { return (float)sinpi(x); }
static long double sinpil(long double x) { return (long double)sinpi(x); }
static float tanpif(float x) { return (float)tanpi(x); }
static long double tanpil(long double x) { return (long double)tanpi(x); }
static float exp2m1f(float x) { return (float)exp2m1(x); }
static long double exp2m1l(long double x) { return (long double)exp2m1(x); }
static float exp10m1f(float x) { return (float)exp10m1(x); }
static long double exp10m1l(long double x) { return (long double)exp10m1(x); }
static float log2p1f(float x) { return (float)log2p1(x); }
static long double log2p1l(long double x) { return (long double)log2p1(x); }
static float log10p1f(float x) { return (float)log10p1(x); }
static long double log10p1l(long double x) { return (long double)log10p1(x); }
static float logp1f(float x) { return (float)logp1(x); }
static long double logp1l(long double x) { return (long double)logp1(x); }
static float rsqrtf(float x) { return (float)rsqrt(x); }
static long double rsqrtl(long double x) { return (long double)rsqrt(x); }
static long double nextupl(long double x) { return (long double)nextup(x); }
static long double nextdownl(long double x) { return (long double)nextdown(x); }
static float atan2pif(float x, float y) { return (float)atan2pi(x, y); }
static long double atan2pil(long double x, long double y) { return (long double)atan2pi(x, y); }
static float powrf(float x, float y) { return (float)powr(x, y); }
static long double powrl(long double x, long double y) { return (long double)powr(x, y); }
static float fmaximum_magf(float x, float y) { return (float)fmaximum_mag(x, y); }
static long double fmaximum_magl(long double x, long double y) { return (long double)fmaximum_mag(x, y); }
static float fminimum_magf(float x, float y) { return (float)fminimum_mag(x, y); }
static long double fminimum_magl(long double x, long double y) { return (long double)fminimum_mag(x, y); }
static float fmaximum_mag_numf(float x, float y) { return (float)fmaximum_mag_num(x, y); }
static long double fmaximum_mag_numl(long double x, long double y) { return (long double)fmaximum_mag_num(x, y); }
static float fminimum_mag_numf(float x, float y) { return (float)fminimum_mag_num(x, y); }
static long double fminimum_mag_numl(long double x, long double y) { return (long double)fminimum_mag_num(x, y); }
static float pownf(float x, long long n) { return (float)pown(x, n); }
static long double pownl(long double x, long long n) { return (long double)pown(x, n); }
static float rootnf(float x, long long n) { return (float)rootn(x, n); }
static long double rootnl(long double x, long long n) { return (long double)rootn(x, n); }
static float compoundnf(float x, long long n) { return (float)compoundn(x, n); }
static long double compoundnl(long double x, long long n) { return (long double)compoundn(x, n); }
static float fromfpf(float x, int way, unsigned width) { return (float)fromfp(x, way, width); }
static long double fromfpl(long double x, int way, unsigned width) { return (long double)fromfp(x, way, width); }
static float ufromfpf(float x, int way, unsigned width) { return (float)ufromfp(x, way, width); }
static long double ufromfpl(long double x, int way, unsigned width) { return (long double)ufromfp(x, way, width); }
static long llogbf(float x) { return ilogb(x); }
static long llogbl(long double x) { return ilogb(x); }
static long double exp10l(long double x) { return exp10(x); }
static long double roundevenl(long double x) { return roundeven(x); }
static long double fmaximuml(long double x, long double y) { return fmaximum(x, y); }
static long double fminimuml(long double x, long double y) { return fminimum(x, y); }
static long double fmaximum_numl(long double x, long double y) { return fmaximum_num(x, y); }
static long double fminimum_numl(long double x, long double y) { return fminimum_num(x, y); }
#endif
