// Milestone 1 parser. The only construct is a function returning a constant:
//     int NAME ( [void] ) { return INTEGER ; }
// Every token tests whether such a function starts there. Milestone 3 replaces
// this with the general parser from docs/DESIGN.md, section 7.
#include "program.h"

#define TOKENS global const uchar *src, global const uchar *kind, global const uint *pos, global const ushort *len
#define PASS_TOKENS src, kind, pos, len

// Parses an integer constant. Returns 0, E_CONST, or E_RANGE.
inline uint integer(TOKENS, uint t, ulong *value) {
    uint i = pos[t], end = i + len[t], base = 10;
    if (src[i] == '0') {
        base = 8;
        if (len[t] > 1 && (src[i + 1] | 32) == 'x') { base = 16; i += 2; }
    }
    uint digits = 0;
    bool big = false;
    ulong v = 0;
    for (; i < end; i++, digits++) {
        uchar c = src[i], low = c | 32;
        uint d = c >= '0' && c <= '9' ? c - '0' : low >= 'a' && low <= 'f' ? low - 'a' + 10 : 99;
        if (d >= base) break;
        if (v > (ULONG_MAX - d) / base) big = true;
        v = v * base + d;
    }
    // Suffix: u, l, ll in either order; both letters of ll must match in case.
    bool u = false, l = false;
    while (i < end) {
        if (!u && (src[i] | 32) == 'u') { u = true; i++; }
        else if (!l && (src[i] | 32) == 'l') { l = true; i += i + 1 < end && src[i + 1] == src[i] ? 2 : 1; }
        else return E_CONST;
    }
    *value = v;
    return digits == 0 ? E_CONST : big ? E_RANGE : 0;
}

// size[t]: tokens in the function starting at t, or 0.
// fail[t]: if 0, how many tokens did match, and what was expected next << 8.
GROUP_KERNEL parse_match(global const uint *st, TOKENS, global uint *size, global uint *is_func,
                         global ushort *fail, global uint *self) {
    uint t = item(), n = COUNT(st, S_TOK);
    if (t >= n) return;
    uint at = t, err = 0;
#define EXPECT(k, e) if (!err) { if (kind[at] == (k)) at++; else err = e; } // stops at T_EOF
    EXPECT(K_INT, E_INT)
    EXPECT(T_ID, E_NAME)
    EXPECT('(', E_LPAREN)
    if (!err && kind[at] == K_VOID) at++;
    EXPECT(')', E_RPAREN)
    EXPECT('{', E_LBRACE)
    EXPECT(K_RETURN, E_RETURN)
    EXPECT(T_NUM, E_CONST)
    if (!err) {
        ulong v;
        err = integer(PASS_TOKENS, at - 1, &v);
        if (err) at--;
    }
    EXPECT(';', E_SEMI)
    EXPECT('}', E_RBRACE)
    size[t] = err ? 0 : at - t;
    is_func[t] = !err;
    fail[t] = (at - t) | err << 8;
    self[t] = t;
}

inline void report(global ulong *file_err, global uint *link, uint file, uint where, uint code) {
    atom_min((volatile global ulong *)&file_err[file], (ulong)where << 32 | code);
    atomic_inc((volatile global uint *)&link[L_ERRORS]);
}

// A function must start at the first token of a file and after each function.
GROUP_KERNEL parse_check(global const uint *st, global const uchar *kind, global const uint *pos,
                         global const uint *file_off, global const uint *size, global const ushort *fail,
                         global ulong *file_err, global uint *link) {
    uint t = item();
    if (t >= COUNT(st, S_TOK) || size[t] || kind[t] == T_EOF) return;
    bool due = t == 0 || kind[t - 1] == T_EOF;
    for (uint k = 9; k <= 10; k++) due |= t >= k && size[t - k] == k; // 10 with `void`
    if (!due) return;
    uint at = t + (fail[t] & 255);
    report(file_err, link, file_of(file_off, COUNT(st, S_FILE), pos[t]), pos[at] - (kind[at] == T_EOF), fail[t] >> 8);
}

GROUP_KERNEL func_first(global const uint *st, global const uint *val, global const uint *func_tok, global uint *name_def) {
    uint f = item();
    if (f < COUNT(st, S_FUNC)) atomic_min((volatile global uint *)&name_def[val[func_tok[f] + 1]], f);
}

GROUP_KERNEL func_values(global const uint *st, TOKENS, global const uint *val, global const uint *file_off,
                         global const uint *func_tok, global const uint *size, global const uint *name_def,
                         global uint *func_value, global ulong *file_err, global uint *link) {
    uint f = item();
    if (f >= COUNT(st, S_FUNC)) return;
    uint t = func_tok[f];
    ulong v = 0;
    integer(PASS_TOKENS, t + size[t] - 3, &v);
    func_value[f] = (uint)v;
    if (name_def[val[t + 1]] != f)
        report(file_err, link, file_of(file_off, COUNT(st, S_FILE), pos[t]), pos[t + 1], E_REDEFINED);
    else if (text_is(src, pos[t + 1], len[t + 1], "main")) link[L_MAIN] = f;
}
