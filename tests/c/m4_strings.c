int printf(const char *, ...);
int puts(const char *);
int sprintf(char *, const char *, ...);
unsigned long long strlen(const char *);
int strcmp(const char *, const char *);

static const char *names[] = {"zero", "one", "two" " and a half", "", "tab\there"};
char greeting[] = "hello";
char fixed[8] = "abc";
char exact[3] = "xyz";
static char grid[][4] = {"ab", {"cd"}, {'e', 'f'}};
int table[5] = {1, 2, [4] = 9};
int matrix[2][3] = {{1, 2, 3}, {4, 5}};
int flat[][2] = {1, 2, 3, 4, 5};
int zeroed[1000];
int *inside = &table[2];
char *middle = greeting + 1;
int (*rows)[3] = matrix + 1;
int count = sizeof names / sizeof names[0];
long long big = -5, shifted = 1ll << 40;
unsigned char bytes[] = {1, 2, 255, 'a', '\xff'};
int main(void);
extern int later;
int later = 77;
int later;

int length(const char *s) { const char *p = s; while (*p) p++; return p - s; }
char *reverse(char *s) {
    char *a = s, *b = s + length(s) - 1;
    while (a < b) { char t = *a; *a++ = *b; *b-- = t; }
    return s;
}
void copy(char *d, const char *s) { while ((*d++ = *s++)) ; }
int count_words(const char *s) {
    int n = 0, in = 0;
    for (; *s; ++s) { if (*s == ' ' || *s == '\n') in = 0; else if (!in) { in = 1; n++; } }
    return n;
}
int next(void) { static int n = 10; static int calls[3]; calls[n % 3]++; return n++ + calls[0] * 100; }
int sum(int m[][3], int rows) { int s = 0; for (int i = 0; i < rows; i++) for (int j = 0; j < 3; j++) s += m[i][j]; return s; }
void fill(int n, int *out) { int local[300] = {n, n + 1}; local[299] += n; *out = local[0] + local[1] + local[2] + local[299]; }

int main(void) {
    char buffer[64], small[] = "local", padded[16] = "pad", *p = buffer;
    int i, x, *px = &x, **ppx = &px, lit;
    for (i = 0; i < count; i++) printf("%d: '%s' %d\n", i, names[i], length(names[i]));
    copy(buffer, greeting); puts(reverse(buffer)); puts(small); puts(padded); puts(fixed);
    printf("%.3s|%s|%s|%c\n", exact, grid[0], grid[1], grid[2][1]);
    printf("%d %d %d\n", (int)sizeof greeting, (int)sizeof grid, (int)sizeof flat);
    for (i = 0; i < 5; i++) printf("%d ", table[i]);
    for (i = 0; i < 3; i++) printf("[%d %d]", flat[i][0], flat[i][1]);
    printf("\n%d %d %s %d %d\n", *inside, inside[2], middle, (*rows)[0], rows[-1][2]);
    printf("%d %d %d\n", sum(matrix, 2), zeroed[999], later);
    **ppx = 42; printf("%d %d\n", x, *&x);
    *p++ = 'A'; *p++ = 'B'; *p = 0; puts(buffer);
    printf("%d %d %d %d\n", bytes[2], bytes[4], (char)bytes[2], (int)(p - buffer));
    printf("%lld %lld %d %u %x %c %%\n", big, shifted, -1, 4000000000u, 255, 'q');
    next(); next(); printf("%d\n", next());
    printf("%d\n", count_words("the quick  brown\nfox"));
    fill(7, &lit); printf("%d\n", lit);
    printf("%d %d %d %d %d %d\n", 1, 2, 3, 4, 5, 6);
    sprintf(buffer, "%s-%05d", "id", 42); printf("%s %d %d\n", buffer, (int)strlen(buffer), strcmp("a", "b") < 0);
    printf("%s\n", 1 ? "yes" : "no"); printf("%c%c\n", "xyz"[1], 2["xyz"]);
    printf("%d %d\n", "same" != 0, &table[3] - table); 
    int *q = (int[]){10, 20, 30}; q[1]++; printf("%d %d %d\n", q[0], q[1], (int){5} + *(int[2]){6});
    int grid2[3][4][5]; grid2[2][3][4] = 11; grid2[0][0][0] = 1; printf("%d %d\n", *(&grid2[0][0][0] + 59), (int)sizeof grid2[0]);
    p = 0; if (!p) puts("null"); if (p == 0 && px) puts("ok"); px = table; px += 4; printf("%d ", *px--); printf("%d\n", *--px);
    return 0;
}
