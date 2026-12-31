int printf(const char *, ...);
int strcmp(const char *, const char *);
void qsort(void *, unsigned long long, unsigned long long, int (*)(const void *, const void *));
enum op { ADD = '+', SUB = '-', MUL = '*', BIG = 1000000 };
static int apply(enum op op, int a, int b) {
    switch (op) { case ADD: return a + b; case SUB: return a - b; case MUL: return a * b; case BIG: { int t = a; a = b; b = t; } default: return a; }
}
static const char *name(int n) {
    const char *r = "many";
    switch (n % 10) {
    case 0: r = "zero"; break;
    case 1: case 2: r = "few";
        break;
    case 1 ? 3 : 4: r = "three"; break;
    }
    return r;
}
static int duff(int count) {
    int n = (count + 3) / 4, total = 0;
    switch (count % 4) { case 0: do { total += 1; case 3: total += 10; case 2: total += 100; case 1: total += 1000; } while (--n > 0); }
    return total;
}
static int wide(long long v) { switch (v) { case 0x100000000ll: return 1; case -1: return 2; case 0: return 3; } return 4; }
static int narrow(unsigned char c) { switch (c) { case 255: return 1; case -1: return 2; } return 3; }
static int find(int m[3][3], int want) {
    int i, j, tries = 0;
again:
    for (i = 0; i < 3; i++) for (j = 0; j < 3; j++) if (m[i][j] == want) goto found;
    if (tries++ < 2) { want--; goto again; }
    return -1;
found: ;
    int at = i * 3 + j;
    { goto skip; at = 100; skip: at += tries * 10; }
    return at;
}
typedef int (*Binary)(int, int);
static int add(int a, int b) { return a + b; }
static int sub(int a, int b) { return a - b; }
static Binary table[] = {add, &sub};
static Binary choose(int i) { return table[i]; }
static int (*pick(int which))(int, int) { return which ? sub : *add; }
static int twice(int (*f)(int, int), int x) { return f(f(x, 1), (*f)(x, 2)); }
static int fold(int n, const int *v, int f(int, int)) { int r = v[0]; for (int i = 1; i < n; i++) r = f(r, v[i]); return r; }
struct shape { const char *name; double (*area)(const struct shape *); double w, h; };
static double rect(const struct shape *s) { return s->w * s->h; }
static double tri(const struct shape *s) { return s->w * s->h / 2; }
static const struct shape shapes[] = {{"rect", rect, 3, 4}, {"tri", tri, 3, 4}};
static int by_text(const void *a, const void *b) { return strcmp(*(const char **)a, *(const char *const *)b); }
static int down(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? 1 : x > y ? -1 : 0; }
int main(void) {
    printf("%d %d %d %d %d\n", apply(ADD, 2, 3), apply('-', 2, 3), apply(MUL, 2, 3), apply(BIG, 2, 3), apply(7, 2, 3));
    for (int i = 0; i < 6; i++) printf("%s %d ", name(i), duff(i + 1)); printf("\n");
    printf("%d %d %d %d %d\n", wide(1ll << 32), wide(-1), wide(0), wide(1), narrow(255));
    int m[3][3] = {{1, 2, 3}, {4, 5, 6}, {7, 8, 9}}; printf("%d %d %d\n", find(m, 6), find(m, 11), find(m, 50));
    printf("%d %d %d %d\n", table[0](5, 3), choose(1)(5, 3), pick(1)(9, 1), pick(0)(9, 1));
    int v[] = {1, 2, 3, 4}; printf("%d %d %d\n", twice(add, 5), fold(4, v, sub), table[0] == add && table[1] != add);
    for (int i = 0; i < 2; i++) printf("%s %g\n", shapes[i].name, shapes[i].area(&shapes[i]));
    const char *words[] = {"pear", "apple", "fig", "banana"}; qsort(words, 4, sizeof *words, by_text);
    double nums[] = {1.5, -2, 9, 3.25}; qsort(nums, 4, sizeof(double), down);
    for (int i = 0; i < 4; i++) printf("%s %g ", words[i], nums[i]); printf("\n");
    int k = 0; for (;;) { switch (k++) { case 0: continue; case 5: break; default: if (k < 9) continue; goto out; } printf("five "); } out: printf("%d\n", k);
    switch (3) { int unused; case 3: unused = 4; printf("%d\n", unused); } switch (1) ; switch (2) { default: ; }
    return 0;
}
