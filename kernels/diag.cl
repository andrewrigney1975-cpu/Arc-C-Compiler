// Diagnostics. These passes do work only after a source error.
#include "program.h"
#include "position.h"

kernel void link_init(global uint *link, uint std) {
    link[L_ERRORS] = 0;
    link[L_MAIN] = NONE;
    link[L_ERROR] = 0;
    link[L_PENDING] = 0;
    link[L_LIVE] = 0;
    link[L_LEX] = 0;
    link[L_STD] = std;
}

// The passes below do nothing unless there was an error.
kernel void diag_size(global const uint *st, global uint *args, uint index) {
    set_groups(args, index, st[ST_STATE] == STATE_SOURCE_ERROR ? div_up(COUNT(st, S_TU), WG) : 0);
}

// Turns each unit's first error into a place in the source and the text to show.
// arg: what the error's position counts. 1: ASM rows, 2: TOK rows. The directive
// walk fills in the place itself.
PASS(diag_place, S_TU) {
    if (c->tu_err[i] == ULONG_MAX || c->err_pos[i] != NONE || arg == 0) return;
    uint t = c->tu_err[i] >> 32;
    if (arg == 1) { // the message is about a macro, which may be nested inside the use
        uint name = c->seg_etok[c->a2[t]];
        c->err_pos[i] = c->lpos[c->as_tok[t]];
        c->err_txt[i] = c->lpos[name];
        c->err_len[i] = c->llen[name];
        return;
    }
    bool eof = c->kind[t] == T_EOF;
    c->err_txt[i] = eof ? NONE : c->pos[t];
    c->err_len[i] = c->len[t];
    c->err_pos[i] = c->at[t] - eof; // the newline added after the last line
}

typedef struct { global uchar *p; uint n, cap; } Text;

inline void put_char(Text *t, uchar c) { if (t->n < t->cap) t->p[t->n++] = c; }
inline void put_text(Text *t, constant const char *s) { while (*s) put_char(t, *s++); }
inline void put_uint(Text *t, uint v) {
    uint scale = 1;
    while (v / scale >= 10) scale *= 10;
    for (; scale; scale /= 10) put_char(t, '0' + v / scale % 10);
}

// Writes a message, replacing '%' with the text it is about.
static void put_error(Text *t, constant Ctx *c, uint code, uint pos, uint len) {
    constant const char *s = "";
    switch (code) {
#define X(c, text) case c: s = text; break;
        ERRORS(X)
#undef X
    }
    put_text(t, "error: ");
    for (; *s; s++) {
        if (*s != '%') { put_char(t, *s); continue; }
        if (pos == NONE) put_text(t, "end of file");
        else for (uint i = 0; i < min(len, code == E_ERROR ? 200u : 40u); i++) put_char(t, c->src[pos + i]);
    }
    put_char(t, '\n');
}

kernel void diag_text(constant Ctx *c) {
    if (c->st[ST_STATE] != STATE_SOURCE_ERROR) return;
    Text t = {c->diag, 0, c->st[ST_CAP + S_DIAG]};
    for (uint u = 0; u <= COUNT(c->st, S_TU); u++) {
        bool global_error = u == COUNT(c->st, S_TU);
        uint code = global_error ? c->link[L_ERROR] : (uint)c->tu_err[u];
        if (global_error ? !code : c->tu_err[u] == ULONG_MAX) continue;
        if (!global_error) {
            uint pos = c->err_pos[u], f = file_of(c->file_off, COUNT(c->st, S_FILE), pos), raw = raw_of(c, pos), start = raw;
            while (start > c->raw_off[f] && c->raw[start - 1] != '\n') start--;
            for (uint i = 0; i < c->name_len[f]; i++) put_char(&t, c->names[c->name_off[f] + i]);
            put_char(&t, ':');
            put_uint(&t, lines_before(c, raw) - lines_before(c, c->raw_off[f]) + 1);
            put_char(&t, ':');
            put_uint(&t, raw - start + 1);
            put_text(&t, ": ");
        }
        put_error(&t, c, code, global_error ? NONE : c->err_txt[u], global_error ? 0 : c->err_len[u]);
    }
    COUNT(c->st, S_DIAG) = t.n;
}
