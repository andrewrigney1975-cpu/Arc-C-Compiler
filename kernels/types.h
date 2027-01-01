// Typing and constant folding of expressions.
#include "program.h"
#include "typing.h"
#include "softfp.h"

// ---- Constants ---------------------------------------------------------------

static ulong character(constant Ctx *c, uint t, uint *type) {
    Chars s = chars_begin(c, t);
    uint v = 0, n = 0, ch;
    for (; chars_next(c, &s, &ch); n++) v = s.size == 1 ? v << 8 | ch : ch;
    if (n == 0 || (n > 1 && s.utf8)) fail(c, t, E_CONST);
    *type = s.size == 4 ? TY_UINT : s.size == 2 ? TY_USHORT : s.utf8 ? TY_UCHAR : TY_INT;
    return s.size > 1 || s.utf8 ? v : n == 1 ? (ulong)(long)(char)v : (ulong)(long)(int)v;
}

static bool fold(uint op, uint t, ulong a, ulong b, ulong *out) {
    bool u = is_unsigned(t);
    long x = (long)a, y = (long)b;
    uint bits = basic_size(t) * 8 - 1;
    switch (op) {
        case '+': *out = a + b; return true;
        case '-': *out = a - b; return true;
        case '*': *out = a * b; return true;
        case '/': if (!b || (!u && x == LONG_MIN && y == -1)) return false; *out = u ? a / b : (ulong)(x / y); return true;
        case '%': if (!b || (!u && y == -1)) { *out = 0; return b != 0; } *out = u ? a % b : (ulong)(x % y); return true;
        case '&': *out = a & b; return true;
        case '|': *out = a | b; return true;
        case '^': *out = a ^ b; return true;
        case T_SHL: *out = a << (b & bits); return true;
        case T_SHR: *out = u ? a >> (b & bits) : (ulong)(x >> (b & bits)); return true;
        case '<': *out = u ? a < b : x < y; return true;
        case '>': *out = u ? a > b : x > y; return true;
        case T_LE: *out = u ? a <= b : x <= y; return true;
        case T_GE: *out = u ? a >= b : x >= y; return true;
        case T_EQ: *out = a == b; return true;
        case T_NE: *out = a != b; return true;
    }
    return false;
}

// ---- Members -----------------------------------------------------------------

// The member named by token t in the struct whose record is `rec`, or NONE.
static uint find_member(constant Ctx *c, uint rec, uint t) {
    if (c->kind[rec] != '{') return NONE;
    uint n = COUNT(c->st, S_DCL), end = c->match[rec];
    for (uint d = first_dcl(c, rec); d < n && c->dcl_tok[d] < end; d++)
        if (c->dcl_name[d] != NONE && c->val[c->dcl_name[d]] == c->val[t] && belongs(c, d, rec)) return d;
    return NONE;
}

// Converts a constant between arithmetic types. Pointers count as integers.
static ulong const_convert(ulong v, uint from, uint to) {
    if (is_float(from)) {
        ulong d = real_resize(v, from == TY_FLOAT, false);
        if (is_float(to)) return real_resize(v, from == TY_FLOAT, to == TY_FLOAT);
        if (to == TY_BOOL) return (d << 1) != 0;
        return wrap(real_to_int(d), to);
    }
    if (is_float(to)) return real_from_int(v, !is_unsigned(from), to == TY_FLOAT);
    return is_int(to) ? wrap(v, to) : v;
}

static bool fold_real(uint op, uint t, ulong x, ulong y, ulong *out) {
    bool single = t == TY_FLOAT;
    x = real_resize(x, single, false);
    y = real_resize(y, single, false);
    int order = real_compare(x, y);
    switch (op) {
        case '+': *out = real_add(x, y); break;
        case '-': *out = real_add(x, real_neg(y)); break;
        case '*': *out = real_mul(x, y); break;
        case '/': *out = real_div(x, y); break;
        case '<': *out = order == -1; return true;
        case '>': *out = order == 1; return true;
        case T_LE: *out = order == -1 || order == 0; return true;
        case T_GE: *out = order == 1 || order == 0; return true;
        case T_EQ: *out = order == 0; return true;
        case T_NE: *out = order != 0; return true;
        default: return false;
    }
    *out = real_resize(*out, false, single);
    return true;
}

// ---- Typing ------------------------------------------------------------------

// Marks that `t` must produce an address. Returns false if it has none.
static bool take_address(constant Ctx *c, uint t) {
    t = strip_groups(c, t);
    uint r = c->role[t];
    if (r == N_ID || r == N_DEREF || r == N_INDEX || r == N_ARROW || r == N_STR || r == N_LITERAL) { c->ld[t] = 0; return true; }
    if (r == N_DOT) { c->ld[t] = 0; return true; }
    return false;
}

// 0 or `(void *)0`
static bool null_constant(constant Ctx *c, uint t) { return is_num(c, t) && c->cval[t] == 0 && (is_int(c->ty[t]) || (c->ty[t] == PTR + TY_VOID && !(c->qual[t] & ~Q_NULLPTR))); }

// Requests that t's value be converted to `to`.
static void convert(constant Ctx *c, uint t, uint to, uint at) {
    uint from = value_type(c, t);
    if (to == TY_NONE || from == TY_NONE) return;
    bool ok = to == TY_VOID || (is_arith(from) && is_arith(to)) || (IS_PTR(from) && IS_PTR(to)) || (IS_PTR(from) && to == TY_BOOL) ||
              (is_int(from) && IS_PTR(to) && null_constant(c, t)) || (is_struct(c, from) && from == to);
    if (!ok) { fail(c, at, E_CONVERT); return; }
    c->conv[t] = to;
    if (is_num(c, t) && is_arith(to)) c->cval[t] = const_convert(c->cval[t], from, to);
}

static void set_addr(constant Ctx *c, uint t, uint kind, uint sym, ulong at) {
    c->cst[t] = kind == C_ADDR && sym == NONE ? C_NUM : kind; // `&((T *)0)->x` is a number
    c->csym[t] = sym;
    c->cval[t] = at;
}
// Node t names the object of type ty at a known address.
static void set_place(constant Ctx *c, uint t, uint sym, ulong at) {
    uint k = rec_kind(c, c->ty[t]);
    set_addr(c, t, k == R_ARRAY || k == R_FUNC ? C_ADDR : C_PLACE, sym, at);
}
inline bool known_addr(constant Ctx *c, uint t) { return c->cst[t] == C_ADDR || is_num(c, t); }
inline uint sym_of(constant Ctx *c, uint t) { return is_num(c, t) ? NONE : c->csym[t]; }

static void set_const(constant Ctx *c, uint t, ulong v) {
    c->cst[t] = 1;
    c->cval[t] = is_int(c->ty[t]) ? wrap(v, c->ty[t]) : v;
}

static void type_call(constant Ctx *c, uint t) {
    uint fn = value_type(c, c->lc[t]), args = c->rc[t], n = 0;
    if (!IS_PTR(fn) || rec_kind(c, fn - PTR) != R_FUNC) { fail(c, t, E_NOT_FUNC); return; }
    uint rec = fn - PTR - TY_REC;
    if (args != NONE) {
        n = 1;
        for (uint a = args; c->role[a] == N_ARG; a = c->lc[a]) n++;
    }
    c->aux[t] = n;
    c->ty[t] = c->ty_child[rec];
    Params q = params_begin(c, rec);
    bool open = q.unprototyped;
    for (uint k = 0; k < n; k++) {
        uint a = args; // argument k, counted from the left
        for (uint j = n - 1; j > k; j--) a = c->lc[a];
        if (k) a = c->rc[a];
        uint from = value_type(c, a), to;
        if (from == TY_VOID) { fail(c, a, E_OPERANDS); return; }
        uint d = open ? NONE : params_next(c, &q);
        if (d == NONE && !open) {
            if (!q.variadic) { fail(c, c->lo[a], E_MANY_ARGS); return; }
            open = true;
        }
        if (d != NONE) to = c->dcl_type[d];
        else to = from == TY_FLOAT ? TY_DOUBLE : promote(from);
        convert(c, a, to, c->lo[a]);
    }
    if (!open && params_next(c, &q) != NONE) fail(c, c->match[t], E_FEW_ARGS);
}

// ---- _Generic ----------------------------------------------------------------

// Qualifiers of t's value: those of the value itself are gone, and arrays become pointers.
static uint value_qual(constant Ctx *c, uint t) {
    uint k = rec_kind(c, c->ty[t]), q = c->qual[t];
    return k == R_ARRAY || k == R_FUNC ? q << Q_LEVEL : q & ~Q_CV;
}

// Are two types compatible? Parameters still to be compared wait on a stack.
static bool same_type(constant Ctx *c, uint a, uint qa, uint b, uint qb) {
    uint wait[16][4], n = 0;
    for (;;) {
        if (qa != qb) return false;
        while (a != b) {
            if (a / PTR != b / PTR) return false;
            a = TY_ID(a);
            b = TY_ID(b);
            uint k = rec_kind(c, a);
            if ((k != R_ARRAY && k != R_FUNC) || rec_kind(c, b) != k) return false;
            a -= TY_REC;
            b -= TY_REC;
            if (k == R_ARRAY && c->ty_n[a] != c->ty_n[b] && c->ty_n[a] != UNKNOWN && c->ty_n[b] != UNKNOWN) return false;
            if (k == R_FUNC) {
                Params p = params_begin(c, a), q = params_begin(c, b);
                while (!p.unprototyped && !q.unprototyped) {
                    uint x = params_next(c, &p), y = params_next(c, &q);
                    if ((x == NONE) != (y == NONE) || p.variadic != q.variadic) return false;
                    if (x == NONE) break;
                    if (n == 16) return false;
                    wait[n][0] = c->dcl_type[x];
                    wait[n][1] = c->dcl_qual[x] & ~Q_CV;
                    wait[n][2] = c->dcl_type[y];
                    wait[n++][3] = c->dcl_qual[y] & ~Q_CV;
                }
            }
            a = c->ty_child[a];
            b = c->ty_child[b];
        }
        if (!n--) return true;
        a = wait[n][0];
        qa = wait[n][1];
        b = wait[n][2];
        qb = wait[n][3];
    }
}

// The ',' or ')' after the part of a _Generic that starts at p.
static uint part_end(constant Ctx *c, uint p) {
    for (;; p++) {
        uint k = c->kind[p];
        if (k == ',' || k == ';' || is_close(k) || k == T_EOF) return p;
        if (is_open(k)) p = c->match[p];
    }
}

// Chooses an expression of the _Generic whose '(' is t, which then is no more than a pair of
// parentheses around that. Everything in it is typed already.
static bool choose(constant Ctx *c, uint t) {
    uint close = c->match[t], p = part_end(c, t + 1), root = c->eroot[p], other = NONE, pick = NONE;
    if (root == NONE || p == close) { fail(c, p, E_EXPR); return false; }
    uint from = c->ty[root], k = rec_kind(c, from), q = value_qual(c, root);
    if (from == TY_NONE) return false;
    if (k == R_ARRAY) from = c->ty_child[from - TY_REC] + PTR;
    else if (k == R_FUNC) from += PTR;
    while (p != close) {
        uint at = p + 1, d = c->kind[at] == K_DEFAULT ? NONE : c->dcl_type[c->t2x[c->ds_end[c->t2x[at]]]];
        uint row = d == NONE ? NONE : c->t2x[c->ds_end[c->t2x[at]]], colon = d == NONE ? at + 1 : c->dcl_end[row];
        p = part_end(c, colon + 1);
        uint value = c->eroot[p];
        if (value == NONE || (p != close && c->kind[p] != ',')) { fail(c, p, E_EXPR); return false; }
        if (d == NONE) {
            if (other != NONE) { fail(c, at, E_UNEXPECTED); return false; }
            other = value;
        } else if (same_type(c, from, q, d, c->dcl_qual[row])) {
            if (pick != NONE) { fail(c, c->lo[root], E_GENERIC_TWICE); return false; }
            pick = value;
        }
    }
    if (pick == NONE) pick = other;
    if (pick == NONE) { fail(c, c->lo[root], E_GENERIC); return false; }
    for (uint i = t + 1; i < close; i++) { // names in the other parts need no definition
        if (i == c->lo[pick]) i = c->hi[pick];
        else c->use[i] = NONE;
    }
    c->role[t] = N_GROUP;
    c->rc[t] = pick;
    c->parent[pick] = t;
    return true;
}

// Types one node whose children are already typed.
static void type_node(constant Ctx *c, uint t) {
    if (c->role[t] == N_GENERIC && !choose(c, t)) return;
    uint r = c->role[t], k = c->kind[t], l = c->lc[t], x = c->rc[t];
    // Every operand must exist. Earlier passes should have made sure of that.
    bool left = is_infix(r) || is_postfix(r), right = is_infix(r) || is_prefix(r) || r == N_GROUP || r == N_INDEX;
    if ((left && l == NONE) || (right && x == NONE) || (r == N_COND && (c->role[x] != N_COLON || c->lc[x] == NONE || c->rc[x] == NONE))) { fail(c, t, E_EXPR); return; }
    // Stay silent about operands that already have an error.
    if (l != NONE && c->ty[l] == TY_NONE && c->role[l] != N_ARG && c->role[l] != N_COLON) return;
    if (x != NONE && c->ty[x] == TY_NONE && c->role[x] != N_ARG && c->role[x] != N_COLON) return;
    uint a = l == NONE ? TY_NONE : value_type(c, l), b = x == NONE ? TY_NONE : value_type(c, x);
    switch (r) {
        case N_NUM: {
            if (k == K_NULLPTR) {
                c->ty[t] = PTR + TY_VOID;
                c->qual[t] = Q_NULLPTR;
                set_const(c, t, 0);
                return;
            }
            c->ty[t] = c->num_ty[t];
            set_const(c, t, c->num_val[t]);
            return;
        }
        case N_CHR: {
            uint ty;
            ulong v = character(c, t, &ty);
            c->ty[t] = ty;
            set_const(c, t, v);
            return;
        }
        case N_ID: {
            if (k == K_VA) { c->ty[t] = PTR + TY_CHAR; return; }
            uint d = c->use[t];
            if (d == NONE) return;
            if (c->dcl_kind[d] == D_ENUMC) {
                c->ty[t] = c->dcl_type[d];
                set_const(c, t, constant_of(c, d));
                return;
            }
            uint ty = c->dcl_type[d];
            c->qual[t] = c->dcl_qual[d];
            if (c->dcl_def[d] != NONE && rec_kind(c, ty) == R_ARRAY && size_of(c, ty) == UNKNOWN) ty = c->dcl_type[c->dcl_def[d]];
            c->ty[t] = ty;
            c->ld[t] = is_scalar(ty);
            if (c->dcl_kind[d] == D_FUNC || has_storage(c, d)) set_place(c, t, d, 0);
            if (is_named_constant(c, d)) set_const(c, t, constant_of(c, d));
            return;
        }
        case N_STR: {
            Chars s = chars_begin(c, t);
            uint n = 1, ch;
            while (chars_next(c, &s, &ch)) n++;
            c->ty_kind[t] = R_ARRAY;
            c->ty_child[t] = s.size == 4 ? TY_UINT : s.size == 2 ? TY_USHORT : s.utf8 && c->link[L_STD] == STD_C23 ? TY_UCHAR : TY_CHAR;
            c->ty_n[t] = n;
            c->ty[t] = TY_REC + t;
            set_place(c, t, SYM_STR | t, 0);
            return;
        }
        case N_LITERAL: {
            uint row = c->t2x[c->ds_end[c->t2x[t + 1]]], ty = c->dcl_type[row];
            c->qual[t] = c->dcl_qual[row];
            c->ty[t] = ty;
            c->ld[t] = is_scalar(ty);
            if (size_of(c, ty) == UNKNOWN) fail(c, t + 1, E_INCOMPLETE);
            return;
        }
        case N_GROUP:
            c->ty[t] = c->ty[x];
            c->qual[t] = c->qual[x];
            c->cst[t] = c->cst[x];
            c->cval[t] = c->cval[x];
            c->csym[t] = c->csym[x];
            return;
        case N_CAST: {
            uint row = c->t2x[c->ds_end[c->t2x[t + 1]]], to = c->dcl_type[row];
            c->qual[t] = c->dcl_qual[row] & ~Q_CV;
            bool ok = to == TY_VOID || (is_scalar(b) && is_scalar(to) && !(is_float(b) && IS_PTR(to)) && !(IS_PTR(b) && is_float(to)));
            if (!ok) { fail(c, t, E_CONVERT); return; }
            c->ty[t] = to;
            c->conv[x] = to;
            if (is_num(c, x) && to != TY_VOID) {
                set_const(c, t, const_convert(c->cval[x], b, to));
                c->cval[x] = c->cval[t]; // literals are loaded already converted
            } else if (c->cst[x] == C_ADDR && !is_float(to) && to != TY_VOID && size_of(c, to) == 8) set_addr(c, t, C_ADDR, c->csym[x], c->cval[x]);
            return;
        }
        case N_SIZEOF_TYPE: case N_SIZEOF: {
            uint of = r == N_SIZEOF ? c->ty[x] : c->dcl_type[c->t2x[c->ds_end[c->t2x[t + 2]]]], n = size_of(c, of);
            if (n == UNKNOWN) { fail(c, t, E_OPERANDS); return; }
            c->ty[t] = TY_ULLONG;
            set_const(c, t, k == K_ALIGNOF ? align_of(c, of, false) : n);
            return;
        }
        case N_NEG: case N_PLUS: case N_NOT:
            if (!is_arith(b) || (r == N_NOT && !is_int(b))) break;
            c->ty[t] = promote(b);
            convert(c, x, c->ty[t], t);
            if (is_num(c, x) && is_float(b)) set_const(c, t, r == N_NEG ? c->cval[x] ^ (b == TY_FLOAT ? 1UL << 31 : 1UL << 63) : c->cval[x]);
            if (is_num(c, x) && is_int(b)) set_const(c, t, r == N_NEG ? -c->cval[x] : r == N_NOT ? ~c->cval[x] : c->cval[x]);
            return;
        case N_LNOT:
            if (!is_scalar(b)) break;
            c->ty[t] = TY_INT;
            if (is_num(c, x) && is_arith(b)) set_const(c, t, !const_convert(c->cval[x], b, TY_BOOL));
            return;
        case N_DEREF:
            if (!IS_PTR(b) || b == PTR + TY_VOID) break;
            c->ty[t] = b - PTR;
            c->qual[t] = value_qual(c, x) >> Q_LEVEL;
            c->ld[t] = is_scalar(b - PTR);
            if (known_addr(c, x)) set_place(c, t, sym_of(c, x), c->cval[x]);
            return;
        case N_ADDR:
            if (bits_of(c, x) || !take_address(c, x)) { fail(c, t, E_LVALUE); return; }
            c->ty[t] = c->ty[x] + PTR;
            c->qual[t] = c->qual[x] << Q_LEVEL;
            uint s = strip_groups(c, x), d = c->role[s] == N_ID ? c->use[s] : NONE;
            if (c->cst[x] >= C_ADDR) set_addr(c, t, C_ADDR, c->csym[x], c->cval[x]);
            else if (d != NONE && is_named_constant(c, d) && has_storage(c, d)) set_addr(c, t, C_ADDR, d, 0);
            return;
        case N_PREINC: case N_PREDEC: case N_POSTINC: case N_POSTDEC: {
            uint o = x == NONE ? l : x, ty = bits_of(c, o) ? c->ty[o] : value_type(c, o);
            if (!is_scalar(ty) || ty == PTR + TY_VOID) break;
            if (!take_address(c, o) || rec_kind(c, c->ty[o])) { fail(c, t, E_LVALUE); return; }
            if (c->qual[o] & 1) { fail(c, t, E_READ_ONLY); return; }
            c->ty[t] = ty;
            c->qual[t] = c->qual[o] & ~Q_CV;
            return;
        }
        case N_DOT: case N_ARROW: {
            uint ty = r == N_DOT ? c->ty[l] : IS_PTR(a) ? a - PTR : TY_NONE;
            if (!is_struct(c, ty)) break;
            if (size_of(c, ty) == UNKNOWN) { fail(c, t, E_INCOMPLETE); return; }
            uint d = find_member(c, ty - TY_REC, t + 1);
            if (d == NONE) { fail(c, t + 1, E_MEMBER); return; }
            c->use[t + 1] = d;
            c->ty[t] = c->dcl_type[d];
            c->qual[t] = c->dcl_qual[d] | ((r == N_DOT ? c->qual[l] : value_qual(c, l) >> Q_LEVEL) & Q_CV);
            c->ld[t] = is_scalar(c->ty[t]);
            if (r == N_DOT ? c->cst[l] == C_PLACE : known_addr(c, l)) set_place(c, t, r == N_DOT ? c->csym[l] : sym_of(c, l), c->cval[l] + c->dcl_off[d]);
            return;
        }
        case N_CALL:
            type_call(c, t);
            c->qual[t] = value_qual(c, l) >> 2 * Q_LEVEL & ~Q_CV;
            return;
        case N_INDEX: {
            uint base = IS_PTR(a) ? a : b, index = IS_PTR(a) ? b : a;
            if (!IS_PTR(base) || !is_int(index) || base == PTR + TY_VOID) break;
            convert(c, IS_PTR(a) ? x : l, is_unsigned(index) && basic_size(index) == 8 ? TY_ULLONG : TY_LLONG, t);
            if (size_of(c, base - PTR) == UNKNOWN) break;
            c->ty[t] = base - PTR;
            c->qual[t] = value_qual(c, IS_PTR(a) ? l : x) >> Q_LEVEL;
            c->ld[t] = is_scalar(base - PTR);
            uint at = IS_PTR(a) ? l : x, by = IS_PTR(a) ? x : l;
            if (known_addr(c, at) && is_num(c, by)) set_place(c, t, sym_of(c, at), c->cval[at] + c->cval[by] * size_of(c, base - PTR));
            return;
        }
        case N_BINARY: {
            bool compare = k == '<' || k == '>' || k == T_LE || k == T_GE || k == T_EQ || k == T_NE;
            if (IS_PTR(a) || IS_PTR(b)) {
                if (compare) {
                    if (IS_PTR(a) && IS_PTR(b)) {}
                    else if (IS_PTR(a) ? null_constant(c, x) : null_constant(c, l)) convert(c, IS_PTR(a) ? x : l, IS_PTR(a) ? a : b, t);
                    else break;
                    c->ty[t] = TY_INT;
                    return;
                }
                if (k == '-' && IS_PTR(a) && IS_PTR(b)) {
                    if (a != b || size_of(c, a - PTR) == UNKNOWN) break;
                    c->ty[t] = TY_LLONG;
                    return;
                }
                uint p = IS_PTR(a) ? a : b, other = IS_PTR(a) ? b : a;
                if (!is_int(other) || (k != '+' && (k != '-' || !IS_PTR(a))) || size_of(c, p - PTR) == UNKNOWN) break;
                convert(c, IS_PTR(a) ? x : l, is_unsigned(other) && basic_size(other) == 8 ? TY_ULLONG : TY_LLONG, t);
                c->ty[t] = p;
                c->qual[t] = value_qual(c, IS_PTR(a) ? l : x);
                uint at = IS_PTR(a) ? l : x, by = IS_PTR(a) ? x : l;
                if (known_addr(c, at) && is_num(c, by)) {
                    ulong step = c->cval[by] * size_of(c, p - PTR);
                    set_addr(c, t, C_ADDR, sym_of(c, at), c->cval[at] + (k == '-' ? -step : step));
                }
                return;
            }
            if (!is_arith(a) || !is_arith(b)) break;
            bool ints = is_int(a) && is_int(b), whole = k == '%' || k == '&' || k == '|' || k == '^' || k == T_SHL || k == T_SHR;
            if (whole && !ints) break;
            uint ty = k == T_SHL || k == T_SHR ? promote(a) : common_type(a, b);
            convert(c, l, ty, t);
            convert(c, x, k == T_SHL || k == T_SHR ? promote(b) : ty, t);
            c->ty[t] = compare ? TY_INT : ty;
            ulong v;
            if (is_num(c, l) && is_num(c, x) && (ints ? fold(k, ty, c->cval[l], c->cval[x], &v) : fold_real(k, ty, c->cval[l], c->cval[x], &v))) set_const(c, t, v);
            return;
        }
        case N_ASSIGN: case N_OPASSIGN: {
            if (!take_address(c, l) || rec_kind(c, c->ty[l]) == R_ARRAY || rec_kind(c, c->ty[l]) == R_FUNC) { fail(c, t, E_LVALUE); return; }
            if (c->qual[l] & 1) { fail(c, t, E_READ_ONLY); return; }
            a = c->ty[l];
            c->ty[t] = a;
            c->qual[t] = c->qual[l] & ~Q_CV;
            if (r == N_ASSIGN) { convert(c, x, a, t); return; }
            uint op = base_operator(k);
            if (IS_PTR(a)) {
                if ((op != '+' && op != '-') || !is_int(b) || size_of(c, a - PTR) == UNKNOWN) break;
                convert(c, x, is_unsigned(b) && basic_size(b) == 8 ? TY_ULLONG : TY_LLONG, t);
                return;
            }
            bool whole = op == '%' || op == '&' || op == '|' || op == '^' || op == T_SHL || op == T_SHR;
            if (!is_arith(a) || !is_arith(b) || (whole && !(is_int(a) && is_int(b)))) break;
            convert(c, x, op == T_SHL || op == T_SHR ? promote(b) : common_type(field_type(a, bits_of(c, l)), b), t);
            return;
        }
        case N_LAND: case N_LOR:
            if (!is_scalar(a) || !is_scalar(b)) break;
            c->ty[t] = TY_INT;
            if (is_num(c, l)) {
                bool first = const_convert(c->cval[l], a, TY_BOOL);
                if (first == (r == N_LOR)) set_const(c, t, first);
                else if (is_num(c, x)) set_const(c, t, const_convert(c->cval[x], b, TY_BOOL));
            }
            return;
        case N_COLON: return; // typed by its `?`
        case N_COND: {
            uint y = c->lc[x], z = c->rc[x], p = value_type(c, y), q = value_type(c, z), ty;
            if (!is_scalar(a)) break;
            if (is_arith(p) && is_arith(q)) ty = common_type(p, q);
            else if (IS_PTR(p) && IS_PTR(q)) ty = p == PTR + TY_VOID || q == PTR + TY_VOID ? (null_constant(c, y) ? q : null_constant(c, z) ? p : PTR + TY_VOID) : p;
            else if (IS_PTR(p) && null_constant(c, z)) ty = p;
            else if (IS_PTR(q) && null_constant(c, y)) ty = q;
            else if (p == q) ty = p;
            else break;
            c->ty[t] = c->ty[x] = ty;
            // The result points to something as qualified as either side does, except for a null pointer.
            uint qy = value_qual(c, y), qz = value_qual(c, z), cv = Q_CV << Q_LEVEL;
            if (IS_PTR(ty)) c->qual[t] = !IS_PTR(p) || null_constant(c, y) ? qz : !IS_PTR(q) || null_constant(c, z) ? qy : ty == p ? qy | (qz & cv) : (qy | qz) & cv;
            convert(c, y, ty, t);
            convert(c, z, ty, t);
            if (is_num(c, l) && is_arith(ty)) {
                uint pick = const_convert(c->cval[l], a, TY_BOOL) ? y : z;
                if (is_num(c, pick)) set_const(c, t, c->cval[pick]);
            }
            return;
        }
        case N_COMMA: c->ty[t] = b; c->qual[t] = value_qual(c, x); return;
        case N_ARG: return;
        default: fail(c, t, E_UNSUPPORTED); return;
    }
    fail(c, t, E_OPERANDS);
}

// Types a whole expression in evaluation order. Type names and the braces of
// compound literals hold expressions of their own, which other work-items type.
static void type_expr(constant Ctx *c, uint root) {
    for (uint p = c->lo[root]; p <= c->hi[root]; p++) {
        if (c->isdecl[p] && c->enc[p] != NONE && c->pk[c->enc[p]] == P_GENERIC) p = c->dcl_end[c->t2x[c->ds_end[c->t2x[p]]]]; // a type, up to its ':'
        if (c->kind[p] == '{' || (c->kind[p] == '(' && c->pk[p] == P_TYPE)) p = c->match[p];
        uint n = innermost(c, p);
        while (n != NONE && c->hi[n] == p) {
            type_node(c, n);
            if (n == root) break;
            n = c->parent[n];
        }
    }
}
