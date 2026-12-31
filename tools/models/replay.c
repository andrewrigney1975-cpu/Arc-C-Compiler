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
#include "shim.h"
#include MODULE
#include "tables.h"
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
