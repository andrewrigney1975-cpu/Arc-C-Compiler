// What main cannot reach gets no code or data. Everything it can reach must still be there.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
static int unused_b(int);
static int unused_a(int x) { return x ? unused_b(x - 1) : 0; }
static int unused_b(int x) { puts("never printed"); return unused_a(x); }
int also_unused = 5, *points = &also_unused;
static int one(void) { return 1; }
static int two(void) { return 2; }
static int three(void) { static int (*inner)(void) = two; static int calls; return inner() + ++calls; }
static int (*const table[])(void) = {one, three};
static int (*const *through)(void) = &table[1];
struct op { const char *name; int (*f)(const void *, const void *); };
static int up(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }
static int down(const void *a, const void *b) { return up(b, a); }
static const struct op ops[] = {{"up", up}, {"down", down}};
extern int later;
static int reads(void) { return later; }
int later = 42;
static char *text(void) { static char *names[] = {"a string", "another"}; return names[1]; }
static int once(void) { return 7; }
static int global = sizeof(int);
int main(void) {
    int v[] = {3, 1, 2}, size = sizeof once();
    for (int i = 0; i < 2; i++) { qsort(v, 3, sizeof *v, ops[i].f); printf("%s %d %d %d\n", ops[i].name, v[0], v[1], v[2]); }
    int first = (*through)(), second = table[1]();
    printf("%d %d %d %d\n", table[0](), first, second, reads());
    printf("%s %d %d %.3f\n", text(), size, global, hypotf(3, 4));
    return 0;
}
