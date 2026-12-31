int printf(const char *, ...);
enum { unused_marker = 3 };
char composite[100001];
int primes[unused_marker * 3400];
int queens(int n, int row, int cols, int d1, int d2) {
    int c, found = 0;
    if (row == n) return 1;
    for (c = 0; c < n; c++) {
        int bit = 1 << c;
        if (cols & bit || d1 >> c & 1 || d2 >> (n - 1 - c) & 1) continue;
        found += queens(n, row + 1, cols | bit, (d1 | bit) << 1, (d2 | 1 << (n - 1 - c)) << 1);
    }
    return found;
}
int main() {
    int n = 0;
    for (int i = 2; i <= 100000; i++) {
        if (composite[i]) continue;
        primes[n++] = i;
        for (long long j = (long long)i * i; j <= 100000; j += i) composite[j] = 1;
    }
    printf("%d primes, last %d\n", n, primes[n - 1]);
    printf("%d queens\n", queens(8, 0, 0, 0, 0));
    return 0;
}
