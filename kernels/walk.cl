// The directive walk: one work-item per translation unit goes through its
// directives in order, and never looks at ordinary text.
#include "pp.h"

// Walks this many directives, and expands this many tokens, before a pass ends.
#define WALK_STEPS 8192
#define LINE_STEPS 65536
#define INCLUDE_DEPTH 100 // two words per level
#define PACK_DEPTH 156    // and two for each #pragma pack(push), after those
#define UNIT_STACK 512    // words per unit; must match src/compile.rs

static void report(constant Ctx *c, uint u, uint t, uint code, uint pos, uint len) {
    if (code == E_POOL || c->tu_err[u] != ULONG_MAX) return;
    c->tu_err[u] = code;
    c->err_pos[u] = c->lpos[t];
    c->err_txt[u] = pos;
    c->err_len[u] = len;
    atomic_inc(ATOMIC(c->link[L_ERRORS]));
}

// ---- Conditions ----------------------------------------------------------------
typedef struct { ulong v; bool is_unsigned, bad; } Value; // bad: a division by zero that may go unused

static bool number_value(constant Ctx *c, uint t, Value *out) {
    uint i = c->lpos[t], end = i + c->llen[t], base = 10;
    if (c->src[i] == '0') {
        base = 8;
        if (i + 1 < end && (c->src[i + 1] | 32) == 'x') { base = 16; i += 2; }
        else if (i + 1 < end && (c->src[i + 1] | 32) == 'b' && c->link[L_STD] == STD_C23) { base = 2; i += 2; }
    }
    ulong v = 0;
    uint digits = 0;
    for (; i < end; i++, digits++) {
        if (digits && separator(c->src, i, end, base)) continue;
        uint x = digit_value(c->src[i]);
        if (x >= base) break;
        v = v * base + x;
    }
    if (!digits) return false;
    uint u = 0, l = 0;
    for (; i < end; i++) {
        uchar x = c->src[i] | 32;
        if (x == 'u') u++;
        else if (x == 'l') l++;
        else if (x == 'w' && !l && c->link[L_STD] == STD_C23 && i + 1 < end && c->src[i + 1] == c->src[i] - 'w' + 'b') { l = 1; i++; }
        else return false;
    }
    out->v = v;
    out->is_unsigned = u || v >> 63;
    out->bad = false;
    return u < 2 && l < 3;
}

static bool char_value(constant Ctx *c, uint t, Value *out) {
    uint i = c->lpos[t], end = i + c->llen[t] - 1;
    uchar p = c->src[i];
    bool wide = p == 'L' || (p == 'u' && c->src[i + 1] != '8'), utf32 = p == 'U', utf8 = p == 'u' && !wide;
    while (c->src[i] != '\'') i++;
    i++;
    uint v = 0, n = 0;
    while (i < end) {
        uint x = c->src[i++];
        if (x == '\\' && i < end) {
            x = c->src[i++];
            if (x >= '0' && x <= '7') {
                x -= '0';
                for (uint k = 0; k < 2 && i < end && c->src[i] >= '0' && c->src[i] <= '7'; k++) x = x * 8 + c->src[i++] - '0';
            } else if (x == 'x') {
                x = 0;
                for (; i < end; i++) {
                    uint h = c->src[i] - '0';
                    if (h > 9) { h = (c->src[i] | 32) - 'a' + 10; if (h < 10 || h > 15) break; }
                    x = x * 16 + h;
                }
            } else x = x == 'n' ? '\n' : x == 't' ? '\t' : x == 'r' ? '\r' : x == 'a' ? 7 : x == 'b' ? 8 : x == 'f' ? 12 : x == 'v' ? 11 : x;
        }
        v = utf32 ? x : wide ? x & 0xffff : v << 8 | (x & 255);
        n++;
    }
    wide |= utf32 | utf8;
    out->v = wide ? v : n == 1 ? (ulong)(long)(char)v : (ulong)(long)(int)v;
    out->is_unsigned = wide;
    out->bad = false;
    return n > 0;
}

#define NEST 48
// Unary operators and brackets on the operator stack
enum { U_NEG = 1, U_PLUS, U_NOT, U_LNOT, U_PAREN, U_THEN, U_ELSE };

inline uint binary_level(uint k) {
    switch (k) {
        case '*': case '/': case '%': return 12;
        case '+': case '-': return 11;
        case T_SHL: case T_SHR: return 10;
        case '<': case '>': case T_LE: case T_GE: return 9;
        case T_EQ: case T_NE: return 8;
        case '&': return 7;
        case '^': return 6;
        case '|': return 5;
        case T_ANDAND: return 4;
        case T_OROR: return 3;
        case U_THEN: case U_ELSE: return 2;
        case U_PAREN: return 0;
    }
    return 13; // unary
}

// Applies the operator on top of the stack. All operands are evaluated; an
// unused division by zero is forgotten.
static void reduce(Value *v, uint *nv, uint k) {
    Value b = v[*nv - 1];
    if (k <= U_LNOT) {
        b.v = k == U_NEG ? -b.v : k == U_NOT ? ~b.v : k == U_LNOT ? !b.v : b.v;
        if (k == U_LNOT) b.is_unsigned = false;
        v[*nv - 1] = b;
        return;
    }
    --*nv;
    Value a = v[*nv - 1], r;
    if (k == U_ELSE) {
        --*nv;
        Value q = v[*nv - 1];
        r = q.v ? a : b;
        r.bad |= q.bad;
        r.is_unsigned = a.is_unsigned || b.is_unsigned;
        v[*nv - 1] = r;
        return;
    }
    bool u = a.is_unsigned || b.is_unsigned, compare = true;
    long x = (long)a.v, y = (long)b.v;
    r.bad = a.bad || b.bad;
    r.is_unsigned = false;
    switch (k) {
        case T_ANDAND: r.v = a.v && b.v; r.bad = a.bad || (a.v && b.bad); break;
        case T_OROR: r.v = a.v || b.v; r.bad = a.bad || (!a.v && b.bad); break;
        case T_EQ: r.v = a.v == b.v; break;
        case T_NE: r.v = a.v != b.v; break;
        case '<': r.v = u ? a.v < b.v : x < y; break;
        case '>': r.v = u ? a.v > b.v : x > y; break;
        case T_LE: r.v = u ? a.v <= b.v : x <= y; break;
        case T_GE: r.v = u ? a.v >= b.v : x >= y; break;
        default: compare = false; r.v = 0;
    }
    if (!compare) {
        r.is_unsigned = k == T_SHL || k == T_SHR ? a.is_unsigned : u;
        switch (k) {
            case '*': r.v = a.v * b.v; break;
            case '+': r.v = a.v + b.v; break;
            case '-': r.v = a.v - b.v; break;
            case '&': r.v = a.v & b.v; break;
            case '^': r.v = a.v ^ b.v; break;
            case '|': r.v = a.v | b.v; break;
            case T_SHL: r.v = b.v > 63 ? 0 : a.v << b.v; break;
            case T_SHR: r.v = b.v > 63 ? (a.is_unsigned || x >= 0 ? 0 : ~(ulong)0) : a.is_unsigned ? a.v >> b.v : (ulong)(x >> b.v); break;
            case '/': case '%': {
                if (!b.v) { r.bad = true; break; }
                // One unsigned division serves every case, as it is long code on this GPU.
                bool na = !u && x < 0, nb = !u && y < 0;
                ulong n = na ? -a.v : a.v, d = nb ? -b.v : b.v, q = n / d;
                r.v = k == '/' ? (na != nb ? -q : q) : (na ? -(n - q * d) : n - q * d);
                break;
            }
        }
    }
    v[*nv - 1] = r;
}

// An expanded condition: a list in `pool`, or `n` tokens in `row` if n is not 0.
// Either way, position 0 is the end.
#define SHORT_TOKENS 64
typedef struct { uint n, row[SHORT_TOKENS]; } Short;
inline uint token_at(constant Ctx *c, const Short *s, uint x) { return s->n ? s->row[x - 1] : c->pool[x] & REF; }
inline uint after(constant Ctx *c, const Short *s, uint x) { return s->n ? (x < s->n ? x + 1 : 0) : c->pool[x + 1]; }

// Expands an ordinary condition without touching memory, which is many times
// faster than the general expander. Returns false, and leaves the condition to
// that one, whenever the result might depend on anything subtle: # and ##,
// variable arguments, a macro inside itself, or a call that starts in one
// macro and ends in another.
#define SHORT_FRAMES 12
#define SHORT_ARGS 16
#define SHORT_STEPS 512
static bool expand_short(constant Ctx *c, uint unit, uint at, uint end, Short *out, uint *steps) {
    uint f_at[SHORT_FRAMES], f_end[SHORT_FRAMES], f_dir[SHORT_FRAMES], f_args[SHORT_FRAMES], a_at[SHORT_ARGS], a_end[SHORT_ARGS];
    uint top = 0, args = 0, base = 0, dir = NONE, step = 0; // the current frame, whose arguments start at `base`
    bool good = true, done = false;
    out->n = 0;
    for (; step < SHORT_STEPS && good && !done; step++) {
        if (at == end) {
            if (top == 0) { done = true; break; }
            if (dir != NONE) args = base; // arguments of a finished macro
            top--;
            at = f_at[top]; end = f_end[top]; dir = f_dir[top]; base = f_args[top];
            continue;
        }
        uint t = at++, k = c->lkind[t], name = c->lval[t], par = dir == NONE ? NO_PARAM : c->lpar[t], d = NONE, flags = 0;
        uint from, to, into = NONE, first = args;
        if (k == '#' || k == T_HASHHASH || out->n >= SHORT_TOKENS - 3) { good = false; break; }
        if (par != NO_PARAM) { from = a_at[base + par]; to = a_end[base + par]; }
        else {
            if (name != NONE) d = macro_of(c, unit, name, ANY_TIME);
            if (d != NONE) flags = c->dir_flags[d];
            if (flags >> 4 == MAGIC_DEFINED) { // copy the operand as it is
                out->row[out->n++] = t;
                if (at < end && c->lkind[at] == '(') out->row[out->n++] = at++;
                if (at == end || (dir != NONE && c->lpar[at] != NO_PARAM)) { good = false; break; }
                out->row[out->n++] = at++;
                continue;
            }
            if (d == NONE) { out->row[out->n++] = t; continue; }
            if (flags >> 4 || flags & (MF_PASTE | MF_VARIADIC) || d == dir) good = false;
            for (uint i = 0; i < top; i++) if (f_dir[i] == d) good = false;
            if (flags & MF_FUNC && good) {
                if (at == end) { good = false; break; } // the ( may follow in another macro
                if (c->lkind[at] != '(') { out->row[out->n++] = t; continue; }
                uint depth = 0, n = 0, begin = ++at, params = c->dir_par[d];
                bool closed = false;
                for (; at < end && good && !closed && step < SHORT_STEPS; at++, step++) {
                    uint q = c->lkind[at];
                    if (dir != NONE && c->lpar[at] != NO_PARAM) good = false; // may contain commas
                    if (q == '(') depth++;
                    closed = q == ')' && depth == 0;
                    if (closed || (q == ',' && depth == 0)) {
                        if (args + n >= SHORT_ARGS) { good = false; break; }
                        a_at[args + n] = begin;
                        a_end[args + n++] = at;
                        begin = at + 1;
                    } else if (q == ')') depth--;
                }
                bool blank = params == 0 && n == 1 && a_at[args] == a_end[args];
                if (!closed || (n != params && !blank)) good = false;
                args += n;
            }
            from = c->dir_body[d];
            to = c->dir_end[d];
            into = d;
        }
        if (!good || top == SHORT_FRAMES) { good = false; break; }
        f_at[top] = at; f_end[top] = end; f_dir[top] = dir; f_args[top] = base;
        top++;
        at = from; end = to; dir = into; base = first;
    }
    *steps += step;
    return good && done && out->n;
}

constant struct { char name[13]; uint since; } attributes[6] = {
    {"deprecated", 201904}, {"fallthrough", 201910}, {"maybe_unused", 202106}, {"nodiscard", 202003}, {"noreturn", 202202}, {"_Noreturn", 202202},
};
static uint attribute_value(constant Ctx *c, uint t) {
    uint at = c->lpos[t], n = c->llen[t];
    if (n > 4 && c->src[at] == '_' && c->src[at + 1] == '_' && c->src[at + n - 1] == '_') { at += 2; n -= 4; } // __name__
    for (uint i = 0; i < 6; i++) if (text_is(c->src, at, n, attributes[i].name)) return attributes[i].since;
    return 0;
}

// Evaluates an expanded condition. Returns 0 or an error, with its token in *etok.
static uint evaluate(constant Ctx *c, uint unit, const Short *s, uint x, uint file, bool *result, uint *etok) {
    Value v[NEST];
    uint op[NEST], nv = 0, no = 0;
    bool operand = true; // one is expected next
    while (x) {
        uint t = token_at(c, s, x), k = c->lkind[t];
        *etok = t;
        x = after(c, s, x);
        if (nv >= NEST - 1 || no >= NEST - 1) return E_CONDITION;
        if (operand) {
            Value a = {0, false, false};
            if (c->lkind[t] == T_NUM) { if (!number_value(c, t, &a)) return E_CONDITION; }
            else if (k == T_CHR) { if (!char_value(c, t, &a)) return E_CONDITION; }
            else if (c->link[L_STD] == STD_C23 && text_is(c->src, c->lpos[t], c->llen[t], "true")) a.v = 1;
            else if (c->lval[t] != NONE || k == T_ID) {
                uint d = c->lval[t] == NONE ? NONE : macro_of(c, unit, c->lval[t], ANY_TIME);
                uint magic = d == NONE ? 0 : c->dir_flags[d] >> 4;
                if (magic >= MAGIC_HAS_INCLUDE) {
                    if (!x || c->lkind[token_at(c, s, x)] != '(') return E_CONDITION;
                    x = after(c, s, x);
                    if (!x) return E_CONDITION;
                    if (magic == MAGIC_HAS_EMBED) {
                        uint size = 0, depth = 0, last = NONE, end = x;
                        for (; end; end = after(c, s, end)) {
                            uint y = token_at(c, s, end), q = c->lkind[y];
                            if (q == ')' && depth-- == 0) break;
                            depth += q == '(';
                            size += 1 + c->llen[y];
                        }
                        if (!end || end == x) return E_CONDITION;
                        Made m = {reserve(c, S_SRC, size), 0, size};
                        if (!fits_table(c, S_SRC, m.at, size)) m.cap = 0; // `pools` notices
                        for (; x != end; x = after(c, s, x)) { uint y = token_at(c, s, x); spell(c, &m, y, last); last = y; }
                        x = after(c, s, x);
                        uint k = find_include(c, file, ASK_HAS_EMBED, m.at, m.n);
                        if (k == NONE) ask_for(c, file, ASK_HAS_EMBED, m.at, m.n);
                        else a.v = c->inc_to[k]; // the host gives the value itself
                        v[nv++] = a;
                        operand = false;
                        continue;
                    }
                    uint first = token_at(c, s, x), last = first, style = c->lkind[first], n = 1;
                    x = after(c, s, x);
                    bool name = magic == MAGIC_HAS_ATTRIBUTE;
                    if (name ? c->lkind[first] == ')' : style != '<' && style != T_STR) return E_CONDITION;
                    while (x && (name ? c->lkind[token_at(c, s, x)] != ')' : style == '<' && c->lkind[last] != '>')) {
                        uint y = token_at(c, s, x);
                        if (!name && y != last + 1) return E_CONDITION; // a header's name must be in one piece
                        last = y;
                        n++;
                        x = after(c, s, x);
                    }
                    if (!x || c->lkind[token_at(c, s, x)] != ')') return E_CONDITION;
                    x = after(c, s, x);
                    if (name) a.v = n == 1 ? attribute_value(c, first) : 0;
                    else {
                        uint pos = c->lpos[first] + 1, len = (style == '<' ? c->lpos[last] : pos + c->llen[first] - 2) - pos;
                        uint k = find_include(c, file, style == '<' ? '<' : '"', pos, len);
                        if (k == NONE) ask_for(c, file, style == '<' ? '<' : '"', pos, len); // the walk runs again once it is known
                        else a.v = c->inc_to[k] != NONE;
                    }
                } else if (magic == MAGIC_DEFINED) {
                    bool paren = x && c->lkind[token_at(c, s, x)] == '(';
                    if (paren) x = after(c, s, x);
                    uint name = x ? token_at(c, s, x) : 0;
                    if (!x || (c->lval[name] == NONE && c->lkind[name] != T_ID)) return E_CONDITION;
                    a.v = c->lval[name] != NONE && macro_of(c, unit, c->lval[name], ANY_TIME) != NONE;
                    x = after(c, s, x);
                    if (paren) {
                        if (!x || c->lkind[token_at(c, s, x)] != ')') return E_CONDITION;
                        x = after(c, s, x);
                    }
                }
            } else {
                uint u = k == '-' ? U_NEG : k == '+' ? U_PLUS : k == '~' ? U_NOT : k == '!' ? U_LNOT : k == '(' ? U_PAREN : 0;
                if (!u) return E_CONDITION;
                op[no++] = u;
                continue;
            }
            v[nv++] = a;
            operand = false;
            continue;
        }
        uint level = k == '?' ? 2 : k == ':' || k == ')' ? 1 : binary_level(k);
        if (level == 13) return E_CONDITION;
        // `?` groups to the right, so it leaves an earlier `? :` alone.
        while (no && op[no - 1] != U_THEN && (k == '?' ? binary_level(op[no - 1]) > 2 : binary_level(op[no - 1]) >= max(level, 1u))) reduce(v, &nv, op[--no]);
        if (k == ')') {
            if (!no || op[no - 1] != U_PAREN) return E_CONDITION;
            no--;
            continue;
        }
        if (k == ':') {
            if (!no || op[no - 1] != U_THEN) return E_CONDITION;
            op[no - 1] = U_ELSE;
        } else op[no++] = k == '?' ? U_THEN : k;
        operand = true;
    }
    if (operand) return E_CONDITION;
    while (no) {
        if (op[no - 1] == U_PAREN || op[no - 1] == U_THEN) return E_CONDITION;
        reduce(v, &nv, op[--no]);
    }
    if (v[0].bad) return E_ZERO;
    *result = v[0].v != 0;
    return 0;
}

// Carries out #pragma pack, given what follows `pack`. Returns 0 or an error.
// What Clang would ignore with a warning is an error here.
static uint set_pack(constant Ctx *c, uint u, global uint *stack, const Short *s, uint x, uint *etok) {
    enum { SET, PUSH, POP, SHOW };
    uint action = SET, label = NONE, value = NONE, items = 0, t = token_at(c, s, x);
    bool comma = false;
    if (c->lkind[t] != '(') return E_PACK;
    for (x = after(c, s, x); x; x = after(c, s, x)) { // the checks below allow three items at most
        *etok = t = token_at(c, s, x);
        uint k = c->lkind[t], at = c->lpos[t], n = c->llen[t];
        if (k == ')' && !comma) break;
        if (items && !comma) {
            if (k != ',') return E_PACK;
            comma = true;
            continue;
        }
        bool name = c->lval[t] != NONE || k == T_ID;
        if (k == T_NUM && value == NONE && action != SHOW) {
            Value v;
            if (!number_value(c, t, &v) || v.v > 16) return E_PACK;
            uint size = v.v; // Intel's compiler gets `size & (size - 1)` wrong here in 64 bits
            if (size & (size - 1)) return E_PACK;
            value = size ? 32 - clz(size) : 0; // pack(0) means the default, as in Clang
        } else if (name && !items) {
            action = text_is(c->src, at, n, "push") ? PUSH : text_is(c->src, at, n, "pop") ? POP : text_is(c->src, at, n, "show") ? SHOW : SET;
            if (action == SET) return E_PACK;
        } else if (name && (action == PUSH || action == POP) && label == NONE && value == NONE) label = c->lval[t];
        else return E_PACK;
        items++;
        comma = false;
    }
    if (!x) return E_PACK;
    uint depth = c->w_packs[u];
    if (action == PUSH) {
        if (depth == PACK_DEPTH) return E_PACK_DEPTH;
        stack[2 * depth] = label;
        stack[2 * depth + 1] = c->w_pack[u];
        c->w_packs[u] = depth + 1;
    } else if (action == POP) { // a label that was never pushed, or an empty stack, changes nothing
        uint to = depth;
        while (to && label != NONE && stack[2 * (to - 1)] != label) to--;
        if (to) { c->w_pack[u] = stack[2 * to - 1]; c->w_packs[u] = to - 1; }
    }
    if (value == NONE && !items) value = 0; // pack() goes back to the default
    if (value != NONE) c->w_pack[u] = value;
    return 0;
}

// ---- The walk --------------------------------------------------------------------

// Records that `key` means directive `dir`, or nothing if NONE, from here on.
static void add_event(constant Ctx *c, uint u, uint key, uint dir) {
    uint e = reserve(c, S_EVT, 1);
    if (!fits_table(c, S_EVT, e, 1)) return;
    ulong want = (ulong)u << 32 | key;
    uint mask = COUNT(c->st, S_MAC) - 1, s = mac_hash(u, key) & mask;
    for (uint n = 0; n <= mask; n++, s = (s + 1) & mask) {
        ulong k = c->mac_key[s];
        if (k == MAC_EMPTY) k = atom_cmpxchg((volatile global ulong *)&c->mac_key[s], MAC_EMPTY, want);
        if (k == MAC_EMPTY) c->mac_last[s] = NONE;
        if (k == MAC_EMPTY || k == want) break;
    }
    c->ev_dir[e] = dir;
    c->ev_at[e] = c->w_time[u];
    c->ev_prev[e] = c->mac_last[s];
    c->mac_last[s] = e;
}

static void add_range(constant Ctx *c, uint u, uint from, uint to) {
    if (from >= to) return;
    uint r = reserve(c, S_RNG, 1);
    if (!fits_table(c, S_RNG, r, 1)) return;
    c->rg_tu[r] = u;
    c->rg_seq[r] = c->tu_rgs[u]++;
    c->rg_tok[r] = from;
    c->rg_len[r] = to - from;
    c->rg_pack[r] = c->w_pack[u];
    c->w_time[u] += to - from;
}

inline uint first_dir(constant Ctx *c, uint file) { return file ? c->file_dir[file - 1] + 1 : 0; }
inline uint first_token(constant Ctx *c, uint file) { return file ? c->dir_tok[c->file_dir[file - 1]] + 1 : 0; }

// arg: round | rounds << 16
PASS(walk, S_TU) {
    enum { FRESH, ACTIVE, ARRIVING, FINISHED }; // ARRIVING: at a branch whose earlier branches were not taken
    uint state = c->w_state[i];
    if (state == FINISHED) return;
    global uint *stack = &c->wstk[i * UNIT_STACK];
    uint sp = c->w_sp[i], open = c->w_open[i], d = c->w_dir[i];
    if (state == FRESH) { // built-in macros, then the command line, then the unit's own file
        c->w_time[i] = sp = open = d = 0;
        stack[0] = first_dir(c, c->tu_file[i]) - 1; // its text follows that end-of-file
        stack[1] = 0;
        stack[2] = c->file_dir[0]; // the second built-in file comes next
        stack[3] = 0;
        sp = 2;
        state = ACTIVE;
    }
    uint lines = 0; // tokens expanded
    for (uint step = 0; step < WALK_STEPS && lines < LINE_STEPS && state != FINISHED; step++) {
        uint tok = c->dir_tok[d], end = c->dir_end[d], kind = c->dir_kind[d], from = end, next = d + 1, eval = 0;
        bool arriving = state == ARRIVING;
        state = ACTIVE;
        if (c->dir_err[d] && (arriving || !is_elif(kind) || c->dir_err[d] == E_ELSE)) {
            uint t = c->dir_etok[d];
            report(c, i, t, c->dir_err[d], c->lpos[t], c->llen[t]);
            state = FINISHED;
            break;
        }
        switch (kind) {
            case PD_EOF:
                if (sp == 0) {
                    add_range(c, i, tok, tok + 1); // later passes stop at this token
                    state = FINISHED;
                } else {
                    sp--;
                    d = stack[2 * sp];
                    open = stack[2 * sp + 1];
                    from = c->dir_end[d];
                    next = d + 1;
                }
                break;
            case PD_DEFINE: add_event(c, i, c->lval[c->dir_name[d]], d); break;
            case PD_UNDEF: add_event(c, i, c->lval[c->dir_name[d]], NONE); break;
            case PD_ONCE: add_event(c, i, KEY_ONCE | file_of(c->file_off, COUNT(c->st, S_FILE), c->lpos[tok]), d); break;
            case PD_IF: case PD_IFDEF: case PD_IFNDEF: case PD_ELIF: case PD_ELIFDEF: case PD_ELIFNDEF: case PD_ELSE: case PD_ENDIF: {
                bool opens = kind == PD_IF || kind == PD_IFDEF || kind == PD_IFNDEF;
                if (opens) open++;
                else if (open == 0) {
                    report(c, i, tok, E_NO_IF, c->lpos[tok + 1], c->llen[tok + 1]);
                    state = FINISHED;
                    break;
                }
                if (kind == PD_ENDIF) { open--; break; }
                if (c->dir_next[d] == NONE) {
                    report(c, i, tok, E_ENDIF, c->lpos[tok + 1], c->llen[tok + 1]);
                    state = FINISHED;
                    break;
                }
                if (kind == PD_ELSE && arriving) break;
                if (!opens && !arriving) { // the branch before this one was taken
                    next = c->dir_next[d];
                    from = c->dir_tok[next];
                    if (c->dir_kind[next] == PD_ENDIF) break; // which closes the group normally
                    break; // and any other branch is skipped the same way
                }
                bool yes = false;
                if (kind == PD_IF || kind == PD_ELIF) { eval = 1; break; }
                yes = (macro_of(c, i, c->lval[c->dir_name[d]], ANY_TIME) != NONE) == (kind == PD_IFDEF || kind == PD_ELIFDEF);
                if (!yes) { next = c->dir_next[d]; from = c->dir_tok[next]; state = ARRIVING; }
                break;
            }
            case PD_INCLUDE: case PD_PACK: eval = 1; break;
            case PD_LINE: {
                Value v;
                uint t = c->dir_body[d];
                if (t < end && c->lkind[t] == T_NUM && number_value(c, t, &v)) {
                    c->dir_par[d] = (uint)v.v;
                    c->dir_name[d] = t + 1 < end && c->lkind[t + 1] == T_STR ? t + 1 : NONE;
                    add_event(c, i, KEY_LINE, d);
                } else { report(c, i, tok, E_DIRECTIVE, c->lpos[tok + 1], c->llen[tok + 1]); state = FINISHED; }
                break;
            }
            case PD_ERROR: {
                uint a = c->dir_body[d], pos = a < end ? c->lpos[a] : 0;
                report(c, i, tok, E_ERROR, pos, a < end ? c->lpos[end - 1] + c->llen[end - 1] - pos : 0);
                state = FINISHED;
                break;
            }
        }
        if (eval) { // conditions and included names share one expander, as it is long code
            uint body = c->dir_body[d], first = body < end ? c->lkind[body] : 0, pos = 0, len = 0, style = 0, err = 0, etok = tok + 1;
            bool yes = false;
            bool embed = kind == PD_INCLUDE && c->dir_flags[d] & IF_EMBED, plain = embed && (first == T_STR || first == '<');
            for (uint b = body; b < end && plain; b++) plain = c->lval[b] == NONE || macro_of(c, i, c->lval[b], ANY_TIME) == NONE;
            if (plain) { style = ASK_EMBED; pos = c->lpos[body]; len = c->lpos[end - 1] + c->llen[end - 1] - pos; }
            else if (kind == PD_INCLUDE && !embed && first == T_STR) { style = '"'; pos = c->lpos[body] + 1; len = c->llen[body] - 2; }
            else if (kind == PD_INCLUDE && !embed && first == '<') {
                style = '<';
                pos = c->lpos[body] + 1;
                while (len < 1024 && c->src[pos + len] != '>' && c->src[pos + len] != '\n') len++;
                if (c->src[pos + len] != '>') { err = E_INCLUDE_NAME; etok = body; }
            } else {
                Ex e = {0};
                e.unit = i;
                e.time = ANY_TIME;
                e.base = e.first = body;
                e.end = end;
                Short quick; // not cleared, as it does not fit in registers
                quick.n = 0;
                if (kind != PD_INCLUDE && expand_short(c, i, body, end, &quick, &lines)) { e.done = 1; e.out.head = 1; }
                else quick.n = 0;
                while (!e.done && !e.err && lines + e.work < 2 * LINE_STEPS) { expand_step(c, &e); lines++; }
                lines += e.work;
                if (e.err) { err = e.err; etok = e.etok ? e.etok : etok; }
                else if (!e.done) err = E_MACRO_SIZE;
                else if (kind == PD_PACK) err = e.out.head ? set_pack(c, i, stack + 2 * INCLUDE_DEPTH, &quick, e.out.head, &etok) : E_PACK;
                else if (kind != PD_INCLUDE) err = evaluate(c, i, &quick, e.out.head, file_of(c->file_off, COUNT(c->st, S_FILE), c->lpos[tok]), &yes, &etok);
                else {
                    uint t = e.out.head ? c->pool[e.out.head] & REF : 0;
                    err = E_INCLUDE_NAME;
                    if (t && embed && (c->lkind[t] == T_STR || c->lkind[t] == '<')) {
                        uint size = 0, last = NONE;
                        for (uint x = e.out.head; x; x = c->pool[x + 1]) size += 1 + c->llen[c->pool[x] & REF];
                        Made m = make_text(c, &e, size);
                        for (uint x = e.out.head; x; x = c->pool[x + 1]) { spell(c, &m, c->pool[x] & REF, last); last = c->pool[x] & REF; }
                        err = 0;
                        style = ASK_EMBED;
                        pos = m.at;
                        len = m.n;
                    } else if (embed) {}
                    else if (t && c->lkind[t] == T_STR) { err = 0; style = '"'; pos = c->lpos[t] + 1; len = c->llen[t] - 2; }
                    else if (t && c->lkind[t] == '<') { // the name is what the tokens spell
                        uint size = 0;
                        for (uint x = e.out.head; x; x = c->pool[x + 1]) size += 1 + c->llen[c->pool[x] & REF];
                        Made m = make_text(c, &e, size);
                        for (uint x = c->pool[e.out.head + 1]; x && err; x = c->pool[x + 1]) {
                            uint y = c->pool[x] & REF;
                            if (c->lkind[y] == '>') { err = 0; break; }
                            if (m.n && c->pool[x] & F_SPACE) make_char(c, &m, ' ');
                            for (uint k = 0; k < c->llen[y]; k++) make_char(c, &m, c->src[c->lpos[y] + k]);
                        }
                        style = '<';
                        pos = m.at;
                        len = m.n;
                    }
                }
            }
            if (err) {
                report(c, i, tok, err, c->lpos[etok], c->llen[etok]);
                state = FINISHED;
                break;
            }
            if (kind == PD_PACK) yes = true;
            if (kind != PD_INCLUDE) {
                if (!yes) { next = c->dir_next[d]; from = c->dir_tok[next]; state = ARRIVING; }
            } else {
                uint f = file_of(c->file_off, COUNT(c->st, S_FILE), c->lpos[tok]), to = NONE, k = find_include(c, f, style, pos, len);
                if (k == NONE) { // go on without it, to find out what else is missing
                    ask_for(c, f, style, pos, len);
                } else if ((to = c->inc_to[k]) == NONE || sp >= INCLUDE_DEPTH) {
                    report(c, i, tok, to == NONE ? E_INCLUDE : E_INCLUDE_DEPTH, pos, len);
                    state = FINISHED;
                    break;
                } else if (macro_of(c, i, KEY_ONCE | to, ANY_TIME) == NONE) {
                    stack[2 * sp] = d;
                    stack[2 * sp + 1] = open;
                    sp++;
                    open = 0;
                    next = first_dir(c, to);
                    from = first_token(c, to);
                }
            }
        }
        if (state == FINISHED) break;
        add_range(c, i, from, c->dir_tok[next]);
        d = next;
    }
    c->w_state[i] = state;
    c->w_sp[i] = sp;
    c->w_open[i] = open;
    c->w_dir[i] = d;
    uint rounds = arg >> 16;
    if (state != FINISHED && (arg & 0xffff) + 1 == rounds) atomic_max(ATOMIC(COUNT(c->st, S_ROUND)), 2 * rounds);
}
