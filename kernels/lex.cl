// Data-parallel lexer; see docs/DESIGN.md, section 5.
// A state machine step is a function packed as 4 bits per input state. Chunk
// functions are composed per region, then real states are pushed back down.
#include "program.h"
#include "lex_tables.h"
#include "operators.h"

enum { N, SLASH, LINE, BLOCK, BSTAR, STR, STRE, CHR, CHRE, ID, NUM, NUME, DOT, DOT2, NUMQ, STATES };
#define IDENTITY 0xfedcba9876543210UL

inline uint apply(ulong f, uint s) { return (uint)(f >> (4 * s)) & 15; }

// First f, then g.
inline ulong compose(ulong f, ulong g) {
    ulong h = 0;
    for (uint s = 0; s < STATES; s++) h |= (ulong)apply(g, apply(f, s)) << (4 * s);
    return h;
}

inline uint next_state(uint s, uchar c, uint std) { return apply(lex_next[lex_class[c]][std == STD_C23], s); }

// ---- Splicing ---------------------------------------------------------------

kernel void splice_counts(global uint *st) { COUNT(st, S_RCHUNK) = div_up(COUNT(st, S_RAW), CHUNK); }

GROUP_KERNEL splice_count(global const uint *st, global const uchar *raw, global uint *first) {
    uint c = item(), n = COUNT(st, S_RAW), kept = 0;
    if (c >= COUNT(st, S_RCHUNK)) return;
    for (uint i = c * CHUNK, end = min(i + CHUNK, n); i < end; i++) kept += !spliced_out(raw, n, i);
    first[c] = kept;
}

// Counts lines, so that any position can be turned into a line number.
GROUP_KERNEL raw_lines(global const uint *st, global const uchar *raw, global uint *lines) {
    uint c = item(), n = COUNT(st, S_RAW), count = 0;
    if (c >= COUNT(st, S_RCHUNK)) return;
    for (uint i = c * CHUNK, end = min(i + CHUNK, n); i < end; i++) count += raw[i] == '\n';
    lines[c] = count;
}

GROUP_KERNEL splice_copy(global const uint *st, global const uchar *raw, global const uint *first, global uchar *src) {
    uint c = item(), n = COUNT(st, S_RAW);
    if (c >= COUNT(st, S_RCHUNK)) return;
    uint to = first[c];
    for (uint i = c * CHUNK, end = min(i + CHUNK, n); i < end; i++)
        if (!spliced_out(raw, n, i)) src[to++] = raw[i];
}

// Translates file offsets from raw to spliced positions.
GROUP_KERNEL splice_files(global const uint *st, global const uchar *raw, global const uint *first,
                          global const uint *raw_off, global uint *file_off) {
    uint f = item(), n = COUNT(st, S_RAW);
    if (f >= COUNT(st, S_FILE)) return;
    uint c = raw_off[f] / CHUNK, to = first[c];
    for (uint i = c * CHUNK; i < raw_off[f]; i++) to += !spliced_out(raw, n, i);
    file_off[f] = to;
}

// ---- State machine -----------------------------------------------------------

kernel void lex_counts(global uint *st) {
    COUNT(st, S_CHUNK) = div_up(COUNT(st, S_SRC), CHUNK);
    COUNT(st, S_REGION) = div_up(COUNT(st, S_CHUNK), CHUNK);
}

GROUP_KERNEL lex_func(global const uint *st, global const uchar *src, global ulong *func, global const uint *link) {
    uint c = item(), n = COUNT(st, S_SRC), c23 = link[L_STD] == STD_C23;
    if (c >= COUNT(st, S_CHUNK)) return;
    ulong f = IDENTITY;
    for (uint i = c * CHUNK, end = min(i + CHUNK, n); i < end; i++) f = compose(f, lex_next[lex_class[src[i]]][c23]);
    func[c] = f;
}

// ---- Turning chunk functions into the state at the start of each chunk -----

GROUP_KERNEL fn_reduce(global const uint *st, global const ulong *func, global ulong *region) {
    uint r = item();
    if (r >= COUNT(st, S_REGION)) return;
    ulong f = IDENTITY;
    for (uint c = r * CHUNK, end = min(c + CHUNK, COUNT(st, S_CHUNK)); c < end; c++) f = compose(f, func[c]);
    region[r] = f;
}

// Sequential, but a region is 64 KB of source, so there are few of them.
kernel void fn_top(global const uint *st, global ulong *region) {
    if (st[ST_STATE] != STATE_OK) return;
    uint s = 0;
    for (uint r = 0; r < COUNT(st, S_REGION); r++) {
        uint next = apply(region[r], s);
        region[r] = s;
        s = next;
    }
}

GROUP_KERNEL fn_down(global const uint *st, global const ulong *func, global const ulong *region,
                     global uchar *entry) {
    uint r = item();
    if (r >= COUNT(st, S_REGION)) return;
    uint s = region[r];
    for (uint c = r * CHUNK, end = min(c + CHUNK, COUNT(st, S_CHUNK)); c < end; c++) {
        entry[c] = s;
        s = apply(func[c], s);
    }
}

// ---- Classifying bytes ------------------------------------------------------

inline bool number(uint s) { return s == NUM || s == NUME; }

// Length of the L, u, U or u8 that starts at i and belongs to the literal after it, or 0.
inline uint prefix_at(global const uchar *src, uint n, uint i, uint std) {
    uchar a = src[i], b = at(src, n, i + 1), c = at(src, n, i + 2);
    if (b == '"' || b == '\'') return a == 'L' || (std && (a == 'u' || a == 'U'));
    return std && a == 'u' && b == '8' && (c == '"' || (c == '\'' && std == STD_C23)) ? 2 : 0;
}

// Describes byte i given the states before and after it: a mark for everything
// except operators, which return 0 with *op set to operator_at().
inline uint classify(global const uchar *src, uint n, uint i, uint before, uint after, uint std, uint *op) {
    uchar c = src[i], next = at(src, n, i + 1);
    *op = 0;
    if (c == 0) return T_EOF;
    if (c == '\n' && before != BLOCK && before != BSTAR) return T_LINE;
    switch (before) {
        case STR: case STRE: case CHR: case CHRE: case NUMQ: return T_REST;
        case LINE: case BLOCK: case BSTAR: return 0;
    }
    if (after == LINE || after == BLOCK) return 0;
    if (after == ID) {
        if (before == ID) return T_REST;
        uint p = prefix_at(src, n, i, std);
        return !p ? T_ID : src[i + p] == '"' ? T_STR : T_CHR;
    }
    if (after == NUMQ) return word(next) ? T_REST : T_CHR;
    if (number(after)) return number(before) || before == DOT || before == DOT2 ? T_REST : T_NUM;
    if (after == STR || after == CHR) {
        bool prefix = before == ID && ((prefix_at(src, n, i - 1, std) == 1 && (i < 2 || !word(src[i - 2]))) ||
                                       (i > 1 && prefix_at(src, n, i - 2, std) == 2 && (i < 3 || !word(src[i - 3]))));
        return prefix ? T_REST : after == STR ? T_STR : T_CHR;
    }
    if (after == SLASH && (next == '/' || next == '*')) return 0;
    if ((after == DOT || after == DOT2) && digit(next)) return T_NUM;
    if (c <= ' ') return 0;
    *op = operator_at(src, n, i);
    return *op ? 0 : T_BAD;
}

// Skip function of each chunk: input is how many bytes of an operator that
// began earlier are still to come (0 to 3).
GROUP_KERNEL lex_skip(global const uint *st, global const uchar *src, global const uchar *entry,
                      global ulong *func, global const uint *link) {
    uint c = item(), n = COUNT(st, S_SRC), std = link[L_STD];
    if (c >= COUNT(st, S_CHUNK)) return;
    uint s = entry[c];
    uint skip[4] = {0, 1, 2, 3};
    for (uint i = c * CHUNK, end = min(i + CHUNK, n); i < end; i++) {
        uint after = next_state(s, src[i], std), op;
        classify(src, n, i, s, after, std, &op);
        for (uint k = 0; k < 4; k++) skip[k] = skip[k] ? skip[k] - 1 : op ? (op >> 8) - 1 : 0;
        s = after;
    }
    func[c] = skip[0] | skip[1] << 4 | skip[2] << 8 | skip[3] << 12;
}

// Marks each byte with the kind of token starting there, T_REST, or 0.
GROUP_KERNEL lex_mark(global const uint *st, global const uchar *src, global const uchar *entry,
                      global const uchar *entry_skip, global uchar *mark, global uint *starts, global const uint *link) {
    uint c = item(), n = COUNT(st, S_SRC), std = link[L_STD];
    if (c >= COUNT(st, S_CHUNK)) return;
    uint s = entry[c], skip = entry_skip[c], count = 0;
    for (uint i = c * CHUNK, end = min(i + CHUNK, n); i < end; i++) {
        uint after = next_state(s, src[i], std), op;
        uint m = classify(src, n, i, s, after, std, &op);
        if (skip) {
            skip--;
            m = T_REST;
        } else if (op) {
            m = op & 255;
            skip = (op >> 8) - 1;
        }
        mark[i] = m;
        count += m != 0 && m < T_LINE;
        s = after;
    }
    starts[c] = count;
}

// Exists so that its sizing pass checks a table's capacity.
GROUP_KERNEL fits(global const uint *st) {}

GROUP_KERNEL lex_emit(global const uint *st, global const uchar *mark, global const uint *first,
                      global uchar *tok_kind, global uint *tok_pos, global ushort *tok_len) {
    uint c = item(), n = COUNT(st, S_SRC);
    if (c >= COUNT(st, S_CHUNK)) return;
    uint t = first[c];
    for (uint i = c * CHUNK, end = min(i + CHUNK, n); i < end; i++) {
        uint m = mark[i];
        if (m == 0 || m >= T_LINE) continue;
        uint len = 1;
        while (len < 65535 && i + len < n && mark[i + len] == T_REST) len++;
        tok_kind[t] = m;
        tok_pos[t] = i;
        tok_len[t] = len;
        t++;
    }
}

// ---- Names -------------------------------------------------------------------
// Names live in an open-addressing hash table. A name's ID is its slot number.
// Which slot a colliding name gets depends on timing, so IDs may be compared
// for equality but must never influence output.

constant char keyword_list[44][15] = {
    "auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else", "enum", "extern",
    "float", "for", "goto", "if", "inline", "int", "long", "register", "restrict", "return", "short",
    "signed", "sizeof", "static", "struct", "switch", "typedef", "union", "unsigned", "void", "volatile",
    "while", "_Bool", "_Complex", "_Imaginary",
    "_Static_assert", "_Alignas", "_Alignof", "_Noreturn", "_Generic", // from C11 on, but _Generic always, for <tgmath.h>
    "true", "false", // from C23 on
};
// Other spellings, all from C23 on.
constant struct { char name[14]; uchar kind; } keyword_names[10] = {
    {"bool", K_BOOL}, {"static_assert", K_STATIC_ASSERT}, {"alignas", K_ALIGNAS}, {"alignof", K_ALIGNOF}, {"__arccc_va", K_VA},
    {"constexpr", K_CONSTEXPR}, {"_BitInt", K_BITINT},
    {"typeof", K_TYPEOF}, {"typeof_unqual", K_TYPEOF_UNQUAL}, {"nullptr", K_NULLPTR},
};

kernel void name_size(global uint *st) {
    uint want = max(st[ST_CAP + S_LEX], 32u) * 2 - 1; // pasting adds names later
    COUNT(st, S_NAME) = 1u << (32 - clz(want));
}

GROUP_KERNEL name_clear(global const uint *st, global uint *name_tok) {
    uint s = item();
    if (s < COUNT(st, S_NAME)) name_tok[s] = NONE;
}

GROUP_KERNEL name_intern(global const uint *st, global const uchar *src, global const uchar *kind,
                         global const uint *pos, global const ushort *len, global uint *name_tok, global uint *val, global const uint *link) {
    uint t = item(), first = link[L_LEX], mask = COUNT(st, S_NAME) - 1;
    if (t >= COUNT(st, S_LEX) || t < first) return;
    val[t] = NONE;
    if (kind[t] != T_ID) return;
    uint h = 2166136261u, n = len[t];
    for (uint i = 0; i < n; i++) h = (h ^ src[pos[t] + i]) * 16777619u;
    h ^= h >> 15;
    for (uint s = h & mask;; s = (s + 1) & mask) {
        uint owner = name_tok[s];
        if (owner == NONE) {
            owner = atomic_cmpxchg((volatile global uint *)&name_tok[s], NONE, t);
            if (owner == NONE) owner = t;
        }
        if (len[owner] == n && same_text(src, pos[owner], pos[t], n)) { val[t] = s; return; }
    }
}

GROUP_KERNEL name_classify(global const uint *st, global const uchar *src, global const uint *pos,
                           global const ushort *len, global const uint *name_tok, global uchar *name_kind, global const uint *link) {
    uint s = item();
    if (s >= COUNT(st, S_NAME)) return;
    uint t = name_tok[s], found = T_ID;
    if (t == NONE) return;
    uint std = link[L_STD], known = std == STD_C23 ? 44 : 42;
    if (len[t] <= 14) {
        for (uint k = 0; k < known; k++) if ((std || k < 37 || k == 41) && text_is(src, pos[t], len[t], keyword_list[k])) found = KW(k);
        for (uint k = 0; k < 10 && std == STD_C23; k++) if (text_is(src, pos[t], len[t], keyword_names[k].name)) found = keyword_names[k].kind;
    }
    name_kind[s] = found;
}

GROUP_KERNEL name_keywords(global const uint *st, global const uint *val, global const uchar *name_kind,
                           global uchar *kind) {
    uint t = item();
    if (t < COUNT(st, S_LEX) && val[t] != NONE) kind[t] = name_kind[val[t]];
}
