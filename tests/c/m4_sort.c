int printf(const char *format, ...);
void *malloc(unsigned long long);
void free(void *);
typedef unsigned long long size_t;

static void swap(int *a, int *b) { int t = *a; *a = *b; *b = t; }
static void quicksort(int *v, int lo, int hi) {
    if (lo >= hi) return;
    int pivot = v[(lo + hi) / 2], i = lo - 1, j = hi + 1;
    for (;;) {
        do i++; while (v[i] < pivot);
        do j--; while (v[j] > pivot);
        if (i >= j) break;
        swap(v + i, &v[j]);
    }
    quicksort(v, lo, j);
    quicksort(v, j + 1, hi);
}
static void merge_sort(int *v, int *tmp, int n) {
    if (n < 2) return;
    int m = n / 2, i = 0, j = m, k = 0;
    merge_sort(v, tmp, m);
    merge_sort(v + m, tmp, n - m);
    while (i < m && j < n) tmp[k++] = v[j] < v[i] ? v[j++] : v[i++];
    while (i < m) tmp[k++] = v[i++];
    while (j < n) tmp[k++] = v[j++];
    for (i = 0; i < n; i++) v[i] = tmp[i];
}
static void insertion(short a[], int n) {
    for (int i = 1; i < n; i++) {
        short x = a[i];
        int j = i;
        while (j > 0 && a[j - 1] > x) { a[j] = a[j - 1]; j--; }
        a[j] = x;
    }
}
int main(void) {
    int a[100], b[100], *tmp = malloc(100 * sizeof *tmp);
    short s[] = {5, -3, 9, 0, 7, -32768, 32767, 1};
    unsigned seed = 12345;
    for (int i = 0; i < 100; i++) {
        seed = seed * 1103515245 + 12345;
        a[i] = b[i] = (int)(seed >> 16) % 1000 - 500;
    }
    quicksort(a, 0, 99);
    merge_sort(b, tmp, sizeof b / sizeof b[0]);
    insertion(s, sizeof s / sizeof *s);
    for (int i = 0; i < 100; i++) printf("%d%c", a[i], i % 10 == 9 ? '\n' : ' ');
    for (int i = 0; i < 100; i++) if (a[i] != b[i]) printf("differ at %d\n", i);
    for (int i = 0; i < 8; i++) printf("%hd ", s[i]);
    printf("\n");
    free(tmp);
    return 0;
}
