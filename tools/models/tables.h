// Loads the tables of ARCCC_DUMP into memory where every wrong index traps.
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
