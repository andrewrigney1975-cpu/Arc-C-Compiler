// #pragma pack, and struct layout rules that matter most with it.
#include <stdio.h>
#include <stddef.h>
#define TWO 2
#define ARGS (push, tag, TWO)
#define OPEN {
#define SHOW(t) printf(#t ": %d, %d\n", (int)sizeof(t), (int)offsetof(struct { char c; t x; }, x))
#define AT(t, m) printf(#t "." #m " at %d\n", (int)offsetof(t, m))

struct Zero { char a : 1; int : 0; char b; };
struct ZeroEnd { char a : 1; int : 0; };
struct ZeroFirst { int : 0; char b; };
union Bits { int a : 3; char c; };
struct HasBits { char x; union Bits u; };
union ZeroBits { char a : 1; int : 0; };

struct Outer {
    char x;
#pragma pack(push, 1)
    struct Inner { char c; int d; } in; // packed, though Outer is not
    int y;
#pragma pack(pop)
};
struct File { unsigned short type; unsigned size; unsigned short r1, r2; unsigned offset; };
#pragma pack(push, 1)
struct PackedFile { unsigned short type; unsigned size; unsigned short r1, r2; unsigned offset; };
struct Tight { char a; double d; short s; char *p; long long q; };
struct PackedBits { char c; int a : 5, b : 27; char d; long long e : 40; unsigned f : 32; short g : 9; };
struct PackedZero { char a : 1; int : 0; char b; long long : 0; int c : 3; };
struct Nest { char c; struct Outer o; struct Tight t[2]; union { char c; double d; } u; };
struct Before { char a; int b; } typedef Before;
#pragma pack ARGS
struct Two { char a; int b; char c; double d; };
struct Macro OPEN char a; double b; };
#pragma pack(push)
#pragma pack(push, other, 0x8)
struct Eight { char a; double b; };
#pragma pack(4)
struct Four { char a; double b; };
#pragma pack(pop, tag)
struct One { char a; double b; };
#pragma pack(pop, missing)
struct StillOne { char a; double b; };
#pragma pack(show)
#pragma pack(pop, 4)
struct FourAgain { char a; double b; };
#pragma pack()
struct Default { char a; double b; };
#pragma pack(pop)
#pragma pack(2)
#pragma pack(0)
struct Zeroth { char a; double b; };
#if 0
#pragma pack(1)
#endif
#pragma pack(16)
struct Sixteen { char a; double b; };
#pragma pack()

int target = 5;
struct PackedFile file = {0x4d42, 1000, 1, 2, 54};
struct Tight tight[2] = {{1, 2.5, 3, (char *)&target, -4}, {.q = 1ll << 40, .p = (char *)&tight[1].p, .d = -0.5}};
struct PackedBits bits[3] = {{1, -3, 1 << 25, 4, -(1ll << 38), 0xfedcba98, -200}, {5, 7, -9, 10, 11, 12, 13}, {-1, -1, -1, -1, -1, 0xffffffff, -1}};

static struct Tight change(struct Tight t, struct PackedBits *b) {
    t.d *= 2; t.q += b->e; t.s ^= b->g; t.p += b->a; b->e -= 5; b->f /= 3; b->g += 100;
    return t;
}
static double total(struct Inner in, struct Before b, struct Tight t) { return in.c + in.d + b.a + b.b + t.d + t.s + (double)t.q; }
static void show_bits(const struct PackedBits *b) {
    printf("%d %d %d %d %lld %u %d\n", b->c, b->a, b->b, b->d, (long long)b->e, b->f, b->g);
}

int main(void) {
    SHOW(struct Zero); SHOW(struct ZeroEnd); SHOW(struct ZeroFirst); SHOW(union Bits); SHOW(struct HasBits); SHOW(union ZeroBits);
    SHOW(struct Outer); SHOW(struct Inner); SHOW(struct File); SHOW(struct PackedFile); SHOW(struct Tight); SHOW(struct PackedBits);
    SHOW(struct PackedZero); SHOW(struct Nest); SHOW(Before); SHOW(struct Two); SHOW(struct Macro); SHOW(struct Eight); SHOW(struct Four);
    SHOW(struct One); SHOW(struct StillOne); SHOW(struct FourAgain); SHOW(struct Default); SHOW(struct Zeroth); SHOW(struct Sixteen);
    AT(struct Outer, y); AT(struct Tight, p); AT(struct Two, d); AT(struct Nest, t[1].q); AT(struct Nest, u.d); AT(struct PackedZero, b);
    printf("%x %u %d %d %u\n", file.type, file.size, file.r1, file.r2, file.offset);
    for (int i = 0; i < (int)sizeof file; i++) printf("%02x ", ((unsigned char *)&file)[i]);
    printf("\n%d %d\n", *(int *)tight[0].p, tight[1].p == (char *)&tight[1].p);
    for (int i = 0; i < 3; i++) show_bits(&bits[i]);
    for (int i = 0; i < (int)sizeof bits; i++) printf("%02x%s", ((unsigned char *)bits)[i], i % 16 == 15 ? "\n" : " ");
    struct Tight t = change(tight[0], &bits[0]), *p = &tight[1];
    printf("\n%g %lld %d %d\n", t.d, t.q, t.s, (int)(t.p - (char *)&target));
    p->d += 1.25; p->q--; p->s = -7;
    show_bits(&bits[0]);
    struct Nest n = {1, {2, {3, 4}, 5}, {{6, 7.5, 8}, *p}, {9}};
    n.o.in.d *= 3; n.t[0].q = n.t[1].q; n.u.d = 0.1;
    printf("%d %d %g %lld %g %g\n", n.o.in.d, n.o.y, n.t[0].d, n.t[0].q, n.t[1].d, n.u.d);
    printf("%.2f\n", total(n.o.in, (Before){1, 2}, n.t[1]));
    return 0;
}
