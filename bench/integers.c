/* Integer work for tools/bench.py: primes, sorting, a matrix product, hashing and text. Frozen, so results stay comparable. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define N 2000000
#define M 160
static unsigned char composite[N];
static unsigned values[N / 4];
static int a[M][M], b[M][M], product[M][M];
static unsigned next_random(unsigned *s) { *s ^= *s << 13; *s ^= *s >> 17; *s ^= *s << 5; return *s; }
static void sort(unsigned *v, int from, int to) {
    while (from < to) {
        unsigned pivot = v[(from + to) / 2];
        int i = from, j = to;
        while (i <= j) {
            while (v[i] < pivot) i++;
            while (v[j] > pivot) j--;
            if (i <= j) { unsigned t = v[i]; v[i++] = v[j]; v[j--] = t; }
        }
        if (j - from < to - i) { sort(v, from, j); from = i; } else { sort(v, i, to); to = j; }
    }
}
int main(void) {
    unsigned seed = 2463534242u, hash = 2166136261u;
    int round, i, j, k, primes = 0;
    char text[64];
    for (round = 0; round < 10; round++) {
        memset(composite, 0, sizeof composite);
        for (primes = 0, i = 2; i < N; i++) {
            if (composite[i]) continue;
            primes++;
            if (i < 1500) for (j = i * i; j < N; j += i) composite[j] = 1;
        }
        for (i = 0; i < N / 4; i++) values[i] = next_random(&seed);
        sort(values, 0, N / 4 - 1);
        for (i = 0; i < N / 4; i++) hash = (hash ^ values[i]) * 16777619u;
        for (i = 0; i < M; i++) for (j = 0; j < M; j++) { a[i][j] = next_random(&seed) % 100; b[i][j] = next_random(&seed) % 100; }
        for (i = 0; i < M; i++) for (j = 0; j < M; j++) { int sum = 0; for (k = 0; k < M; k++) sum += a[i][k] * b[k][j]; product[i][j] = sum; }
        for (i = 0; i < M; i++) hash = (hash ^ product[i][(i * 7) % M]) * 16777619u;
        for (i = 0; i < 200000; i++) {
            unsigned v = i * 2654435761u;
            int n = 0;
            do text[n++] = '0' + v % 10; while (v /= 10);
            while (n) hash = (hash ^ text[--n]) * 16777619u;
        }
    }
    printf("%d primes, hash %08x\n", primes, hash);
    return 0;
}
