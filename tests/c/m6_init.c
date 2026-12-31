int printf(const char *, ...);
struct p { int x, y; };
struct q { struct p a[3]; char name[6]; unsigned f : 3 + 2; double d; union { int i; char c; } u; };
enum { A = 3, B = A * 2, C, D = sizeof(struct p[B]) + C };
enum { M = sizeof(char[D]) };
struct p tab[] = {[B] = {1, 2}, {3}, [A].y = 9, 10, 11};
int sized[] = {1, 2, [M - 50] = 7, 8,};
char s1[] = "hi" " there", s2[] = {"braces"}, s3[][5] = {"ab", {"cd"}, {'e', 'f'}, [4] = "last"};
struct q g = {{1, 2, {3}, 4, 5}, {"text",}, 30, 2.5, {65}};
struct q h[] = {{.a[1].y = 5, 6, 7, "xyz", .d = 1e3}, [2].name = "end", [2].a = {[2] = {8, 9}}, [1] = {.u.c = 'q'}};
static struct p take(struct p v, struct p *w) { v.x += w->x; w->y = v.y; return v; }
static int first(int *v) { return v[0] * 100 + v[2]; }
static void show(const char *n, struct q *v) {
    printf("%s", n);
    for (int i = 0; i < 3; i++) printf(" %d,%d", v->a[i].x, v->a[i].y);
    printf(" %.5s %u %g %d\n", v->name, v->f, v->d, v->u.i);
}
int main(void) {
    printf("%d %d %d %d %d %d\n", A, B, C, D, M, (int)(sizeof tab / sizeof *tab));
    for (int i = 0; i < sizeof tab / sizeof *tab; i++) printf("%d,%d ", tab[i].x, tab[i].y);
    printf("\n%d %d %s %s %d %d %s %s %c %s\n", (int)sizeof sized, sized[M - 49], s1, s2, (int)sizeof s2, (int)sizeof s3, s3[0], s3[1], s3[2][1], s3[4]);
    show("g", &g);
    for (int i = 0; i < 3; i++) show("h", &h[i]);
    // The outer expression must not touch the values inside a compound literal.
    int k = 4;
    struct p r = take((struct p){0x72cd80b8ull, 3.9}, &(struct p){-1.5, 300});
    short n = ((struct { short a; float b; }){0x12345678, 7}).a;
    struct p arr[] = {r, take(r, &(struct p){k, k + 1}), {k}, ((int[]){[1 - 1] = 0})[0] ? r : (struct p){5, 6}};
    printf("%d %d %d %d\n", r.x, r.y, n, first((int[]){k, 2.7, (char)300ull}));
    for (int i = 0; i < 4; i++) printf("%d,%d ", arr[i].x, arr[i].y);
    printf("%d %d\n", (int)sizeof(int[sizeof(char[3]) + 1]), (int)sizeof((char[]){1, 2, 3}));
    return 0;
}
