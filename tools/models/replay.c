// Runs one GPU pass on the CPU, from tables saved just before it, to tell a bug
// in a kernel from a fault in the GPU compiler. For ex_types in types.cl:
//   ARCCC_DUMP=ex_types=t.bin arccc x.c -o x.exe
//   clang -g -O0 -w -I<out>/kernels -DMODULE='"types.cl"' -DPASS_NAME=ex_types -DSLOT=S_EXPR tools/models/replay.c
//   a.exe t.bin [arg]
// <out> is cargo's build output folder, which also holds the generated headers.
// On Windows `1UL` has 32 bits, so change UL to ULL in a copy of them first.
// Items run forwards and then backwards. Different tables mean that the result
// depends on their order, which on the GPU is a race. Keep -O0: optimisation
// drops unused reads, and with them the traps.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <limits.h>
#include <process.h>
typedef unsigned uint; typedef unsigned char uchar; typedef unsigned short ushort; typedef unsigned long long u64;
#undef min
#undef max
#undef LONG_MIN
#undef LONG_MAX
#undef ULONG_MAX
#define LONG_MIN LLONG_MIN
#define LONG_MAX LLONG_MAX
#define ULONG_MAX ULLONG_MAX
#define ulong u64
#define long long long
#define global
#define constant
#define kernel
#define reqd_work_group_size(x, y, z)
#define intel_reqd_sub_group_size(n)
#define inline static inline
#define clz(x) (sizeof(x) == 8 ? ((x) ? __builtin_clzll(x) : 64) : ((x) ? __builtin_clz((uint)(x)) : 32))
#define mul_hi(a, b) (u64)((unsigned __int128)(a) * (b) >> 64)
#define min(a, b) ((a) < (b) ? (a) : (b))
#define max(a, b) ((a) > (b) ? (a) : (b))
#define atomic_inc(p) ((*(p))++)
#define atom_min(p, v) (*(p) = min(*(p), v))
static uint current;
#define get_global_id(d) current
#include MODULE

#define COLUMNS (sizeof(Ctx) / sizeof(void *))
static u64 size[COLUMNS];
static union { Ctx c; void *t[COLUMNS]; } a, b;
// Each table ends where a huge unmapped region starts, and more of it lies below,
// so that any wrong 32-bit index traps. A sanitizer only notices near misses.
#define GAP (64ull << 30)
void *VirtualAlloc(void *, size_t, unsigned long, unsigned long);
static void *table(u64 bytes) {
    u64 room = (bytes + 4095) & ~4095ull;
    char *p = VirtualAlloc(0, GAP * 2, 0x2000, 1);
    if (!p || !VirtualAlloc(p + GAP - room, room, 0x1000, 4)) { puts("cannot reserve memory"); exit(2); }
    return p + GAP - bytes;
}
static void load(const char *path, void **t) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(2); }
    for (int i = 0; i < COLUMNS; i++) {
        if (fread(&size[i], 8, 1, f) != 1) { puts("short file"); exit(2); }
        t[i] = table(size[i]);
        if (fread(t[i], 1, size[i], f) != size[i]) { puts("short file"); exit(2); }
    }
}
typedef struct { struct { uint code, flags; void *next, *at; uint n; size_t info[15]; } *e; void *context; } Fault;
void *SetUnhandledExceptionFilter(void *);
static int stray(Fault *f) {
    printf("STRAY %s at %p, code %p (stray is %p), item %u\n", f->e->info[0] ? "write" : "read", (void *)f->e->info[1], f->e->at, (void *)stray, current);
    for (int i = 0; i < 2 * COLUMNS; i++) {
        u64 base = (u64)(i < COLUMNS ? a.t[i] : b.t[i - COLUMNS]), end = base + size[i % COLUMNS];
        if ((u64)f->e->info[1] - end < GAP) printf("table %d (0 is st), byte %lld past its end\n", i % (int)COLUMNS, (u64)f->e->info[1] - end);
    }
    fflush(stdout);
    _exit(3);
}
int main(int argc, char **argv) {
    load(argv[1], a.t);
    load(argv[1], b.t);
    if (argc > 3) printf("%u\n", a.c.use[atoi(argv[3])]); // self-test: this index should trap
    uint arg = argc > 2 ? atoi(argv[2]) : 0, n = COUNT(a.c.st, SLOT), bad = 0;
    SetUnhandledExceptionFilter(stray);
    printf("state %u, %u items\n", a.c.st[0], n);
    for (uint i = 0; i < n; i++) { current = i; PASS_NAME(&a.c, arg); }
    puts("forwards done");
    for (uint i = n; i-- > 0;) { current = i; PASS_NAME(&b.c, arg); }
    for (int i = 0; i < COLUMNS; i++) if (memcmp(a.t[i], b.t[i], size[i])) {
        u64 at = 0;
        while (((uchar *)a.t[i])[at] == ((uchar *)b.t[i])[at]) at++;
        printf("table %d (0 is st) depends on order, first at byte %llu\n", i, at);
        bad = 1;
    }
    printf("errors %u\n", a.c.link[L_ERRORS]);
    return bad;
}
