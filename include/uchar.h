#pragma once
#include <stddef.h>
#ifndef __ARCCC_MBSTATE
#define __ARCCC_MBSTATE
typedef struct { unsigned long part; unsigned short byte, state; } mbstate_t;
#endif
typedef unsigned short char16_t;
typedef unsigned int char32_t;
// Multibyte text is UTF-8 here, whatever the locale.
size_t c16rtomb(char *restrict, char16_t, mbstate_t *restrict);
size_t c32rtomb(char *restrict, char32_t, mbstate_t *restrict);
size_t mbrtoc16(char16_t *restrict, const char *restrict, size_t, mbstate_t *restrict);
size_t mbrtoc32(char32_t *restrict, const char *restrict, size_t, mbstate_t *restrict);
#if __STDC_VERSION__ >= 202311L
#define __STDC_VERSION_UCHAR_H__ 202311L
typedef unsigned char char8_t;
// Both sides are UTF-8, so these copy bytes, but only give them out once the character is known to be valid.
// part holds its bytes, `byte` how many there are, and state how many have been given out.
static size_t __arccc_length8(unsigned char c) { return c < 0x80 ? 1 : c >= 0xc2 && c < 0xe0 ? 2 : (c & 0xf0) == 0xe0 ? 3 : c >= 0xf0 && c < 0xf5 ? 4 : 0; }
static int __arccc_follows8(unsigned long part, int n, unsigned char c) { // may c be byte n of this character?
    unsigned char first = part;
    if (n == 1 && ((first == 0xe0 && c < 0xa0) || (first == 0xed && c >= 0xa0) || (first == 0xf0 && c < 0x90) || (first == 0xf4 && c >= 0x90))) return 0;
    return (c & 0xc0) == 0x80;
}
int *_errno(void);
static size_t __arccc_wrong8(mbstate_t *s) { *s = (mbstate_t){}; *_errno() = 42; return (size_t)-1; }
static size_t mbrtoc8(char8_t *restrict to, const char *restrict from, size_t n, mbstate_t *restrict s) {
    static mbstate_t own;
    size_t used = 0;
    if (!s) s = &own;
    if (!from) { to = 0; from = ""; n = 1; }
    if (s->state) { // more of the last character
        if (to) *to = s->part >> 8 * s->state;
        if (++s->state == s->byte) *s = (mbstate_t){};
        return (size_t)-3;
    }
    for (; used < n; used++) {
        unsigned char c = from[used];
        if (s->byte ? !__arccc_follows8(s->part, s->byte, c) : !__arccc_length8(c)) return __arccc_wrong8(s);
        s->part |= (unsigned long)c << 8 * s->byte++;
        size_t whole = __arccc_length8(s->part);
        if (s->byte < whole) continue;
        if (to) *to = s->part;
        int zero = !s->part;
        s->state = 1;
        if (whole == 1) *s = (mbstate_t){};
        return zero ? 0 : used + 1;
    }
    return (size_t)-2;
}
static size_t c8rtomb(char *restrict to, char8_t c, mbstate_t *restrict s) {
    static mbstate_t own;
    if (!s) s = &own;
    if (!to) { *s = (mbstate_t){}; return 1; }
    if (s->byte ? !__arccc_follows8(s->part, s->byte, c) : !__arccc_length8(c)) return __arccc_wrong8(s);
    s->part |= (unsigned long)c << 8 * s->byte++;
    size_t n = s->byte;
    if (n < __arccc_length8(s->part)) return 0;
    for (size_t i = 0; i < n; i++) to[i] = s->part >> 8 * i;
    *s = (mbstate_t){};
    return n;
}
#endif
