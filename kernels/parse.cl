// Milestone 1 parser. The only construct is a function returning a constant:
//     int NAME ( [void] ) { return INTEGER ; }
// Every token tests whether such a function starts there. Milestone 3 replaces
// this with the general parser from docs/DESIGN.md, section 7.
#include "program.h"

#define TOKENS global const uchar *src, global const uchar *kind, global const uint *pos, global const ushort *len
#define PASS_TOKENS src, kind, pos, len

constant char keywords[] =
    "auto\0break\0case\0char\0const\0continue\0default\0do\0double\0else\0enum\0extern\0float\0for\0"
    "goto\0if\0inline\0int\0long\0register\0restrict\0return\0short\0signed\0sizeof\0static\0struct\0"
    "switch\0typedef\0union\0unsigned\0void\0volatile\0while\0_Bool\0_Complex\0_Imaginary\0";

inline bool word_is(TOKENS, uint t, constant const char *s) {
    return kind[t] == T_ID && text_is(src, pos[t], len[t], s);
}

inline bool is_keyword(TOKENS, uint t) {
    for (uint k = 0; keywords[k]; k++) {
        if (word_is(PASS_TOKENS, t, keywords + k)) return true;
        while (keywords[k]) k++;
    }
    return false;
}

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
GROUP_KERNEL parse_match(global const uint *st, TOKENS, global const uint *file_off, global const uint *file_len,
                         global uint *size, global uint *is_func, global ushort *fail, global uint *self) {
    uint t = item(), n = COUNT(st, S_TOK);
    if (t >= n) return;
    uint f = file_of(file_off, COUNT(st, S_FILE), pos[t]);
    uint file_end = file_off[f] + file_len[f];
    uint at = t, err = 0;
#define EXPECT(cond, e) if (!err) { if (at < n && pos[at] < file_end && (cond)) at++; else err = e; }
    EXPECT(word_is(PASS_TOKENS, at, "int"), E_INT)
    EXPECT(kind[at] == T_ID && !is_keyword(PASS_TOKENS, at), E_NAME)
    EXPECT(kind[at] == '(', E_LPAREN)
    if (!err && at < n && word_is(PASS_TOKENS, at, "void")) at++;
    EXPECT(kind[at] == ')', E_RPAREN)
    EXPECT(kind[at] == '{', E_LBRACE)
    EXPECT(word_is(PASS_TOKENS, at, "return"), E_RETURN)
    EXPECT(kind[at] == T_NUM, E_CONST)
    if (!err) {
        ulong v;
        err = integer(PASS_TOKENS, at - 1, &v);
        if (err) at--;
    }
    EXPECT(kind[at] == ';', E_SEMI)
    EXPECT(kind[at] == '}', E_RBRACE)
    size[t] = err ? 0 : at - t;
    is_func[t] = !err;
    fail[t] = (at - t) | err << 8;
    self[t] = t;
}

// A function must start at the first token of a file and after each function.
// Records the earliest failure per file as position << 32 | code.
GROUP_KERNEL parse_check(global const uint *st, global const uint *pos, global const uint *file_off,
                         global const uint *file_len, global const uint *size, global const ushort *fail,
                         global ulong *file_err, global uint *link) {
    uint t = item(), n = COUNT(st, S_TOK);
    if (t >= n || size[t]) return;
    uint f = file_of(file_off, COUNT(st, S_FILE), pos[t]);
    bool due = t == 0 || pos[t - 1] < file_off[f];
    for (uint k = 9; k <= 10; k++) due |= t >= k && size[t - k] == k; // 10 with `void`
    if (!due) return;
    uint at = t + (fail[t] & 255), end = file_off[f] + file_len[f];
    uint where = at < n ? min(pos[at], end) : end;
    atom_min((volatile global ulong *)&file_err[f], (ulong)where << 32 | fail[t] >> 8);
    atomic_inc((volatile global uint *)&link[K_ERRORS]);
}

GROUP_KERNEL find_main(global const uint *st, TOKENS, global const uint *func_tok, global uint *link) {
    uint f = item();
    if (f >= COUNT(st, S_FUNC) || !word_is(PASS_TOKENS, func_tok[f] + 1, "main")) return;
    atomic_inc((volatile global uint *)&link[K_MAINS]);
    atomic_min((volatile global uint *)&link[K_MAIN], f);
}

GROUP_KERNEL func_values(global const uint *st, TOKENS, global const uint *func_tok, global const uint *size,
                         global uint *func_value) {
    uint f = item();
    if (f >= COUNT(st, S_FUNC)) return;
    ulong v = 0;
    integer(PASS_TOKENS, func_tok[f] + size[func_tok[f]] - 3, &v);
    func_value[f] = (uint)v;
}
