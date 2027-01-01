// _BitInt(N), up to 64 bits.
#include <stdio.h>
#define N 12
#define LL(x) ((long long)(x))
#define NAME(x) _Generic((x), _BitInt(5): "_BitInt(5)", unsigned _BitInt(5): "unsigned _BitInt(5)", _BitInt(12): "_BitInt(12)", _BitInt(32): "_BitInt(32)", \
    unsigned _BitInt(33): "unsigned _BitInt(33)", _BitInt(40): "_BitInt(40)", unsigned _BitInt(64): "unsigned _BitInt(64)", _BitInt(64): "_BitInt(64)", \
    int: "int", unsigned: "unsigned", long: "long", long long: "long long", unsigned long long: "unsigned long long", double: "double", float: "float", \
    _BitInt(2): "_BitInt(2)", unsigned _BitInt(1): "unsigned _BitInt(1)", _BitInt(8): "_BitInt(8)", default: "other")
typedef unsigned _BitInt(5) five;
typedef _BitInt(N) twelve;
struct mixed { char c; _BitInt(17) a; unsigned _BitInt(3) b; _BitInt(33) d; unsigned _BitInt(20) part : 7; _BitInt(6) rest : 5; } global = {1, -65536, 7, -4294967296wb, 100, -16};
static five table[] = {31, 1wb, 0x1fuwb}; static _BitInt(40) wide;
constexpr _BitInt(7) limit = -64; enum { WIDTH = sizeof(_BitInt(33)) * 8 };
static twelve add(twelve a, _BitInt(sizeof(int) * 2) b, unsigned _BitInt(64) c, five d, five e) { return a + b + (twelve)c + d * e; }
union view { unsigned char bytes[8]; five f; _BitInt(37) w; };
int main(void) {
    five f = 31; f++; printf("%d ", (int)f); f--; printf("%d ", (int)f); f += 3; printf("%d ", (int)f); f = ~f; printf("%d ", (int)f); printf("%d %d\n", (int)-f, (int)(five)(f * f));
    five g = 20; printf("%d %d %d %d\n", (int)(g + g), (int)(g << 1), g + g < g, (int)(g + 20));
    _BitInt(5) s = -16; s >>= 2; printf("%d %d %d\n", (int)s, (int)(s / 3wb), (int)(s % 3wb)); s = (_BitInt(5))21; printf("%d %d\n", (int)s, s < 0);
    wide = -549755813888; _BitInt(40) w = wide; unsigned _BitInt(33) u = -1; printf("%lld %lld %lld %lld\n", LL(w), LL(w >> 20), LL(u), LL(u * u)); u >>= 1; u += w; printf("%lld\n", LL(u));
    printf("%s %s %s %s %s\n", NAME(f), NAME(f + s), NAME(s + w), NAME(f + 1), NAME(w + 1)); printf("%s %s %s %s\n", NAME(u + 1u), NAME(u + 1ll), NAME((_BitInt(32))1 + 1), NAME((_BitInt(64))1 + 1ll));
    printf("%s %s %s %s %s\n", NAME((_BitInt(64))1 + 1), NAME(f * 1.5), NAME(-s), NAME(f ? s : w), NAME((unsigned _BitInt(64))1 + 1ll)); printf("%s %s %s %s %s %s\n", NAME(1wb), NAME(0uwb), NAME(0wb), NAME(15WB), NAME(127wb), NAME(f << w));
    printf("%d %d %d %d %d %d\n", (int)sizeof(five), (int)sizeof(_BitInt(9)), (int)sizeof(_BitInt(17)), (int)sizeof w, (int)sizeof(struct mixed), (int)alignof(_BitInt(33)));
    printf("%d %d %lld %d %d %d\n", (int)global.a, (int)global.b, LL(global.d), (int)global.part, (int)global.rest, WIDTH); global.b++; global.part += 30; global.rest--; global.a *= 2; printf("%d %d %d %d\n", (int)global.b, (int)global.part, (int)global.rest, (int)global.a);
    printf("%d %d %d\n", (int)table[0], (int)table[2], (int)limit); printf("%d %d\n", (int)add(-2000, -100, 50, 31, 31), (int)add(1, 2, 3, 4, 5));
    double x = w, y = u; float z = s; printf("%.1f %.1f %.1f\n", x, y, z); f = 19.9; w = -1e10; printf("%d %lld\n", (int)f, LL(w)); unsigned _BitInt(64) big = 1.5e19; printf("%llu\n", (unsigned long long)big);
    union view v = {{255, 255, 255, 255, 15}}; printf("%d %lld\n", (int)v.f, LL(v.w)); v.w = -2; printf("%d\n", (int)v.f);
    _Bool b = (five)32; printf("%d %d %d\n", b, !f, f && s); int a[4] = {1, 2, 3, 4}; _BitInt(3) i = -1; printf("%d %d\n", *(a + 3 + i), a[(five)1]);
    switch (s) { case -11: puts("minus eleven"); break; default: puts("default"); } switch (f) { case 19uwb: puts("nineteen"); }
    auto last = 0x7fffffffffffffffwb; last /= -1wb; printf("%lld %s %s\n", LL(last), NAME(last), NAME(18446744073709551615uwb)); _BitInt(5) signed backwards = 3; unsigned _BitInt(1) bit = 1; bit++; printf("%d %d\n", (int)backwards, (int)bit);
#if 3wb != 3 || 2uwb - 3 < 0
#error
#endif
    five *p = &table[1]; *p -= 2; (*p)--; printf("%d %d\n", (int)*p, (int)p[1]); typeof(p[0] + 1uwb) t = 1; printf("%s\n", NAME(t)); return (int)(f - 19wb);
}
