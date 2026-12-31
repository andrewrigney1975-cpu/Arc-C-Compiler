#pragma once
#define HUGE_VAL (1e300 * 1e300)
#define INFINITY ((float)HUGE_VAL)
#define HUGE_VALF INFINITY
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
// The DLLs do not export these.
static float acoshf(float x) { return (float)acosh(x); }
static float asinhf(float x) { return (float)asinh(x); }
static float atanhf(float x) { return (float)atanh(x); }
static float erff(float x) { return (float)erf(x); }
static float erfcf(float x) { return (float)erfc(x); }
static float expm1f(float x) { return (float)expm1(x); }
static float fabsf(float x) { return (float)fabs(x); }
static float lgammaf(float x) { return (float)lgamma(x); }
static float log1pf(float x) { return (float)log1p(x); }
static float logbf(float x) { return (float)logb(x); }
static float nearbyintf(float x) { return (float)nearbyint(x); }
static float tgammaf(float x) { return (float)tgamma(x); }
static float fdimf(float x, float y) { return (float)fdim(x, y); }
static float hypotf(float x, float y) { return (float)hypot(x, y); }
static float remainderf(float x, float y) { return (float)remainder(x, y); }
static float frexpf(float x, int *e) { return (float)frexp(x, e); }
static float ldexpf(float x, int e) { return (float)ldexp(x, e); }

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
