static int twice(int x);
int counter(int start, int step, int times);
typedef unsigned long long u64;
typedef int number, other;

int fib(int n) { if (n < 2) return n; else return fib(n - 1) + fib(n - 2); }
static int is_odd(int n);
static int is_even(int n) { return n == 0 ? 1 : is_odd(n - 1); }
static int is_odd(int n) { return n == 0 ? 0 : is_even(n - 1); }
static int twice(int x) { return x * 2; }
int counter(int start, int step, int times) {
    int total = start;
    while (times-- > 0) total += step;
    return total;
}
int many(int a, int b, int c, int d, int e, int f, int g) { return a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g; }
u64 mix(u64 h, u64 v) { h ^= v; h *= 1099511628211ull; return h ^ (h >> 29); }
int dangling(int a, int b) { if (a) if (b) return 1; else return 2; return 3; }
int nested(int n) {
    int i, j, hits = 0;
    for (i = 0; i < n; i++) {
        for (j = 0;; j++) {
            if (j > i) break;
            if ((i ^ j) & 1) continue;
            do { hits++; if (hits % 7 == 0) break; } while (hits % 3);
        }
        if (i & 1) { int i = 100; hits += i; } else hits--;
    }
    return hits;
}
void nothing(void) { ; {} return; }
int shadow(int x) { { int x = 5; { int x = 6; x++; } x++; } { number x = 9; x = x; } return x; }
int side(int *unused) { return 0; }
int logic(int a, int b) {
    int n = 0;
    if (a && b++) n += 1;
    if (a || b++) n += 2;
    if (!a && !b) n += 4;
    n += (a > b) + (a < b) * 10 + (a == b) * 100;
    return n * 100 + b;
}
int main() {
    u64 h = 14695981039346656037ull;
    int i;
    char c = 200;
    unsigned char uc = 300;
    short s = 70000;
    unsigned u = -1;
    long long big = 1ll << 40;
    _Bool flag = 256;
    for (i = 0; i < 15; i++) h = mix(h, fib(i));
    for (int i = 0; i < 12; ++i) h = mix(h, is_even(i) * 2 + is_odd(i));
    h = mix(h, twice(-21)); h = mix(h, counter(5, -3, 7));
    h = mix(h, many(1, 2, 3, 4, 5, 6, 7));
    h = mix(h, dangling(1, 0) * 16 + dangling(0, 0) * 4 + dangling(1, 1));
    h = mix(h, nested(11)); nothing(); h = mix(h, shadow(77));
    h = mix(h, logic(0, 0)); h = mix(h, logic(1, 0)); h = mix(h, logic(3, 3));
    h = mix(h, c); h = mix(h, uc); h = mix(h, s); h = mix(h, u); h = mix(h, u / 7 % 1000); h = mix(h, big >> 3);
    h = mix(h, flag); h = mix(h, -7 / 2); h = mix(h, -7 % 3); h = mix(h, -8 >> 1); h = mix(h, u >> 28);
    h = mix(h, sizeof(int) + sizeof c * 10 + sizeof(long long) * 100 + sizeof(short) * 1000);
    h = mix(h, 'a' + '\n' + '\x41' + '\101' + '\\'); h = mix(h, -1 < 1u); h = mix(h, (char)511); h = mix(h, (1, 2, 3));
    c += 100; h = mix(h, c); s <<= 3; h = mix(h, s); uc -= 50; h = mix(h, uc); big |= 5; big ^= 0xff; big %= 1000003; h = mix(h, big);
    i = 5; i = i++ + ++i * 0; h = mix(h, 1 ? 2 ? 3 : 4 : 5); h = mix(h, 0 ? 2 : 0 ? 4 : 5); h = mix(h, (i = 3, i + 1) ? i : 9);
    h = mix(h, ~i & 0xff | 0x100); h = mix(h, 2147483648); h = mix(h, 0x80000000); h = mix(h, 1 - 2 - 3 - (4 - 5)); h = mix(h, 100 / 5 * 3 % 7 << 2 >> 1);
    return (int)(h ^ h >> 32);
}
