// Diagnostics. These passes do work only after a source error.
#include "program.h"

kernel void link_init(global uint *link) {
    link[L_ERRORS] = 0;
    link[L_MAIN] = NONE;
    link[L_ERROR] = 0;
    link[L_PENDING] = 0;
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

// Writes a message, replacing '%' with the text of the token at source position `at`.
inline void put_error(Text *t, global const uint *st, global const uchar *src, global const uchar *kind,
                      global const uint *pos, global const ushort *len, uint code, uint at) {
    constant const char *s = "";
    switch (code) {
#define X(c, text) case c: s = text; break;
        ERRORS(X)
#undef X
    }
    put_text(t, "error: ");
    for (; *s; s++) {
        if (*s != '%') { put_char(t, *s); continue; }
        uint a = 0, b = COUNT(st, S_TOK); // first token at or after `at`
        while (a < b) { uint mid = (a + b) / 2; if (pos[mid] < at) a = mid + 1; else b = mid; }
        if (a == COUNT(st, S_TOK) || kind[a] == T_EOF) put_text(t, "end of file");
        else for (uint i = 0; i < min((uint)len[a], 40u); i++) put_char(t, src[pos[a] + i]);
    }
    put_char(t, '\n');
}

kernel void diag_text(global const Ctx *C) {
    Ctx c = *C;
    if (c.st[ST_STATE] != STATE_SOURCE_ERROR) return;
    Text t = {c.diag, 0, c.st[ST_CAP + S_DIAG]};
    for (uint f = 0; f < COUNT(c.st, S_FILE); f++) {
        if (c.file_err[f] == ULONG_MAX) continue;
        uint at = c.file_err[f] >> 32;
        for (uint i = 0; i < c.name_len[f]; i++) put_char(&t, c.names[c.name_off[f] + i]);
        put_char(&t, ':');
        put_uint(&t, c.line[f] + 1);
        put_char(&t, ':');
        put_uint(&t, c.raw_pos[f] - max(c.line_start[f], c.raw_off[f]) + 1);
        put_text(&t, ": ");
        put_error(&t, c.st, c.src, c.kind, c.pos, c.len, (uint)c.file_err[f], at);
    }
    if (c.link[L_ERROR]) put_error(&t, c.st, c.src, c.kind, c.pos, c.len, c.link[L_ERROR], 0);
    COUNT(c.st, S_DIAG) = t.n;
}
