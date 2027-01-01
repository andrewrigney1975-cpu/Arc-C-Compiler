#pragma once
// Constants are worked out by the compiler, with the default rounding.
typedef struct { unsigned long control, status; } fenv_t;
typedef unsigned long fexcept_t;
#define FE_INEXACT 1
#define FE_UNDERFLOW 2
#define FE_OVERFLOW 4
#define FE_DIVBYZERO 8
#define FE_INVALID 16
#define FE_ALL_EXCEPT 31
#define FE_TONEAREST 0
#define FE_DOWNWARD 0x100
#define FE_UPWARD 0x200
#define FE_TOWARDZERO 0x300
int feclearexcept(int);
int fegetenv(fenv_t *);
int fegetexceptflag(fexcept_t *, int);
int fegetround(void);
int feholdexcept(fenv_t *);
int fesetenv(const fenv_t *);
int fesetexceptflag(const fexcept_t *, int);
int fesetround(int);
int fetestexcept(int);
static const fenv_t __arccc_fenv = {0, 0};
#define FE_DFL_ENV (&__arccc_fenv)
static int feraiseexcept(int which) {
    static volatile double zero = 0, one = 1, three = 3, large = 1e300, small = 1e-300;
    volatile double result;
    if (which & FE_INVALID) result = zero / zero;
    if (which & FE_DIVBYZERO) result = one / zero;
    if (which & FE_OVERFLOW) result = large * large;
    if (which & FE_UNDERFLOW) result = small * small;
    if (which & FE_INEXACT) result = one / three;
    return 0;
}
static int feupdateenv(const fenv_t *env) {
    int raised = fetestexcept(FE_ALL_EXCEPT);
    return fesetenv(env) ? 1 : feraiseexcept(raised);
}
#if __STDC_VERSION__ >= 202311L
#define __STDC_VERSION_FENV_H__ 202311L
typedef unsigned long femode_t;
#define FE_DFL_MODE ((const femode_t *)0)
static int fegetmode(femode_t *mode) { *mode = fegetround(); return 0; }
static int fesetmode(const femode_t *mode) { return fesetround(mode ? (int)*mode : FE_TONEAREST); }
static int fesetexcept(int which) { // without raising them
    fenv_t env;
    int had = fetestexcept(FE_ALL_EXCEPT);
    feraiseexcept(which);
    return feclearexcept(FE_ALL_EXCEPT & ~(had | which));
}
static int fetestexceptflag(const fexcept_t *flag, int which) {
    fexcept_t now;
    fegetexceptflag(&now, FE_ALL_EXCEPT);
    fesetexceptflag(flag, FE_ALL_EXCEPT);
    int set = fetestexcept(which);
    fesetexceptflag(&now, FE_ALL_EXCEPT);
    return set;
}
#endif
