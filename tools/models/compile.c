// Runs everything after the preprocessor on the CPU. tools/cpu.py builds and calls this.
//   compile.exe t.bin OUT.exe [backwards]   compiles
//   compile.exe t.bin fuzz FIRST COUNT      compiles damaged copies, to find endless loops and wrong indices
// A kernel that never ends can freeze the whole computer when it runs on the GPU. Here a
// watchdog names the pass and the row instead.
#define MODULE_TABLE
#include "shim.h"
#include "program.h"
uint current;
#include "tables.h"
void diag_text(constant Ctx *);
typedef struct { const char *name; void (*run)(constant Ctx *, uint); } Kernel;
#define K(name) void name(constant Ctx *, uint);
#include "kernel_list.h"
#undef K
#define K(name) {#name, name},
static Kernel kernels[] = {
#include "kernel_list.h"
};
static const char *columns[] = {"st",
#include "column_list.h"
};

typedef struct { char op[8], w[4][24]; uint x, y, arg; int fn, a, b, c; } Step;
static Step steps[1024];
static int count;
static Ctx *c = &a.c;

static int column(const char *name) {
    for (int i = 0; i < COLUMNS; i++) if (!strcmp(columns[i], name)) return i;
    printf("no table %s\n", name);
    exit(2);
}
static void read_steps(const char *dump) {
    char path[1024], line[256];
    snprintf(path, sizeof path, "%s.passes", dump);
    FILE *f = fopen(path, "r");
    if (!f) { perror(path); exit(2); }
    while (fgets(line, sizeof line, f)) {
        Step *s = &steps[count++];
        int n = sscanf(line, "%7s %u %u", s->op, &s->x, &s->y);
        if (!strcmp(s->op, "run") || !strcmp(s->op, "one") || !strcmp(s->op, "custom")) {
            sscanf(line, "%*s %*u %*u %23s %23s %u", s->w[0], s->w[1], &s->arg);
            s->fn = -1;
            for (int i = 0; i < sizeof kernels / sizeof *kernels; i++) if (!strcmp(kernels[i].name, s->w[0])) s->fn = i;
            if (s->fn < 0 && strcmp(s->w[0], "fits") && strcmp(s->w[0], "diag_text")) { printf("no kernel %s\n", s->w[0]); exit(2); }
        } else {
            sscanf(line, "%*s %*u %*u %23s %23s %23s", s->w[0], s->w[1], s->w[2]);
            s->a = column(s->w[0]);
            s->b = column(s->w[1]);
            if (*s->w[2]) s->c = column(s->w[2]);
        }
    }
    fclose(f);
}

static volatile int step_now = -1;
static volatile uint tick, seed;
static void where(void) { printf("pass %d: %s, arg %u, item %u, seed %u\n", step_now, steps[step_now].w[0], steps[step_now].arg, current, seed); }
void Sleep(unsigned long);
static void watchdog(void *unused) {
    for (uint seen = 0, still = 0;; Sleep(1000)) {
        still = tick == seen ? still + 1 : 0;
        seen = tick;
        if (still < 10 || step_now < 0) continue;
        printf("ENDLESS ");
        where();
        fflush(stdout);
        _exit(6);
    }
}
static int stray_at(Fault *f) { where(); return stray(f); }

static void fit(uint slot) {
    if (COUNT(c->st, slot) <= c->st[ST_CAP + slot] || c->st[ST_STATE]) return;
    c->st[ST_STATE] = STATE_NEED_MEMORY;
    c->st[ST_PASS] = slot;
}
static u64 *sorted;
static int by_key(const void *x, const void *y) { u64 p = *(u64 *)x, q = *(u64 *)y; return p < q ? -1 : p > q; }

static void run_steps(bool backwards) {
    for (int k = 0; k < count; k++) {
        Step *s = &steps[k];
        step_now = k;
        tick++;
        uint *x = a.t[s->a], *y = a.t[s->b], *z = a.t[s->c];
        if (!strcmp(s->op, "one")) {
            current = 0;
            if (s->fn < 0) diag_text(c); else kernels[s->fn].run(c, s->arg);
            continue;
        }
        if (!strcmp(s->op, "custom")) { // diag_place, after an error
            if (c->st[ST_STATE] == STATE_SOURCE_ERROR) for (current = 0; current < COUNT(c->st, S_TU); current++) kernels[s->fn].run(c, s->arg);
            continue;
        }
        fit(s->x);
        if (c->st[ST_STATE]) continue;
        uint n = COUNT(c->st, s->x), sum = 0;
        if (!strcmp(s->op, "run")) {
            if (s->fn < 0) continue;
            n = n ? ((n - 1) >> s->y) + 1 : 0;
            for (uint i = 0; i < n; i++) { current = backwards ? n - 1 - i : i; kernels[s->fn].run(c, s->arg); tick++; }
        } else if (!strcmp(s->op, "scan")) {
            for (uint i = 0; i < n; i++) { uint v = x[i]; y[i] = sum; sum += v; }
            COUNT(c->st, s->y) = sum;
        } else if (!strcmp(s->op, "compact")) {
            for (uint i = 0; i < n; i++) sum += y[i];
            COUNT(c->st, s->y) = sum;
            fit(s->y);
            if (c->st[ST_STATE]) continue;
            for (uint i = 0, to = 0; i < n; i++) if (y[i]) z[to++] = x[i];
        } else { // sort: the row number keeps it stable
            uint mask = s->y == 32 ? ~0u : (1u << s->y) - 1;
            sorted = realloc(sorted, 16ull * (n + 1));
            for (uint i = 0; i < n; i++) { sorted[2 * i] = (u64)(x[i] & mask) << 32 | i; sorted[2 * i + 1] = (u64)x[i] << 32 | y[i]; }
            qsort(sorted, n, 16, by_key);
            for (uint i = 0; i < n; i++) { x[i] = sorted[2 * i + 1] >> 32; y[i] = (uint)sorted[2 * i + 1]; }
        }
    }
    step_now = -1;
}

// Damages the program: tokens are swapped, copied over others, or taken out.
static u64 random_state;
static uint next_random(void) { random_state = random_state * 6364136223846793005ull + 1442695040888963407ull; return random_state >> 33; }
// Taking out attributes rebuilds the tokens from t0.
#define EACH(X) X(t0) X(kind) X(tflag) X(at) X(len) X(pos) X(val)
static void damage(void) {
    uint n = COUNT(c->st, S_TOK), from = 0;
    for (uint i = 0; i < n; i++) if (c->kind[i] == T_EOF && i + 1 < n) from = i + 1;
    from = max(from, n > 2000 ? n - 2000 : 0); // mostly skips the headers
    uint room = n - 1 - from, edits = 1 + next_random() % 3;
    if (room < 2) return;
    for (uint e = 0; e < edits; e++) {
        uint i = from + next_random() % room, j = next_random() % 2 ? from + next_random() % room : min(i + 1 + next_random() % 4, n - 2);
        switch (next_random() % 3) {
#define SWAP(f) { u64 v = c->f[i]; c->f[i] = c->f[j]; c->f[j] = v; }
            case 0: EACH(SWAP) break;
#define COPY(f) c->f[i] = c->f[j];
            case 1: EACH(COPY) break;
#define MOVE(f) memmove(c->f + i, c->f + i + 1, (n - 1 - i) * sizeof *c->f);
            case 2: EACH(MOVE) COUNT(c->st, S_TOK) = --n; room--; break;
        }
    }
}
static void show_source(void) {
    for (uint i = 0, n = COUNT(c->st, S_TOK); i < n; i++) fprintf(stderr, "%s%.*s", c->tflag[i] & 1 ? "\n" : " ", c->len[i], c->src + c->pos[i]);
}

int main(int argc, char **argv) {
    load(argv[1], a.t);
    read_steps(argv[1]);
    SetUnhandledExceptionFilter(stray_at);
    _beginthread(watchdog, 0, 0);
    if (c->st[0]) { printf("the dump has state %u\n", c->st[0]); return 2; }
    if (argc > 4) {
        load(argv[1], b.t);
        uint first = atoi(argv[3]), errors = 0, good = 0, other = 0, runs = atoi(argv[4]);
        for (uint r = 0; r < runs; r++) {
            seed = first + r;
            random_state = seed * 0x9e3779b97f4a7c15ull;
            for (int i = 0; i < COLUMNS; i++) memcpy(a.t[i], b.t[i], size[i]);
            if (seed) damage();
            if (c->kind[COUNT(c->st, S_TOK) - 1] != T_EOF) continue; // the lexer always ends with one
            if (argc > 5) { show_source(); fflush(stderr); }
            run_steps(seed & 1);
            uint state = c->st[ST_STATE];
            *(state == STATE_OK ? &good : state == STATE_SOURCE_ERROR ? &errors : &other) += 1;
        }
        printf("ended %u %u %u\n", good, errors, other);
        return 0;
    }
    run_steps(argc > 3);
    if (c->st[ST_STATE] == STATE_SOURCE_ERROR) { fwrite(c->diag, 1, COUNT(c->st, S_DIAG), stdout); return 1; }
    if (c->st[ST_STATE]) { printf("state %u, slot %u\n", c->st[ST_STATE], c->st[ST_PASS]); return 4; }
    FILE *f = fopen(argv[2], "wb");
    if (!f) { perror(argv[2]); return 2; }
    fwrite(c->out, 1, COUNT(c->st, S_OUT), f);
    return fclose(f) != 0;
}
