// More of what C23 adds to the library: binary numbers, UTF-8, and functions of <math.h> and <fenv.h>. Results are checked here.
#include <errno.h>
#include <stdio.h>
#ifdef __arccc__
#include <fenv.h>
#include <inttypes.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <uchar.h>
#include <wchar.h>
static int bad, done;
static void check(bool ok, int line) { done++; if (!ok) { bad++; printf("wrong: line %d\n", line); } }
#define CHECK(...) check((__VA_ARGS__), __LINE__)
static bool near(double x, double y) { return fabs(x - y) <= fabs(y) * 1e-15; }
static void binary() {
    char *end; wchar_t *wend; int a = 0, b = 0, n = 0; unsigned u = 0; int8_t i8 = 0; int64_t i64 = 0; char s[20]; double d = 0; float f = 0;
    CHECK(strtol("0b101z", &end, 0) == 5 && *end == 'z'); CHECK(strtol(" -0B11", &end, 2) == -3 && !*end); CHECK(strtol("0b2", &end, 0) == 0 && *end == 'b'); CHECK(strtol("0b1", 0, 16) == 0xb1);
    CHECK(strtoull("0b1111111111111111111111111111111111111111111111111111111111111111", 0, 0) == ~0ull); errno = 0; CHECK(strtol("0b100000000000000000000000000000000", 0, 0) == 2147483647 && errno == ERANGE);
    errno = 0; CHECK(strtol("-0b10000000000000000000000000000000", 0, 0) == -2147483647 - 1 && !errno); CHECK(strtoul("-0b1", 0, 0) == 4294967295u); CHECK(strtoll("-0b1", 0, 0) == -1); CHECK(strtoumax("0b11", 0, 0) == 3);
    CHECK(wcstol(L"0b110!", &wend, 0) == 6 && *wend == '!'); CHECK(wcstoull(L"0b10", 0, 2) == 2);
    CHECK(sscanf("101 0b11 0b111", "%b %b %i", &u, &a, &b) == 3 && u == 5 && a == 3 && b == 7); CHECK(sscanf("0x1f 017 9", "%i %i %i", &a, &b, &n) == 3 && a == 31 && b == 15 && n == 9);
    CHECK(sscanf("-5 123456789012 ab", "%w8d %w64d %2s%n", &i8, &i64, s, &n) == 3 && i8 == -5 && i64 == 123456789012 && !strcmp(s, "ab") && n == 18);
    CHECK(sscanf("0b1 2.5e1 -0x1.8p1 [xyz]", "%i %lf %f [%[^]]", &a, &d, &f, s) == 4 && d == 25 && f == -3 && !strcmp(s, "xyz")); CHECK(sscanf("12", "%1b%i", &u, &a) == 2 && u == 1 && a == 2); CHECK(sscanf("", "%b", &u) == EOF); CHECK(sscanf("2", "%b", &u) == 0);
    FILE *t = tmpfile(); if (t) { fputs("0b1010 x", t); rewind(t); CHECK(fscanf(t, "%i", &a) == 1 && a == 10 && getc(t) == ' '); fclose(t); }
    CHECK(strfromd(s, 20, "%.3f", 2.5) == 5 && !strcmp(s, "2.500")); CHECK(strfromd(s, 20, "%d", 2.5) < 0); CHECK(strfromd(s, 20, "%5f", 2.5) < 0); CHECK(strfromf(s, 3, "%g", 1.25f) == 4 && !strcmp(s, "1."));
}
static void text() {
    mbstate_t m = {}; char8_t c; char out[8]; char16_t h; char32_t w;
    CHECK(mbrtoc8(&c, "\xe2\x82\xac", 3, &m) == 3 && c == 0xe2); CHECK(mbrtoc8(&c, "", 0, &m) == (size_t)-3 && c == 0x82); CHECK(mbrtoc8(&c, "", 0, &m) == (size_t)-3 && c == 0xac); CHECK(mbsinit(&m));
    CHECK(mbrtoc8(&c, "\xc3", 1, &m) == (size_t)-2); CHECK(mbrtoc8(&c, "\xa9", 1, &m) == 1 && c == 0xc3); CHECK(mbrtoc8(&c, "", 0, &m) == (size_t)-3 && c == 0xa9); CHECK(mbrtoc8(&c, "", 1, &m) == 0 && !c); errno = 0; CHECK(mbrtoc8(&c, "\xed\xa0\x80", 3, &m) == (size_t)-1 && errno == EILSEQ);
    CHECK(c8rtomb(out, 0xf0, &m) == 0 && c8rtomb(out, 0x9f, &m) == 0 && c8rtomb(out, 0x98, &m) == 0 && c8rtomb(out, 0x80, &m) == 4 && !memcmp(out, "\xf0\x9f\x98\x80", 4)); CHECK(c8rtomb(out, 0x80, &m) == (size_t)-1);
    CHECK(mbrtoc16(&h, "\xf0\x9f\x98\x80", 4, &m) == 4 && h == 0xd83d); CHECK(mbrtoc16(&h, "", 0, &m) == (size_t)-3 && h == 0xde00); m = (mbstate_t){}; CHECK(mbrtoc32(&w, "\xf0\x9f\x98\x80", 4, &m) == 4 && w == 0x1f600); m = (mbstate_t){}; CHECK(c32rtomb(out, 0x20ac, &m) == 3 && !memcmp(out, "\xe2\x82\xac", 3));
}
static void maths() {
    CHECK(sinpi(1) == 0 && sinpi(0.5) == 1 && sinpi(-0.5) == -1 && sinpi(1.5) == -1 && sinpi(1e300) == 0); CHECK(near(sinpi(1.0 / 6), 0.5) && near(sinpi(7.25), -sqrt(0.5)) && signbit(sinpi(-3.0)));
    CHECK(cospi(0) == 1 && cospi(0.5) == 0 && cospi(1) == -1 && cospi(1.5) == 0 && cospi(-2) == 1); CHECK(near(cospi(1.0 / 3), 0.5) && near(cospi(2.75), -sqrt(0.5))); CHECK(tanpi(0.25) == 1 && tanpi(0.75) == -1 && tanpi(-0.25) == -1 && tanpi(0.5) == INFINITY && tanpi(1.5) == -INFINITY && tanpi(-0.5) == -INFINITY);
    CHECK(!signbit(tanpi(0.0)) && signbit(tanpi(1.0)) && !signbit(tanpi(2.0)) && !signbit(tanpi(-1.0)) && signbit(tanpi(-2.0))); CHECK(isnan(sinpi(INFINITY)) && near(tanpi(1.125), 0.41421356237309505));
    CHECK(near(acospi(0.5), 1.0 / 3) && near(asinpi(0.5), 1.0 / 6) && atanpi(1) == 0.25 && atan2pi(1, -1) == 0.75 && atan2pi(0, -1) == 1); CHECK(near(exp2m1(1e-10), 6.931471806e-11 + 2.0e-21) || fabs(exp2m1(1e-10) / 6.9314718058e-11 - 1) < 1e-9); CHECK(exp2m1(3) == 7 && near(exp10m1(2), 99) && fabs(log2p1(1) - 1) < 1e-15 && near(log10p1(99), 2) && log1p(0.5) == logp1(0.5)); CHECK(rsqrt(4) == 0.5 && rsqrt(0) == INFINITY);
    CHECK(nextup(1) == 1 + 0x1p-52 && nextdown(1) == 1 - 0x1p-53 && nextup(-0.0) == 0x1p-1074 && nextupf(1) == 1 + 0x1p-23f && nextdown(-INFINITY) == -INFINITY); CHECK(pown(-2, 3) == -8 && pown(2, -2) == 0.25 && pown(-1, 9007199254740993) == -1 && pown(NAN, 0) == 1); CHECK(powr(2, 3) == 8 && isnan(powr(-1, 2)) && isnan(powr(0, 0)) && powr(4, 0.5) == 2);
    CHECK(rootn(-27, 3) == -3 && rootn(16, 4) == 2 && near(rootn(32, 5), 2) && isnan(rootn(-4, 2)) && near(rootn(8, -3), 0.5) && rootn(0, -1) == INFINITY && isnan(rootn(2, 0))); CHECK(compoundn(0.5, 2) > 2.2499999 && compoundn(0.5, 2) < 2.2500001 && compoundn(3, 0) == 1 && isnan(compoundn(-2, 1)) && compoundn(-1, -1) == INFINITY);
    CHECK(llogb(8) == 3 && llogb(0) == FP_LLOGB0 && llogb(NAN) == FP_LLOGBNAN && ilogb(0) == FP_ILOGB0 && llogb(INFINITY) == 2147483647L); CHECK(fromfp(2.5, FP_INT_TONEAREST, 8) == 2 && fromfp(2.5, FP_INT_TONEARESTFROMZERO, 8) == 3 && fromfp(-2.5, FP_INT_UPWARD, 8) == -2 && fromfp(-2.5, FP_INT_DOWNWARD, 8) == -3 && fromfp(2.9, FP_INT_TOWARDZERO, 8) == 2);
    CHECK(isnan(fromfp(128, 0, 8)) && fromfp(-128, 0, 8) == -128 && ufromfp(255, 0, 8) == 255 && isnan(ufromfp(-1, 0, 8)) && ufromfp(-0.5, 0, 8) == 0 && isnan(fromfpx(1, 0, 0)) && fromfpxf(1.5f, FP_INT_UPWARD, 32) == 2); CHECK(fmaximum_mag(-3, 2) == -3 && fminimum_mag(-3, 2) == 2 && isnan(fmaximum_mag(NAN, 1)) && fmaximum_mag_num(NAN, 1) == 1 && fminimum_mag_num(-1, NAN) == -1);
    double x = NAN, y, z = -0.0, o = 0; CHECK(!setpayload(&x, 42) && isnan(x) && getpayload(&x) == 42 && !issignaling(x) && setpayload(&x, 0.5) && x == 0); CHECK(!setpayloadsig(&x, 7) && isnan(x) && getpayload(&x) == 7 && issignaling(x)); CHECK(totalorder(&z, &o) && !totalorder(&o, &z) && totalordermag(&o, &z) && !canonicalize(&y, &z) && signbit(y)); CHECK(iseqsig(1, 1) && !iseqsig(1, 2) && iscanonical(x));
}
static void environment() {
    femode_t mode; fexcept_t flag; fesetround(FE_UPWARD); CHECK(!fegetmode(&mode) && !fesetmode(FE_DFL_MODE) && fegetround() == FE_TONEAREST && !fesetmode(&mode) && fegetround() == FE_UPWARD); fesetround(FE_TONEAREST);
    feclearexcept(FE_ALL_EXCEPT); CHECK(!fesetexcept(FE_OVERFLOW) && fetestexcept(FE_ALL_EXCEPT) == FE_OVERFLOW); fegetexceptflag(&flag, FE_ALL_EXCEPT); feclearexcept(FE_ALL_EXCEPT); CHECK(fetestexceptflag(&flag, FE_OVERFLOW | FE_INVALID) == FE_OVERFLOW && !fetestexcept(FE_ALL_EXCEPT));
}
int main() { binary(); text(); maths(); environment(); if (bad) printf("%d of %d are wrong\n", bad, done); else puts("all right"); return bad != 0; }
#else
int main() { puts("all right"); return 0; }
#endif
