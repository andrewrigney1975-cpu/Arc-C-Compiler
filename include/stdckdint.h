#pragma once
#define __STDC_VERSION_STDCKDINT_H__ 202311L
// Works on sign and size. Stores the result's low bits at `to`, and returns whether that lost anything.
static bool __arccc_checked(void *to, unsigned size, bool is_signed, char op, unsigned long long a, bool a_signed, unsigned long long b, bool b_signed) {
    bool a_neg = a_signed && a >> 63, b_neg = b_signed && b >> 63, neg = a_neg, lost = false;
    unsigned long long n, most = ~0ull >> (64 - 8 * size + is_signed);
    if (a_neg) a = -a;
    if (b_neg) b = -b;
    if (op == '-') b_neg = !b_neg;
    if (op == '*') {
        n = a * b;
        neg = a_neg != b_neg;
        lost = a && b > ~0ull / a;
    } else if (a_neg == b_neg) {
        n = a + b;
        lost = n < a;
    } else if (a >= b) n = a - b;
    else {
        n = b - a;
        neg = b_neg;
    }
    lost |= neg && !is_signed ? n != 0 : n > most + neg;
    if (neg) n = -n;
    if (size == 1) *(unsigned char *)to = (unsigned char)n;
    else if (size == 2) *(unsigned short *)to = (unsigned short)n;
    else if (size == 4) *(unsigned *)to = (unsigned)n;
    else *(unsigned long long *)to = n;
    return lost;
}
#define __arccc_signed(x) _Generic((x), bool: 0, unsigned char: 0, unsigned short: 0, unsigned int: 0, unsigned long: 0, unsigned long long: 0, default: 1)
#define __arccc_check(r, op, a, b) __arccc_checked((r), sizeof *(r), __arccc_signed(*(r)), op, (unsigned long long)(a), __arccc_signed(a), (unsigned long long)(b), __arccc_signed(b))
#define ckd_add(r, a, b) __arccc_check(r, '+', a, b)
#define ckd_sub(r, a, b) __arccc_check(r, '-', a, b)
#define ckd_mul(r, a, b) __arccc_check(r, '*', a, b)
