int printf(const char *, ...);
void *malloc(unsigned long long);
void free(void *);
struct later;
typedef struct node Node;
struct node { int value; Node *left, *right; };
struct point { int x, y; };
struct rect { struct point min, max; char tag; };
struct mixed { char a; short b; char c; int d; char e; long long f; char g; };
union number { int i; unsigned char bytes[4]; short halves[2]; long long wide; };
struct flags { unsigned a : 1, b : 3; int c : 5; unsigned : 0; unsigned d : 7; unsigned char e : 2; unsigned char f : 7; long long g : 40; _Bool h : 1; };
struct big { int data[20]; char name[8]; };
struct tiny { char c; };
struct three { char c[3]; };
struct list { struct list *next; int size; int items[]; };
typedef enum { RED, GREEN = 5, BLUE, LAST = BLUE * 2 + sizeof(struct point) } Color;
enum shape { CIRCLE = 'c', SQUARE = -1, NEXT };
struct sized { char pad[sizeof(struct mixed) + LAST]; struct { int inner[NEXT + 2]; } nested; };

struct point origin = {0}, corner = {.y = 4, .x = 3};
struct rect boxes[] = {{{1, 2}, {3, 4}, 'a'}, 5, 6, 7, 8, 'b', [3] = {.max = {9, 10}, .tag = 'd'}};
struct { const char *name; Color color; int (*op)(int); } table[2];
union number first = {0x01020304};
struct flags packed = {1, 5, -3, 100, 2, 77, -123456789012ll, 1};
struct point *target = &boxes[1].max;
int *deep = &boxes[3].max.y;
Color favourite = BLUE;

static Node *insert(Node *n, int v) {
    if (!n) { n = malloc(sizeof(Node)); n->value = v; n->left = n->right = 0; }
    else if (v < n->value) n->left = insert(n->left, v);
    else n->right = insert(n->right, v);
    return n;
}
static void walk(const Node *n) { if (n) { walk(n->left); printf("%d ", (*n).value); walk(n->right); } }
static struct point add(struct point a, struct point b) { a.x += b.x; a.y += b.y; return a; }
static struct rect grow(struct rect r, int by) { r.min.x -= by; r.min.y -= by; r.max = add(r.max, (struct point){by, by}); return r; }
static struct big make(int seed, struct tiny t) { struct big b = {{seed}, "big"}; for (int i = 1; i < 20; i++) b.data[i] = b.data[i - 1] * 3 + t.c; return b; }
static int total(struct big b, int x, struct three t, struct rect *r) { int s = x; for (int i = 0; i < 20; i++) s += b.data[i]; b.data[0] = 0; return s + t.c[0] * t.c[2] + r->max.x; }
static struct three trio(int a) { struct three t = {{a, a + 1, a + 2}}; return t; }
static void show(struct flags f) { printf("%d %d %d %d %d %d %lld %d\n", f.a, f.b, f.c, f.d, f.e, f.f, (long long)f.g, f.h); }

int main(void) {
    Node *root = 0;
    int values[] = {5, 2, 8, 1, 9, 3};
    for (int i = 0; i < 6; i++) root = insert(root, values[i]);
    walk(root); printf("\n");
    printf("%d %d %d %d\n", (int)sizeof(struct mixed), (int)sizeof(struct flags), (int)sizeof(struct rect), (int)sizeof(struct sized));
    printf("%d %d %d %d\n", (int)sizeof(union number), (int)sizeof(struct three), (int)sizeof(struct list), (int)sizeof boxes);
    printf("%d %d %d\n", (int)(unsigned long long)&((struct mixed *)0)->f, (int)((char *)&boxes[0].max - (char *)boxes), (int)sizeof table);
    printf("%d %d %d %d %d %d %d\n", RED, GREEN, BLUE, LAST, CIRCLE, SQUARE, NEXT);
    for (int i = 0; i < 4; i++) printf("%d %d %d %d %d\n", boxes[i].min.x, boxes[i].min.y, boxes[i].max.x, boxes[i].max.y, boxes[i].tag);
    printf("%d %d %d %d %d\n", corner.x, corner.y, target->x, *deep, favourite);
    printf("%d %d %d\n", first.bytes[0], first.bytes[3], first.halves[1]);
    show(packed);
    struct flags f = {0}; f.a = 3; f.b = 9; f.c = 17; f.c += 1; f.d--; f.e = 2; f.e++; f.g = 1ll << 39; f.h = 4; show(f);
    printf("%d ", f.b++); printf("%d ", ++f.b); printf("%d\n", f.c = 31); show(f); printf("%d\n", f.b - 5 < 0);
    struct flags local = {.b = 7, .g = -5}; show(local);
    struct rect r = grow(boxes[0], 10), *rp = &r;
    printf("%d %d %d %d %c\n", r.min.x, rp->min.y, r.max.x, rp->max.y, rp->tag);
    struct big b = make(1, (struct tiny){2}), c2;
    c2 = b; c2.data[3]++; printf("%d %d %s\n", b.data[19], c2.data[3] - b.data[3], c2.name);
    printf("%d %d\n", total(b, 1, trio(4), &r), b.data[0]);
    printf("%d %d\n", add(origin, corner).y, make(3, (struct tiny){1}).data[2]);
    struct point p = 1 ? corner : origin, q = (p.x = 9, p); printf("%d %d %d\n", p.x, p.y, q.x);
    struct list *l = malloc(sizeof *l + 3 * sizeof(int)); l->items[2] = 6; l->next = l; printf("%d\n", l->next->next->items[2]); free(l);
    { struct point { char x; } inner = {5}; printf("%d %d\n", (int)sizeof inner, (int)sizeof(struct point)); }
    union number u; u.wide = -1; u.bytes[1] = 0; printf("%d %lld\n", u.i, u.wide);
    struct { struct point p[2]; int n; } anon = {{{1, 2}, {3}}, 4}; printf("%d %d %d\n", anon.p[1].x, anon.p[1].y, anon.n);
    struct point many[3] = {corner, {1}, corner}; printf("%d %d %d\n", many[0].x, many[1].x, many[2].y);
    return 0;
}
