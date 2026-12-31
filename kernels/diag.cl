// Diagnostics. These passes do work only after a source error.
#include "program.h"

kernel void link_init(global uint *link) {
    link[L_ERRORS] = 0;
    link[L_MAIN] = NONE;
    link[L_ERROR] = 0;
}

GROUP_KERNEL diag_init(global const uint *st, global ulong *file_err, global uint *line, global uint *line_start,
                       global uint *raw_pos) {
    uint f = item();
    if (f >= COUNT(st, S_FILE)) return;
    file_err[f] = ULONG_MAX;
    line[f] = 0;
    line_start[f] = 0;
    raw_pos[f] = 0;
}

kernel void diag_size(global const uint *st, global uint *args, uint index) {
    set_groups(args, index, st[ST_STATE] == STATE_SOURCE_ERROR ? div_up(COUNT(st, S_RCHUNK), WG) : 0);
}

// Finds the raw position of each file's error and counts the newlines before it.
GROUP_KERNEL diag_lines(global const uint *st, global const uchar *raw, global const uint *first,
                        global const uint *raw_off, global const ulong *file_err, global uint *line,
                        global uint *line_start, global uint *raw_pos) {
    uint c = item(), n = COUNT(st, S_RAW), files = COUNT(st, S_FILE);
    if (c >= COUNT(st, S_RCHUNK)) return;
    uint i = c * CHUNK, end = min(i + CHUNK, n), at = first[c];
    uint f = file_of(raw_off, files, i);
    for (; i < end; i++) {
        while (f + 1 < files && raw_off[f + 1] <= i) f++;
        bool kept = !spliced_out(raw, n, i);
        uint err = (uint)(file_err[f] >> 32);
        if (kept && at == err) raw_pos[f] = i;
        if (raw[i] == '\n' && (kept ? at < err : at <= err)) {
            atomic_inc((volatile global uint *)&line[f]);
            atomic_max((volatile global uint *)&line_start[f], i + 1);
        }
        at += kept;
    }
}

typedef struct { global uchar *p; uint n, cap; } Text;

inline void put_char(Text *t, uchar c) { if (t->n < t->cap) t->p[t->n++] = c; }
inline void put_text(Text *t, constant const char *s) { while (*s) put_char(t, *s++); }
inline void put_uint(Text *t, uint v) {
    uint scale = 1;
    while (v / scale >= 10) scale *= 10;
    for (; scale; scale /= 10) put_char(t, '0' + v / scale % 10);
}

inline void put_error(Text *t, uint code) {
    put_text(t, "error: ");
    switch (code) {
        case E_INT: put_text(t, "expected 'int'"); break;
        case E_NAME: put_text(t, "expected a function name"); break;
        case E_LPAREN: put_text(t, "expected '('"); break;
        case E_RPAREN: put_text(t, "expected ')'"); break;
        case E_LBRACE: put_text(t, "expected '{'"); break;
        case E_RETURN: put_text(t, "expected 'return'"); break;
        case E_CONST: put_text(t, "expected an integer constant"); break;
        case E_SEMI: put_text(t, "expected ';'"); break;
        case E_RBRACE: put_text(t, "expected '}'"); break;
        case E_RANGE: put_text(t, "integer constant is too large"); break;
        case E_NO_MAIN: put_text(t, "undefined symbol 'main'"); break;
        case E_REDEFINED: put_text(t, "redefinition of a function"); break;
    }
    put_char(t, '\n');
}

kernel void diag_text(global uint *st, global const uchar *names, global const uint *name_off,
                      global const uint *name_len, global const uint *raw_off, global const ulong *file_err,
                      global const uint *line, global const uint *line_start, global const uint *raw_pos, global const uint *link,
                      global uchar *out) {
    if (st[ST_STATE] != STATE_SOURCE_ERROR) return;
    Text t = {out, 0, st[ST_CAP + S_DIAG]};
    for (uint f = 0; f < COUNT(st, S_FILE); f++) {
        if (file_err[f] == ULONG_MAX) continue;
        for (uint i = 0; i < name_len[f]; i++) put_char(&t, names[name_off[f] + i]);
        put_char(&t, ':');
        put_uint(&t, line[f] + 1);
        put_char(&t, ':');
        put_uint(&t, raw_pos[f] - max(line_start[f], raw_off[f]) + 1);
        put_text(&t, ": ");
        put_error(&t, (uint)file_err[f]);
    }
    if (link[L_ERROR]) put_error(&t, link[L_ERROR]);
    COUNT(st, S_DIAG) = t.n;
}
