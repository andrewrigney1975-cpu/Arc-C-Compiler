#pragma once
#define __STDC_VERSION_STDBIT_H__ 202311L
#define __STDC_ENDIAN_LITTLE__ 1234
#define __STDC_ENDIAN_BIG__ 4321
#define __STDC_ENDIAN_NATIVE__ __STDC_ENDIAN_LITTLE__
static unsigned __arccc_width(unsigned long long x) {
    unsigned n = 0;
    for (unsigned step = 32; step; step /= 2) if (x >> step) { x >>= step; n += step; }
    return n + (unsigned)x;
}
static unsigned __arccc_ones(unsigned long long x) {
    x -= x >> 1 & 0x5555555555555555;
    x = (x & 0x3333333333333333) + (x >> 2 & 0x3333333333333333);
    return (unsigned)(((x + (x >> 4)) & 0x0f0f0f0f0f0f0f0f) * 0x0101010101010101 >> 56);
}
// W is the width of T.
#define __ARCCC_BITS(S, T, W) \
    static unsigned stdc_leading_zeros_##S(T x) { return W - __arccc_width(x); } \
    static unsigned stdc_leading_ones_##S(T x) { return W - __arccc_width((T)~x); } \
    static unsigned stdc_trailing_zeros_##S(T x) { return x ? __arccc_width(x & -(unsigned long long)x) - 1 : W; } \
    static unsigned stdc_trailing_ones_##S(T x) { return (T)~x ? __arccc_width((T)~x & -(unsigned long long)(T)~x) - 1 : W; } \
    static unsigned stdc_first_leading_zero_##S(T x) { return (T)~x ? W - __arccc_width((T)~x) + 1 : 0; } \
    static unsigned stdc_first_leading_one_##S(T x) { return x ? W - __arccc_width(x) + 1 : 0; } \
    static unsigned stdc_first_trailing_zero_##S(T x) { return (T)~x ? __arccc_width((T)~x & -(unsigned long long)(T)~x) : 0; } \
    static unsigned stdc_first_trailing_one_##S(T x) { return x ? __arccc_width(x & -(unsigned long long)x) : 0; } \
    static unsigned stdc_count_zeros_##S(T x) { return W - __arccc_ones(x); } \
    static unsigned stdc_count_ones_##S(T x) { return __arccc_ones(x); } \
    static bool stdc_has_single_bit_##S(T x) { return x && !(x & (x - 1)); } \
    static unsigned stdc_bit_width_##S(T x) { return __arccc_width(x); } \
    static T stdc_bit_floor_##S(T x) { return (T)(x ? 1ull << (__arccc_width(x) - 1) : 0); } \
    static T stdc_bit_ceil_##S(T x) { return (T)(x < 2 ? 1 : __arccc_width(x - 1) == W ? 0 : 1ull << __arccc_width(x - 1)); }
__ARCCC_BITS(uc, unsigned char, 8)
__ARCCC_BITS(us, unsigned short, 16)
__ARCCC_BITS(ui, unsigned int, 32)
__ARCCC_BITS(ul, unsigned long, 32)
__ARCCC_BITS(ull, unsigned long long, 64)
#undef __ARCCC_BITS
#define __ARCCC_PICK(F, x) _Generic((x), unsigned char: F##_uc, unsigned short: F##_us, unsigned int: F##_ui, unsigned long: F##_ul, unsigned long long: F##_ull)(x)
#define stdc_leading_zeros(x) __ARCCC_PICK(stdc_leading_zeros, x)
#define stdc_leading_ones(x) __ARCCC_PICK(stdc_leading_ones, x)
#define stdc_trailing_zeros(x) __ARCCC_PICK(stdc_trailing_zeros, x)
#define stdc_trailing_ones(x) __ARCCC_PICK(stdc_trailing_ones, x)
#define stdc_first_leading_zero(x) __ARCCC_PICK(stdc_first_leading_zero, x)
#define stdc_first_leading_one(x) __ARCCC_PICK(stdc_first_leading_one, x)
#define stdc_first_trailing_zero(x) __ARCCC_PICK(stdc_first_trailing_zero, x)
#define stdc_first_trailing_one(x) __ARCCC_PICK(stdc_first_trailing_one, x)
#define stdc_count_zeros(x) __ARCCC_PICK(stdc_count_zeros, x)
#define stdc_count_ones(x) __ARCCC_PICK(stdc_count_ones, x)
#define stdc_has_single_bit(x) __ARCCC_PICK(stdc_has_single_bit, x)
#define stdc_bit_width(x) __ARCCC_PICK(stdc_bit_width, x)
#define stdc_bit_floor(x) __ARCCC_PICK(stdc_bit_floor, x)
#define stdc_bit_ceil(x) __ARCCC_PICK(stdc_bit_ceil, x)
