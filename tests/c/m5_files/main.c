int printf(const char *, ...);
struct counter { int n; const char *name; };
extern struct counter shared[];
extern int total, limit;
int bump(struct counter *c, int by);
static int helper(void) { return 1; }
int other_helper(void);
int buffer[4];
int main(void) {
    for (int i = 0; i < limit; i++) printf("%s=%d\n", shared[i].name, bump(&shared[i], i + helper()));
    buffer[2] = 9;
    printf("%d %d %d\n", total, other_helper(), buffer[2]);
    return total;
}
