// Lists of more than 16 elements, whose elements find their places in parallel.
#include <stdio.h>
enum { RED, GREEN = 20, BLUE, LAST = 30 };
struct point { short x; int y; };
struct item { const char *name; struct point at[2]; char tag[4]; unsigned low : 3, high : 5; };
static const struct item items[] = {
    {"a", {{1, 2}, {3, 4}}, "ab", 1, 2}, {"b", {{1}, {3}}, {'x'}, 7, 31}, {.tag = "abcd", .name = "c"}, {"d", {1, 2, 3, 4}, "q", 5}, {0}, {"e"}, {"f"}, {"g"},
    {"h"}, {"i"}, {"j"}, {"k", .high = 3}, {"l"}, {"m"}, {"n"}, {"o", .at[1].y = 5}, {"p"}, {"q"}, {"r"}, {"s", {{9, 9}}, "zz", 2, 2},
};
static struct point elided[] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25};
static const char *names[] = {[RED] = "red", [GREEN] = "green", "blue", [LAST] = "last", [5] = "five", "six", [7] = "a", [8] = "b", [9] = "c", [10] = "d", [11] = "e", [12] = "f",
    [13] = "g", [14] = "h", [15] = "i", [16] = "j", [17] = "k", [18] = "l"};
static int again[] = {[1] = 5, [1] = 6, 7, [1] = 8, [0] = 1, [20] = 3, [20] = 4, 5, [3] = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10};
static char words[][6] = {"zero", "one", "two", "three", "four", "five", "sixsix", "a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l"};
static int grid[][3] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20};
static struct { int n; struct point p[20]; int m[20]; } holder = {3, {{1, 1}, {2, 2}, {3, 3}, {4, 4}, {5, 5}, {6, 6}, {7, 7}, {8, 8}, {9, 9}, {1, 1}, {1, 2}, {1, 3}, {1, 4}, {1, 5}, {1, 6}, {1, 7}, {1, 8}},
    {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18}};
static struct { int a, b; } same = {1, 2, .a = 3};
static union { int i; char c[4]; } either = {.c = {1, 1, 1, 1}, .i = 77};
int main(void) {
    struct point p = {5, 6}, mixed[] = {p, {1, 2}, p, 3, 4, p, p, p, p, p, p, p, p, p, p, p, p, p, p, p, p};
    struct point *at[] = {&(struct point){1, 2}, &p, &(struct point){3, 4}, &p, &p, &p, &p, &p, &p, &p, &p, &p, &p, &p, &p, &p, &p, &(struct point){7, 8}};
    int n = sizeof items / sizeof *items, sum = 0;
    for (int i = 0; i < n; i++) printf("%s %d %d %d %d %.4s %d %d\n", items[i].name ? items[i].name : "-", items[i].at[0].x, items[i].at[0].y, items[i].at[1].x, items[i].at[1].y, items[i].tag, items[i].low, items[i].high);
    for (int i = 0; i < (int)(sizeof elided / sizeof *elided); i++) sum = sum * 3 + elided[i].x - elided[i].y;
    printf("%d %d\n", (int)sizeof elided, sum);
    for (int i = 0; i < (int)(sizeof names / sizeof *names); i++) printf("%s ", names[i] ? names[i] : "-");
    for (int i = 0; i < (int)(sizeof again / sizeof *again); i++) printf("%d ", again[i]);
    printf("\n%d %.6s %s %d %d %d\n", (int)sizeof words, words[6], words[18], (int)sizeof grid, grid[6][1], grid[6][2]);
    printf("%d %d %d %d\n", holder.p[16].y, holder.p[17].y, holder.m[17], holder.m[18]);
    printf("%d %d %d\n", same.a, same.b, either.i);
    printf("%d %d %d %d\n", (int)(sizeof mixed / sizeof *mixed), mixed[3].x, mixed[3].y, mixed[19].y);
    printf("%d %d %d %d\n", (int)(sizeof at / sizeof *at), at[0]->y, at[2]->x, at[17]->y);
    return 0;
}
