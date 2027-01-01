// _Generic, including types that differ only in qualifiers.
#include <stdio.h>
#include <stddef.h>
#define NAME(x) _Generic((x), _Bool: "bool", char: "char", signed char: "signed char", unsigned char: "unsigned char", \
    short: "short", unsigned short: "unsigned short", int: "int", unsigned: "unsigned", long: "long", unsigned long: "unsigned long", \
    long long: "long long", unsigned long long: "unsigned long long", float: "float", double: "double", long double: "long double", \
    char *: "char *", const char *: "const char *", volatile char *: "volatile char *", const volatile char *: "const volatile char *", \
    signed char *: "signed char *", int *: "int *", const int *: "const int *", void *: "void *", const void *: "const void *", \
    int **: "int **", const int **: "const int **", int *const *: "int *const *", const int *const *: "const int *const *", \
    int (*)[3]: "int (*)[3]", const int (*)[3]: "const int (*)[3]", int (*)[4]: "int (*)[4]", struct point: "struct point", \
    struct point *: "struct point *", const struct point *: "const struct point *", \
    int (*)(int): "int (*)(int)", int (*)(const char *, ...): "int (*)(const char *, ...)", int (*)(char *): "int (*)(char *)", \
    const char *(*)(void): "const char *(*)(void)", void (*)(int (*)(int), number): "void (*)(int (*)(int), number)", default: "other")
#define SHOW(x) printf("%-28s %s\n", #x, NAME(x))
#define cube(x) _Generic((x), float: cube_f, default: cube_d, int: cube_i)(x)
struct point { int x, y; const int fixed; char name[4]; const char *text; signed char small; };
typedef double number;
typedef const int constant;
typedef constant *view;
typedef int triple[3];
typedef int action(int);
typedef const char *text;
static float cube_f(float x) { return x * x * x; }
static double cube_d(double x) { return x * x * x + 0.5; }
static int cube_i(int x) { return x * x * x; }
static const char *hello(void) { return "hello"; }
static void apply(int (*f)(int), number x) { printf("%d\n", f((int)x)); }
static int calls;
static int count(void) { return ++calls; }
int missing(void); // only used where it is not chosen
static int parameter(const int a[], int b[3], action *f, const text s) { SHOW(a); SHOW(b); SHOW(f); SHOW(s); SHOW(&a); return 0; }
static int sized[_Generic(1.0f, int: 1, float: 7)];
static const char *table[] = {NAME(1), NAME("x"), _Generic(0, long: "no", int: "yes")};
enum { CHOSEN = _Generic((char)1, signed char: 1, char: 2) };
enum color { RED };
_Static_assert(_Generic(sized, int *: 1, default: 0), "an array becomes a pointer");
int main(void) {
    _Bool b = 1; char c = 'c'; signed char sc = 1; unsigned char uc = 1; short s = 1; unsigned short us = 1; const int ci = 1; long l = 1;
    SHOW(b); SHOW(c); SHOW(sc); SHOW(uc); SHOW(s); SHOW(us); SHOW(ci); SHOW(l); SHOW(1u); SHOW(1ul); SHOW(1ll); SHOW(1ull); SHOW(1.0f); SHOW(1.0); SHOW(1.0L);
    SHOW(+c); SHOW(-sc); SHOW(c + c); SHOW('a'); SHOW("text"); SHOW(sizeof c); SHOW(RED); SHOW((enum color)1); SHOW(b ? sc : sc); SHOW((b, sc)); SHOW(sc = 2); SHOW(sc++); SHOW((signed char)c); SHOW((const int)c);
    const char *cs = "s"; char *const fixed = &c; volatile char *vc = &c; const volatile char *cv = &c; int i = 1, *p = &i, **pp = &p; const int *cp = &i, **cpp = &cp;
    SHOW(cs); SHOW(fixed); SHOW(vc); SHOW(cv); SHOW(p); SHOW(pp); SHOW(cp); SHOW(cpp); SHOW(*pp); SHOW(*cpp); SHOW(&ci); SHOW(&p); SHOW(&*cp); SHOW(cp + 1); SHOW(1 + cp); SHOW(cp++); SHOW(&cp[2]); SHOW(*cs); SHOW(&sc); SHOW((const void *)p); SHOW((void *)0);
    int *const *q = &p; const int *const *cq = &cp; view v = &i; constant k = 3; SHOW(q); SHOW(cq); SHOW(v); SHOW(&k); SHOW(&v); SHOW(&*q);
    int three[3] = {1, 2, 3}; const triple locked = {4, 5, 6}; int four[2][4]; text texts[2] = {"a", "b"};
    SHOW(three); SHOW(&three); SHOW(locked); SHOW(&locked); SHOW(four); SHOW(four[0]); SHOW(&locked[1]); SHOW(texts[0]); SHOW(&texts[0][1]);
    struct point a = {1, 2, 3, "abc", "t", 4}; const struct point *pa = &a, *const both = &a;
    SHOW(a); SHOW(*pa); SHOW(&a); SHOW(pa); SHOW(both); SHOW(a.x); SHOW(&a.x); SHOW(&pa->x); SHOW(&a.fixed); SHOW(a.name); SHOW(pa->name); SHOW(pa->text); SHOW(&(*pa).y); SHOW(a.small); SHOW((&a)->name);
    SHOW(cube_i); SHOW(&cube_i); SHOW(printf); SHOW(hello); SHOW(hello()); SHOW(*hello()); SHOW(apply); SHOW(*apply); SHOW(cube_d);
    SHOW(b ? p : cp); SHOW(b ? cp : 0); SHOW(b ? 0 : p); SHOW(b ? cp : (void *)0); SHOW(b ? cp : (void *)p); SHOW(b ? "x" : cs); SHOW(b ? 1 : 2.0f);
    parameter(three, three, cube_i, "s");
    printf("%g %g %d %g\n", cube(2.0f), cube(2.0), cube(2), cube((char)2));
    printf("%d %d %s %s %s %d\n", (int)sizeof sized, CHOSEN, table[0], table[1], table[2], _Generic(count(), int: calls, default: count()));
    _Generic(i, int: i, default: c) = 9; // still an lvalue
    int *at = &_Generic(c, char: i, int: three[0]);
    ++*at;
    printf("%d %d\n", i, _Generic(i, default: missing(), int: 5) + _Generic(0, int: _Generic(0.0, double: i ? 1 : 2, int: 3), char: missing) * 2);
    switch (i) { case _Generic(0, int: 10, char: 11): puts("ten"); break; default: puts("default"); }
    apply(_Generic(cube_i, action *: cube_i), _Generic(1, default: 3));
    a.x = _Generic(a, struct point: (struct point){.x = 7}, int: a).x;
    printf("%d %d\n", a.x, _Generic(a, struct point: a, default: 0).x);
    return _Generic((c), default: 3, char: (c, 4));
}
