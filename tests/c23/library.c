// What C23 adds to the library. Clang's Windows headers lack most of it, so results are checked here.
#include <limits.h>
#include <math.h>
#include <stdckdint.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <float.h>
#if __has_include(<stdbit.h>)
#include <stdbit.h>
#else
#include "../../include/stdbit.h"
#endif
static int bad;
static void check(bool ok, const char *what, unsigned long long x) { if (!ok) { bad++; printf("wrong: %s %llx\n", what, x); } }
#define BITS(T, W) static void bits_##T(unsigned long long seed) { \
    T x = (T)seed; unsigned lz = 0, lo = 0, tz = 0, to = 0, ones = 0; \
    while (lz < W && !(x >> (W - 1 - lz) & 1)) lz++; \
    while (lo < W && (x >> (W - 1 - lo) & 1)) lo++; \
    while (tz < W && !(x >> tz & 1)) tz++; \
    while (to < W && (x >> to & 1)) to++; \
    for (int i = 0; i < W; i++) ones += x >> i & 1; \
    check(stdc_leading_zeros(x) == lz, "leading_zeros", x); check(stdc_leading_ones(x) == lo, "leading_ones", x); \
    check(stdc_trailing_zeros(x) == tz, "trailing_zeros", x); check(stdc_trailing_ones(x) == to, "trailing_ones", x); \
    check(stdc_first_leading_zero(x) == (lo == W ? 0 : lo + 1), "first_leading_zero", x); check(stdc_first_leading_one(x) == (lz == W ? 0 : lz + 1), "first_leading_one", x); \
    check(stdc_first_trailing_zero(x) == (to == W ? 0 : to + 1), "first_trailing_zero", x); check(stdc_first_trailing_one(x) == (tz == W ? 0 : tz + 1), "first_trailing_one", x); \
    check(stdc_count_ones(x) == ones, "count_ones", x); check(stdc_count_zeros(x) == W - ones, "count_zeros", x); \
    check(stdc_has_single_bit(x) == (ones == 1), "has_single_bit", x); check(stdc_bit_width(x) == W - lz, "bit_width", x); \
    T floor = 0, ceil = 1; while (ceil && ceil < x) ceil *= 2; for (T b = 1; b && b <= x; b *= 2) floor = b; \
    check(stdc_bit_floor(x) == floor, "bit_floor", x); check(stdc_bit_ceil(x) == ceil, "bit_ceil", x); \
    check(sizeof(stdc_bit_floor(x)) == sizeof(T), "type", x); }
typedef unsigned char u8; typedef unsigned short u16; typedef unsigned u32; typedef unsigned long ulong32; typedef unsigned long long u64;
BITS(u8, 8) BITS(u16, 16) BITS(u32, 32) BITS(ulong32, 32) BITS(u64, 64)
#define CHECKED(T, A, B) static void checked_##T##_##A##_##B(unsigned long long x, unsigned long long y) { \
    A a = (A)x; B b = (B)y; T r = 0, s = 0, t = 0; bool p = ckd_add(&r, a, b), q = ckd_sub(&s, a, b), m = ckd_mul(&t, a, b); \
    hash = hash * 31 + (u64)r * 3 + (u64)s * 5 + (u64)t * 7 + p + q * 2 + m * 4; }
static u64 hash;
typedef signed char s8; typedef short s16; typedef long long s64;
CHECKED(s8, int, u8) CHECKED(u8, s8, int) CHECKED(int, s64, u64) CHECKED(u64, s64, s8) CHECKED(s64, u64, u64) CHECKED(s64, s64, s64) CHECKED(u32, int, int) CHECKED(s16, u16, s16) CHECKED(u64, u64, u64) CHECKED(int, int, int)
static void text(const char *want, int got, const char *buffer) { if (got != (int)strlen(want) || strcmp(buffer, want)) { bad++; printf("wrong: [%s] %d, want [%s]\n", buffer, got, want); } }
int main(void) {
    u64 x = 88172645463325252;
    for (int i = 0; i < 400; i++) {
        x ^= x << 13; x ^= x >> 7; x ^= x << 17;
        u64 v = i < 66 ? (i < 64 ? 1ull << i : i - 65ull) : i < 130 ? ~0ull >> (i - 66) : x >> (i % 64), w = i % 3 ? x >> (x % 61) : 0 - (x >> (x % 61));
        bits_u8(v); bits_u16(v); bits_u32(v); bits_ulong32(v); bits_u64(v);
        checked_s8_int_u8(v, w); checked_u8_s8_int(v, w); checked_int_s64_u64(v, w); checked_u64_s64_s8(v, w); checked_s64_u64_u64(v, w);
        checked_s64_s64_s64(v, w); checked_s64_s64_s64(w, v); checked_u32_int_int(v, w); checked_s16_u16_s16(v, w); checked_u64_u64_u64(v, w); checked_int_int_int(v, w);
    }
    printf("%d %llx\n", bad, hash);
    int calls = 0, sum; printf("%d", ckd_add(&sum, calls++, INT_MAX)); printf(" %d %d\n", calls, sum);
    printf("%d %d\n", INT_WIDTH, LLONG_WIDTH);
#ifdef __arccc__
    check(INT_FAST16_WIDTH == 32 && SIZE_WIDTH == 64, "widths", 0);
    char b[200];
#define TEXT(want, ...) text(want, snprintf(b, sizeof b, __VA_ARGS__), b)
    TEXT("101", "%b", 5); TEXT("0", "%b", 0); TEXT("0b101|0B101", "%#b|%#B", 5, 5); TEXT("     101|101     |00000101", "%8b|%-8b|%08b", 5, 5, 5);
    TEXT("0b000101|  0b101|0", "%#08b|%#7b|%#b", 5, 5, 0); TEXT("  0101|", "%6.4b|%.0b", 5, 0); TEXT("11111111 1111111111111111", "%hhb %hb", 0xfff, 0xfffff);
    TEXT("1 x 10 2.50 c %", "%d %s %b %.2f %c %%", 1, "x", 2, 2.5, 'c'); TEXT("   7|7   |007|+7", "%*d|%-*d|%.*d|%+d%.0b", 4, 7, 4, 7, 3, 7, 7, 0);
    TEXT("-1 255 65535 ff -5 18446744073709551615", "%w8d %w8u %w16u %wf8x %w64d %w64u", 255, 255, -1, 255, -5ll, ~0ull); TEXT("-3 10000000000", "%wf16d %w64b", -3, 1ull << 10 | 0);
    TEXT("1111111111111111111111111111111111111111111111111111111111111111", "%llb", ~0ull);
    int count = 0; text("101 ", snprintf(b, sizeof b, "%b %n", 5, &count), b); check(count == 4, "%n", count);
    check(snprintf(b, 4, "%b", 0x55) == 7 && !strcmp(b, "101"), "cut", 0); check(snprintf(nullptr, 0, "%b%s", 5, "abc") == 6, "length", 0); check(sprintf(b, "%b%d", 2, 34) == 4 && !strcmp(b, "1034"), "sprintf", 0);
    char *copy = strdup("hello"), *part = strndup("hello", 3); text("hello", (int)strlen(copy), copy); text("hel", (int)strlen(part), part); free(copy); free_sized(part, 4);
    char to[8] = {}; check(memccpy(to, "ab,cd", ',', 5) == to + 3 && !strcmp(to, "ab,") && !memccpy(to, "abc", 'x', 3), "memccpy", 0); memset_explicit(to, 0, sizeof to); check(!to[0], "memset_explicit", 0);
    struct tm t = {.tm_year = 100, .tm_mon = 1, .tm_mday = 29}, back; time_t at = timegm(&t); check(at == 951782400 && gmtime_r(&at, &back) == &back && back.tm_yday == 59, "timegm", at); check(localtime_r(&at, &back) == &back, "localtime_r", 0);
    struct timespec now; check(timespec_get(&now, TIME_UTC) == TIME_UTC && now.tv_sec > 1700000000 && now.tv_nsec < 1000000000, "timespec_get", now.tv_sec);
    check(roundeven(2.5) == 2 && roundeven(3.5) == 4 && roundeven(-0.5) == 0 && signbit(roundeven(-0.5)) && roundeven(1e300) == 1e300 && isinf(roundeven(INFINITY)), "roundeven", 0);
    check(isnan(fmaximum(NAN, 1)) && fmaximum_num(NAN, 1) == 1 && signbit(fminimum(0.0, -0.0)) && !signbit(fmaximum(-0.0, 0.0)) && fminimum(2, 1) == 1 && exp10(2) == 100, "fmaximum", 0);
    check(iszero(0.0) && issubnormal(DBL_TRUE_MIN) && !issubnormal(1.0), "classes", 0); strfromd(b, sizeof b, "%.3f", 1.5); text("1.500", 5, b); strfromf(b, sizeof b, "%g", 0.5f); text("0.5", 3, b);
    void *p = aligned_alloc(16, 32); check(memalignment(p) >= 16 && !aligned_alloc(64, 64), "aligned_alloc", 0); free_aligned_sized(p, 16, 32);
    if (bad) printf("%b\n", 5);
#endif
    if (0) unreachable();
    return bad != 0;
}
