// Runs the whole preprocessor on the CPU, from tables saved right after the lexer:
//   ARCCC_DUMP=lex_flags=t.bin arccc -E x.c
//   clang -O0 -w -I<kernels> tools/models/pp.c -o pp.exe
//   pp.exe t.bin [backwards]
// <kernels> is a copy of cargo's build output folder, prepared as replay.c says and
// with `#pragma once` added to each header. It prints the
// tokens as `arccc -E` does. Headers are not supported, as only the host loads them.
#include "shim.h"
#include "lex.cl"
#undef N
#define N PASS_N
#include "pp.cl"
#include "walk.cl"
#include "expand.cl"
#include "diag.cl"
#include "tables.h"

static bool backwards;
static Ctx *c;
static u64 longest;
#define RUN(slot, call) do { uint n_ = COUNT(c->st, slot); \
    for (uint i_ = 0; i_ < n_; i_++) { current = backwards ? n_ - 1 - i_ : i_; call; } } while (0)

static void fit(uint slot, const char *name) {
    if (COUNT(c->st, slot) > c->st[ST_CAP + slot]) { printf("table %s needs %u rows, has %u\n", name, COUNT(c->st, slot), c->st[ST_CAP + slot]); exit(4); }
}
#define FIT(slot) fit(S_##slot, #slot)
static void scan(uint slot, uint total, global uint *in, global uint *out) {
    uint sum = 0;
    for (uint i = 0; i < COUNT(c->st, slot); i++) { uint v = in[i]; out[i] = sum; sum += v; }
    COUNT(c->st, total) = sum;
}
static void compact(uint slot, uint to, const char *name, global uint *v, global uint *flag, global uint *out) {
    uint n = 0;
    for (uint i = 0; i < COUNT(c->st, slot); i++) n += flag[i];
    COUNT(c->st, to) = n;
    fit(to, name);
    n = 0;
    for (uint i = 0; i < COUNT(c->st, slot); i++) if (flag[i]) out[n++] = v[i];
}
static void check_errors(void) {
    if (!c->link[L_ERRORS]) return;
    c->st[ST_STATE] = STATE_SOURCE_ERROR;
    diag_text(c);
    fwrite(c->diag, 1, COUNT(c->st, S_DIAG), stdout);
    exit(1);
}
int main(int argc, char **argv) {
    load(argv[1], a.t);
    c = &a.c;
    backwards = argc > 2;
    SetUnhandledExceptionFilter(stray);
    if (c->st[0]) { printf("state %u\n", c->st[0]); return 2; }
    RUN(S_LEX, lex_flags(c, 0));
    compact(S_LEX, S_DIR, "DIR", c->l1, c->l0, c->dir_tok);
    RUN(S_DIR, dir_parse(c, 0));
    RUN(S_DIR, inc_scan(c, 0));
    scan(S_DIR, S_TMP, c->d0, c->dir_key);
    RUN(S_DIR, dir_keys(c, 0));
    for (uint level = 1; level <= 6; level++) { // as tree_build in syntax.cl
        Mins m = {c->dir_key, c->tree3, COUNT(c->st, S_DIR), c->st[ST_CAP + S_DIR]};
        for (uint i = 0; i <= (m.n - 1) >> (4 * level); i++) {
            uint least = NONE;
            for (uint j = i * 16; j < i * 16 + 16; j++) least = min(least, min_at(&m, level - 1, j));
            c->tree3[tree_level(m.cap, level) + i] = least;
        }
    }
    RUN(S_DIR, dir_links(c, 0));
    RUN(S_TU, unit_init(c, 0));
    mac_size(c->st);
    FIT(MAC);
    RUN(S_MAC, mac_clear(c, 0));
    for (uint r = 0; r < 64; r++) RUN(S_TU, walk(c, r | 64 << 16));
    pools(c, 0);
    FIT(SRC); FIT(LEX); FIT(EVT); FIT(RNG); FIT(REQ); FIT(POOL);
    if (COUNT(c->st, S_REQ)) {
        for (uint i = 0; i < COUNT(c->st, S_REQ); i++) printf("missing header %.*s\n", c->req_len[i], c->src + c->req_pos[i]);
        return 5;
    }
    check_errors();
    scan(S_TU, S_TMP, c->tu_rgs, c->tu_rg);
    RUN(S_RNG, rng_place(c, 0));
    scan(S_RNG, S_ASM, c->so_len, c->so_at);
    FIT(ASM);
    RUN(S_TU, unit_text(c, 0));
    RUN(S_ASM, asm_fill(c, 0));
    compact(S_ASM, S_SEG, "SEG", c->a1, c->a0, c->seg_asm);
    for (uint r = 0; r < 64; r++) RUN(S_SEG, expand(c, r | 64 << 16));
    pools(c, 0);
    FIT(SRC); FIT(LEX); FIT(POOL);
    RUN(S_ASM, cover_clear(c, 0));
    RUN(S_SEG, cover_mark(c, 0));
    scan(S_ASM, S_TMP, c->a0, c->a1);
    RUN(S_ASM, cover_count(c, 0));
    RUN(S_TU, diag_place(c, 1));
    check_errors();
    scan(S_ASM, S_TOK, c->a3, c->a3);
    FIT(TOK);
    RUN(S_ASM, text_emit(c, 0));
    RUN(S_TU, unit_tokens(c, 0));
    RUN(S_LEX, name_intern(c->st, c->src, c->lkind, c->lpos, c->llen, c->name_tok, c->lval, c->link));
    RUN(S_NAME, name_classify(c->st, c->src, c->lpos, c->llen, c->name_tok, c->name_kind, c->link));
    RUN(S_TOK, text_fill(c, 0));
    bool first = true;
    for (uint i = 0; i < COUNT(c->st, S_TOK); i++) {
        if (c->src[c->pos[i]] == 0) continue;
        if (!first) putchar(c->tflag[i] & 1 ? '\n' : ' ');
        first = false;
        fwrite(c->src + c->pos[i], 1, c->len[i], stdout);
    }
    puts("");
    return 0;
}
