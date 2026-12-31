#include <stdio.h>
// Macros in the styles real programs use.
#define LIST(X) X(RED, 0xff0000) X(GREEN, 0x00ff00) X(BLUE, 0x0000ff)
#define AS_ENUM(name, value) COLOUR_##name = value,
#define AS_CASE(name, value) case COLOUR_##name: return #name;
enum colour { LIST(AS_ENUM) COLOURS };
static const char *name_of(int c) { switch (c) { LIST(AS_CASE) } return "none"; }
#undef LIST
#define LOG(format, ...) printf("%s:%d: " format "\n", __FILE__ + sizeof __FILE__ - 12, __LINE__, __VA_ARGS__)
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#define SWAP(type, a, b) do { type swap_ = a; a = b; b = swap_; } while (0)
#define VECTOR(type) struct vector_##type { type *at; int n; }; \
    static type sum_##type(struct vector_##type v) { type s = 0; for (int i = 0; i < v.n; i++) s += v.at[i]; return s; }
VECTOR(int) VECTOR(double)
#define XSTR(x) STR(x)
#define STR(x) #x
#define VERSION 1.2
#define COUNT(...) COUNT_(__VA_ARGS__, 5, 4, 3, 2, 1, 0)
#define COUNT_(a, b, c, d, e, n, ...) n
#define EMPTY
#define DEFER(x) x EMPTY
#define TWICE(x) x x
static int self = 5;
#define self self + 1
#if (MAX(3, 4) == 4) && !defined UNKNOWN && ('a' < 'b') && (-1 > 0u) && (1 ? 2 : (1 / 0))
#   define CHECK "good"
#elif 1 / 0
#   define CHECK "never evaluated"
#else
#   define CHECK "bad"
#endif
#ifdef NOTHING
#   error this text is skipped, and so is an unfinished 'quote
#   include <no/such/file.h>
#   nonsense
#endif
int main(void) {
    int a = 3, b = 9;
    LOG("%s %s %s", name_of(COLOUR_GREEN), name_of(7), CHECK);
    SWAP(int, a, b);
    int most = MAX(a++, b);
    LOG("%d %d %d", a, b, most);
    int i[] = {1, 2, 3}; double d[] = {.5, .25};
    printf("%d %.2f\n", sum_int((struct vector_int){i, 3}), sum_double((struct vector_double){d, 2}));
    printf("%s %s %d %d\n", XSTR(VERSION), STR(VERSION  "x\n" 'c'), COUNT(x, y, z), COUNT(q));
    printf(TWICE("%d ") "\n", self, DEFER(self));
#line 500 "renamed.c"
    printf("%d %s\n", __LINE__, __FILE__);
    return __STDC_HOSTED__ != 1;
}
