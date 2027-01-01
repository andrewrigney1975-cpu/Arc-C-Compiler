// constexpr, and enums with a chosen type.
#include <stdio.h>
enum small : unsigned char { S_A, S_B = 200, S_C };
enum wide : unsigned long long { W_A = 1, W_BIG = 0xffffffffff, W_NEXT };
enum negative : signed char { N_LOW = -128, N_NEXT };
typedef short number;
enum named : number { D_A = -5, D_B };
enum : long long { LOOSE = 1ll << 40 };
enum later : unsigned short;
enum later : unsigned short { L_A = 65535 };
enum plain { P_A, P_B = 7 };
constexpr int size = 4;
constexpr int twice = size * 2;
constexpr double half = 0.5, third = half / 2;
constexpr unsigned char byte = 255;
constexpr long long huge = 1ll << 50;
constexpr float single = 1.5f;
constexpr int list[] = {1, 2, size};
constexpr struct pair { int a, b; } both = {3, twice};
static int table[twice] = {[size] = size, [twice - 1] = 9};
static const int *where = &size;
static double scaled = third * 4;
struct bits { enum small s : 4; enum small whole; unsigned width : size; };
_Static_assert(twice == 8 && sizeof(enum small) == 1 && sizeof(enum wide) == 8);
#define NAME(x) _Generic((x), unsigned char: "unsigned char", signed char: "signed char", short: "short", unsigned short: "unsigned short", \
    int: "int", unsigned: "unsigned", long long: "long long", unsigned long long: "unsigned long long", const int *: "const int *", double: "double", default: "other")
static enum small pick(enum small s) { return s + 1; }
int main(void) {
    constexpr int local = size + 3;
    static constexpr char letter = 'x';
    int area[local];
    enum small s = S_B;
    enum wide w = W_NEXT;
    enum inner : unsigned { I_A = 4000000000u } inner = I_A;
    s += 60;
    printf("%d %d %llu %d %d\n", s, S_C, (unsigned long long)w, N_LOW, N_NEXT);
    printf("%d %d %lld %d %u %d\n", D_A, D_B, (long long)LOOSE, L_A, inner, P_B);
    printf("%d %d %d %d %d\n", (int)sizeof s, (int)sizeof w, (int)sizeof(enum named), (int)sizeof(enum later), (int)sizeof(struct bits));
    printf("%s %s %s %s\n", NAME(s), NAME(w), NAME((enum named)1), NAME(&size));
    printf("%d %d %g %g %d %lld %g\n", size, twice, half, third, byte, huge, single);
    printf("%d %d %d %d\n", list[2], (int)sizeof list, both.b, table[7] + table[4]);
    printf("%d %g %d %c %d\n", *where, scaled, (int)(sizeof area / sizeof *area), letter, pick(255));
    const int *at = &local;
    printf("%d %d\n", *at, *&local);
    switch (local) { case size: puts("size"); break; case size + 3: puts("local"); }
    { constexpr int size = 9; printf("%d\n", size); }
    return 0;
}
