// Flat initialiser lists, which are placed in parallel, next to ones that are not flat.
#include <stdio.h>
static int plain[] = {1, 2, 3 + 4, (5 + 1) + 1, };
static short part[6] = {1, -2};
static const char letters[] = {'a', 'b', 'c', 0};
static const char *names[] = {"x", "yy", "z" "z" "z", 0};
static double reals[3] = {1, 2.5f, 1e3};
static int *places[] = {plain, &plain[2], plain + 1};
static int mixed[] = {1, [4] = 5, 6}, nested[][2] = {{1, 2}, {3}}, loose[][2] = {1, 2, 3};
static char text[] = {"braces"};
struct s { int a[3]; char b; } one = {1, 2, 3, 4}, many[] = {1, 2, 3, 4, 5};
static int add(int a, int b) { return a + b; }
static int total(const int *p, int n) { int t = 0; while (n--) t = t * 3 + *p++; return t; }
int main(void) {
    int x = 3, here[] = {x, add(x, 1), x ? 7 : 8, x = 9, x}, few[5] = {x, 2};
    static long long big[] = {-1, 0xffffffff, 1LL << 40};
    printf("%d %d %d %d\n", (int)(sizeof plain / sizeof *plain), plain[3], part[1], part[5]);
    printf("%s %s %d %g %d %d\n", letters, names[2], (int)(sizeof names / sizeof *names), reals[1] + reals[2], *places[1], *places[2]);
    printf("%d %d %d %d %d %s %d\n", (int)(sizeof mixed / sizeof *mixed), mixed[5], nested[1][0], loose[1][1], (int)sizeof loose, text, (int)sizeof text);
    printf("%d %d %d %d\n", one.b, many[1].a[0], (int)(sizeof many / sizeof *many), many[0].b);
    printf("%d %d %d\n", total(here, 5), total(few, 5), (int)(sizeof here / sizeof *here));
    printf("%d %lld %lld\n", total((int[]){1, 2, x}, 3), big[1], big[2]);
    { int *p = (int[4]){x, x + 1}; printf("%d %d\n", p[1], p[3]); }
    return 0;
}
