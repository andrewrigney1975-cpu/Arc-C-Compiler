// Structs passed and returned: when the original may stand in for a copy, and when results are built in place.
#include <stdio.h>
typedef struct { double x, y, z; } V;
typedef struct { V a, b; int n; } Two;
typedef struct { char c[3]; } Small;
typedef struct { int a, b; } Pair;
static V global = {1, 2, 3}; static V *leak;
static V vec(double x, double y, double z) { V v; v.x = x; v.y = y; v.z = z; return v; }
static V add(V a, V b) { return vec(a.x + b.x, a.y + b.y, a.z + b.z); }
static V changes(V a) { a.x += 100; a = add(a, a); return a; }
static V swapped(V a) { V r; r.x = a.z; r.y = a.y; r.z = a.x; return r; }
static V through(V a, V b) { return swapped(add(a, b)); }
static double reads_late(V a) { global.x = 50; if (leak) leak->x = 70; return a.x; } // a must be a copy of either
static double address(V a) { V *p = &a; p->y = 9; return a.x + a.y; }
static V member(Two t) { return t.b; }
static V choose(int n, V a, V b) { return n ? a : b; }
static V deep(int n, V a) { if (!n) return a; return deep(n - 1, add(a, vec(1, 0, n))); }
static Small letters(Small s) { Small t = s; t.c[1] = s.c[2]; return t; }
static Pair turn(Pair p) { Pair q = {p.b, p.a}; return q; }
static V many(int a, double b, V c, float d, V e, char f) { return vec(a + b + c.x, d + e.y, f); }
static void show(const char *s, V v) { printf("%s %g %g %g\n", s, v.x, v.y, v.z); }
static double late_index(const V *p, V v, int i) { leak = 0; return p[i].x + v.x; }
int main(void) {
    V a = vec(1, 2, 3), b = {4, 5, 6}, c, list[3] = {{1, 1, 1}, {2, 2, 2}, {3, 3, 3}}; Two t = {{1, 2, 3}, {4, 5, 6}, 7}; int i = 1;
    V (*f)(V) = changes;
    c = add(a, b); show("add", c); c = add(c, a); show("itself", c); a = swapped(a); show("swapped", a); a = swapped((a)); show("again", a);
    show("changes", changes(b)); show("b", b); show("pointer", f(b)); show("b", b);
    printf("%g\n", reads_late(global)); global.x = 1; leak = &c; c.x = 5; printf("%g %g\n", reads_late(c), 0.0); printf("%g\n", c.x); leak = 0;
    printf("%g\n", address(b)); show("b", b); show("member", member(t)); t.a = add(t.a, t.b); show("part", t.a); t.b = vec(t.a.x, t.b.y, 0); show("part", t.b);
    show("choose", choose(1, a, b)); show("choose", choose(0, a, b)); show("through", through(a, t.b)); show("deep", deep(20, a));
    list[i] = add(list[i - 1], list[i + 1]); show("list", list[1]); list[0] = swapped(list[1]); show("list", list[0]); for (i = 0; i < 3; i++) { V each = add(list[i], a); a = each; } show("loop", a);
    { Small s = {{'a', 'b', 'c'}}, u = letters(s); printf("%.3s %.3s\n", s.c, letters(u).c); Pair p = {1, 2}; p = turn(p); printf("%d %d %d\n", p.a, p.b, turn(turn(p)).a); }
    show("many", many(1, 2.5, a, 1.5f, b, 'x')); show("nested", add(add(a, b), add(b, add(a, a)))); printf("%g\n", (c = add(a, b)).y); show("c", c); (void)vec(1, 2, 3); show("comma", (i++, a));
    V d = add(a, (b = vec(7, 8, 9), b)); show("d", d); { V e = i ? add(a, b) : a; show("e", e); } { static V s; s = add(s, a); show("s", s); } printf("%g\n", late_index(list, list[2], 1));
    { V x = vec(1, 1, 1), y; y = x = add(x, x); show("y", y); show("x", x); x = y = vec(x.x, y.x, 0); show("x", x); V *p = &y; *p = add(*p, y); show("y", y); } return 0;
}
