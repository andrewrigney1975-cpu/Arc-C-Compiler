// Expression trees and types. Every operator or operand token is a node.
#include "program.h"
#include "typing.h"

// ---- Roles -------------------------------------------------------------------

// True if the '[' or '.' at t starts or continues a designator like `[2].x`.
static bool designator(const Ctx *c, uint t) {
    while (t) {
        uint p = t - 1, k = c->kind[p];
        if (k == '{' || k == ',') return c->enc[t] != NONE && c->bk[c->enc[t]] == B_INIT;
        if (k == ']') t = c->match[p];
        else if (k == T_ID && p && c->kind[p - 1] == '.') t = p - 1;
        else return false;
    }
    return false;
}

// True if token t ends an operand, so an operator after it is infix or postfix.
static bool ends_operand(const Ctx *c, uint t) {
    while (c->kind[t] == T_INC || c->kind[t] == T_DEC) { // postfix only if an operand precedes
        if (t == 0) return false;
        t--;
    }
    if (c->isdecl[t]) return false;
    uint k = c->kind[t];
    if (k == T_ID) return !c->lab[t] && !(t && c->kind[t - 1] == '.' && designator(c, t - 1));
    if (k == ']') return !designator(c, c->match[t]);
    if (k == T_NUM || k == T_STR || k == T_CHR) return true;
    uint m = c->match[t];
    if (k == ')') {
        if (c->pk[m] == P_CTRL) return false;
        return c->pk[m] != P_TYPE || (m && c->kind[m - 1] == K_SIZEOF);
    }
    return k == '}' && c->bk[m] == B_INIT && c->kind[m - 1] == ')';
}

// Position class of a token within its innermost bracket.
static bool in_expression(const Ctx *c, uint t) {
    uint e = c->enc[t];
    if (c->isdecl[t]) return false;
    if (e == NONE) return true;
    if (c->kind[e] == '(') return c->pk[e] != P_PARAMS && c->pk[e] != P_TYPE;
    return true;
}

static uint role_of(const Ctx *c, uint t) {
    uint k = c->kind[t], p = t ? c->kind[t - 1] : T_EOF, e = c->enc[t];
    if (!in_expression(c, t)) return k == ',' || k == ';' ? N_SEP : N_NONE;
    bool after = t && ends_operand(c, t - 1);
    switch (k) {
        case T_ID:
            if (c->lab[t]) return N_NONE;
            return p == '.' || p == T_ARROW ? N_NONE : N_ID;
        case T_NUM: return N_NUM;
        case T_CHR: return N_CHR;
        case T_STR: return p == T_STR ? N_NONE : N_STR; // the first string owns the rest
        case K_SIZEOF: {
            bool type = c->kind[t + 1] == '(' && c->pk[t + 1] == P_TYPE && c->kind[c->match[t + 1] + 1] != '{';
            return type ? N_SIZEOF_TYPE : N_SIZEOF;
        }
        case '(':
            if (c->pk[t] == P_CTRL) return N_SEP;
            if (c->pk[t] == P_TYPE) return c->kind[c->match[t] + 1] == '{' ? N_LITERAL : p == K_SIZEOF ? N_NONE : N_CAST;
            return after ? N_CALL : N_GROUP;
        case '[': return after ? N_INDEX : N_SEP;
        case '.': return after ? N_DOT : N_SEP;
        case T_ARROW: return N_ARROW;
        case T_INC: return after ? N_POSTINC : N_PREINC;
        case T_DEC: return after ? N_POSTDEC : N_PREDEC;
        case '-': return after ? N_BINARY : N_NEG;
        case '+': return after ? N_BINARY : N_PLUS;
        case '*': return after ? N_BINARY : N_DEREF;
        case '&': return after ? N_BINARY : N_ADDR;
        case '~': return N_NOT;
        case '!': return N_LNOT;
        case '/': case '%': case T_SHL: case T_SHR: case '<': case '>': case T_LE: case T_GE: case T_EQ: case T_NE:
        case '^': case '|': return N_BINARY;
        case T_ANDAND: return N_LAND;
        case T_OROR: return N_LOR;
        case '?': return N_COND;
        case ':': return c->lab[t] || (e != NONE && c->bk[e] == B_STRUCT) ? N_SEP : N_COLON;
        case '=':
            if (e != NONE && (c->bk[e] == B_ENUM || (c->bk[e] == B_INIT && !after))) return N_SEP;
            return t && c->isdecl[t - 1] ? N_SEP : N_ASSIGN;
        case ',': // refined by ternary depth in ex_keys
            if (e != NONE && c->kind[e] == '(') return N_COMMA;
            if (e != NONE && c->kind[e] == '[') return N_COMMA;
            return e != NONE && c->bk[e] != B_INIT && c->bk[e] != B_ENUM ? N_COMMA : N_SEP;
        case T_SHL_EQ: case T_SHR_EQ: return N_OPASSIGN;
    }
    if (k & 0x80) return N_OPASSIGN; // the remaining X= operators
    if (k == '{' || k == '}') {
        uint b = c->bk[k == '{' ? t : c->match[t]];
        return b == B_BLOCK || b == B_FUNC ? N_SEP : N_NONE;
    }
    if (is_close(k)) return k == ')' && c->pk[c->match[t]] == P_CTRL ? N_SEP : N_NONE;
    return N_SEP; // braces, semicolons, and statement keywords
}

PASS(ex_roles, S_TOK) {
    uint r = c->kind[i] == T_EOF ? N_SEP : role_of(c, i);
    c->role[i] = r;
    c->t0[i] = r == N_COND ? 1 : r == N_COLON ? NONE : 0;
    c->parent[i] = c->lc[i] = c->rc[i] = c->eroot[i] = NONE;
    c->ty[i] = TY_NONE;
    c->conv[i] = TY_NONE;
    c->ld[i] = 0;
    c->cst[i] = C_NONE;
    c->ini_ty[i] = NONE;
}

PASS(ex_keys, S_TOK) {
    uint r = c->role[i], k = c->kind[i], e = c->enc[i], p = 0;
    // `?` and `:` both sit outside the part between them, like brackets.
    uint tern = c->tern[i] - (r == N_COLON), base = is_close(k) ? c->match[i] : e;
    int nest = (int)(tern - (base == NONE ? 0 : c->tern[base]));
    if (r == N_COLON && nest < 0) fail(c, i, E_UNEXPECTED);
    if (nest > 0 && (is_close(k) || r == N_SEP)) fail(c, i, E_COLON);
    if (r == N_COMMA && nest == 0) {
        if (e != NONE && c->role[e] == N_CALL) r = N_ARG;
        else if (c->t3[i + 1]) r = N_SEP; // the next token starts a declarator
        c->role[i] = r;
    }
    switch (r) {
        case N_SEP: p = 0; break;
        case N_COMMA: case N_ARG: p = 1; break;
        case N_ASSIGN: case N_OPASSIGN: p = 2; break;
        case N_COND: case N_COLON: p = 3; break;
        case N_LOR: p = 4; break;
        case N_LAND: p = 5; break;
        case N_BINARY:
            switch (k) {
                case '|': p = 6; break;
                case '^': p = 7; break;
                case '&': p = 8; break;
                case T_EQ: case T_NE: p = 9; break;
                case T_SHL: case T_SHR: p = 11; break;
                case '+': case '-': p = 12; break;
                case '*': case '/': case '%': p = 13; break;
                default: p = 10;
            }
            break;
        case N_NONE: p = 31; break;
        default: p = is_prefix(r) ? 14 : is_postfix(r) ? 15 : 30;
    }
    c->key[i] = (c->depth[i] + (is_close(k) ? c->tern[c->match[i]] : tern)) * 32 + p;

    // Neighbouring tokens must fit together.
    if (r == N_NONE || !i) return;
    bool after = ends_operand(c, i - 1);
    uint q = c->role[i - 1];
    bool hungry = is_infix(q) || is_prefix(q); // needs an operand next
    if (c->kind[i - 1] == ')' && c->pk[c->match[i - 1]] == P_TYPE && c->role[c->match[i - 1]] == N_CAST) hungry = true;
    if (r == N_ID || r == N_NUM || r == N_CHR || r == N_STR || r == N_GROUP || r == N_LITERAL || r == N_SIZEOF_TYPE || is_prefix(r)) {
        if (after) fail(c, i, c->enc[i] != NONE && c->kind[c->enc[i]] == '{' ? E_SEMI : E_UNEXPECTED);
    } else if (is_infix(r) || r == N_ARROW) {
        if (!after) fail(c, i, E_EXPR);
    } else if (r == N_SEP && (hungry || (q == N_SEP && c->kind[i - 1] == '='))) fail(c, i, E_EXPR);
}
PASS(ex_closers, S_TOK) {
    if (!is_close(c->kind[i]) || !i) return;
    uint q = c->role[i - 1], m = c->match[i], r = c->role[m];
    if (is_infix(q) || is_prefix(q)) fail(c, i, E_EXPR);
    else if (m == i - 1 && (r == N_GROUP || r == N_INDEX || (c->pk[m] == P_CTRL))) fail(c, i, E_EXPR);
}

// ---- Tree --------------------------------------------------------------------

PASS(ex_tree, S_TOK) {
    uint r = c->role[i];
    c->t1[i] = 0;
    c->t2[i] = i;
    if (r <= N_SEP) return;
    Mins m = token_mins(c, c->key);
    uint key = c->key[i], prec = key & 31;
    bool right_assoc = prec == 2 || prec == 3 || prec == 14;
    uint L = smaller_left(&m, i, key + right_assoc), R = smaller_right(&m, i, key + !right_assoc);
    uint kl = L == NONE ? 0 : c->key[L], kr = R == NONE || is_close(c->kind[R]) ? 0 : c->key[R];
    c->lo[i] = is_atom(r) || is_prefix(r) ? i : L + 1; // NONE + 1 == 0
    if (is_infix(r) || is_prefix(r)) c->hi[i] = (R == NONE ? COUNT(c->st, S_TOK) : R) - 1;
    else if (r == N_DOT || r == N_ARROW) c->hi[i] = i + 1;
    else if (r == N_POSTINC || r == N_POSTDEC || r == N_ID || r == N_NUM || r == N_CHR) c->hi[i] = i;
    else if (r == N_STR) { uint e = i; while (c->kind[e + 1] == T_STR) e++; c->hi[i] = e; }
    else if (r == N_SIZEOF_TYPE) c->hi[i] = c->match[i + 1];
    else if (r == N_LITERAL) c->hi[i] = c->match[c->match[i] + 1];
    else c->hi[i] = c->match[i];
    // The parent is the tighter neighbour. Ties go by associativity.
    uint P = L == NONE ? (kr ? R : NONE) : R == NONE ? L : kl > kr ? L : kr > kl ? R
           : (kl & 31) == 2 || (kl & 31) == 3 || (kl & 31) == 14 ? R : L;
    if (P != NONE && c->role[P] <= N_SEP) P = NONE; // a separator or a declaration's bracket
    if (P != NONE && is_atom(c->role[P]) && c->role[P] != N_GROUP) P = NONE;
    c->parent[i] = P;
    if (P == NONE) {
        c->t1[i] = 1;
        if (c->hi[i] + 1 < COUNT(c->st, S_TOK)) c->eroot[c->hi[i] + 1] = i;
    } else if (i < P) c->lc[P] = i;
    else c->rc[P] = i;
}

// ---- Constants ---------------------------------------------------------------

static ulong number(const Ctx *c, uint t, uint *type, uint *err) {
    global const uchar *s = c->src;
    uint i = c->pos[t], end = i + c->len[t], base = 10;
    *err = 0;
    if (s[i] == '0') {
        base = 8;
        if (c->len[t] > 1 && (s[i + 1] | 32) == 'x') { base = 16; i += 2; }
    }
    uint digits = 0;
    bool big = false;
    ulong v = 0;
    for (; i < end; i++, digits++) {
        uchar ch = s[i], low = ch | 32;
        uint d = ch >= '0' && ch <= '9' ? ch - '0' : low >= 'a' && low <= 'f' ? low - 'a' + 10 : 99;
        if (d >= base) break;
        if (v > (ULONG_MAX - d) / base) big = true;
        v = v * base + d;
    }
    bool u = false;
    uint l = 0;
    while (i < end) {
        if (!u && (s[i] | 32) == 'u') { u = true; i++; }
        else if (!l && (s[i] | 32) == 'l') { l = i + 1 < end && s[i + 1] == s[i] ? 2 : 1; i += l; }
        else { *err = E_CONST; return 0; }
    }
    if (digits == 0) *err = E_CONST;
    else if (big) *err = E_RANGE;
    // The first type in C99's list that can hold the value. long is 32 bits.
    uint ty = l == 2 ? TY_LLONG : l ? TY_LONG : TY_INT;
    if (u) ty++;
    for (;; ty++) {
        if ((ty & 1) ? (!u && base == 10) : u) continue;
        ulong most = ty <= TY_ULONG ? ((ty & 1) ? 0xffffffffUL : 0x7fffffffUL) : ((ty & 1) ? ULONG_MAX : LONG_MAX);
        if (v <= most || ty >= TY_ULLONG) break;
    }
    if (ty > TY_ULLONG) { *err = E_RANGE; ty = TY_ULLONG; }
    *type = ty;
    return v;
}

static ulong character(const Ctx *c, uint t, uint *type) {
    uint i = c->pos[t], end = i + c->len[t] - 1;
    bool wide = c->src[i] == 'L';
    i += wide + 1;
    uint v = 0, n = 0;
    for (; i < end; n++) v = v << 8 | (escaped(c->src, &i, end) & (wide ? 0xffff : 0xff));
    if (n == 0) fail(c, t, E_CONST);
    *type = wide ? TY_USHORT : TY_INT;
    return wide ? v & 0xffff : n == 1 ? (ulong)(long)(char)v : (ulong)(long)(int)v;
}

// Wraps a 64-bit value to an integer type, keeping it sign- or zero-extended.
static ulong wrap(ulong v, uint t) {
    switch (t) {
        case TY_BOOL: return v != 0;
        case TY_CHAR: return (ulong)(long)(char)v;
        case TY_UCHAR: return (uchar)v;
        case TY_SHORT: return (ulong)(long)(short)v;
        case TY_USHORT: return (ushort)v;
        case TY_INT: case TY_LONG: return (ulong)(long)(int)v;
        case TY_UINT: case TY_ULONG: return (uint)v;
    }
    return v;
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
static uint find_member(const Ctx *c, uint rec, uint t) {
    if (c->kind[rec] != '{') return NONE;
    for (uint d = next_member(c, rec, first_dcl(c, rec)); d != NONE; d = next_member(c, rec, d + 1))
        if (c->dcl_name[d] != NONE && c->val[c->dcl_name[d]] == c->val[t]) return d;
    return NONE;
}

// ---- Typing ------------------------------------------------------------------

// Marks that `t` must produce an address. Returns false if it has none.
static bool take_address(const Ctx *c, uint t) {
    t = strip_groups(c, t);
    uint r = c->role[t];
    if (r == N_ID || r == N_DEREF || r == N_INDEX || r == N_ARROW || r == N_STR || r == N_LITERAL) { c->ld[t] = 0; return true; }
    if (r == N_DOT) { c->ld[t] = 0; return true; }
    return false;
}

static bool null_constant(const Ctx *c, uint t) { return is_num(c, t) && c->cval[t] == 0 && is_int(c->ty[t]); }

// Requests that t's value be converted to `to`.
static void convert(const Ctx *c, uint t, uint to, uint at) {
    uint from = value_type(c, t);
    if (to == TY_NONE || from == TY_NONE) return;
    bool ok = to == TY_VOID || (is_arith(from) && is_arith(to)) || (IS_PTR(from) && IS_PTR(to)) || (IS_PTR(from) && to == TY_BOOL) ||
              (is_int(from) && IS_PTR(to) && null_constant(c, t)) || (is_struct(c, from) && from == to);
    if (!ok) { fail(c, at, E_CONVERT); return; }
    c->conv[t] = to;
    if (is_num(c, t) && is_int(to)) c->cval[t] = wrap(c->cval[t], to);
}

static void set_addr(const Ctx *c, uint t, uint kind, uint sym, ulong at) {
    c->cst[t] = kind == C_ADDR && sym == NONE ? C_NUM : kind; // `&((T *)0)->x` is a number
    c->csym[t] = sym;
    c->cval[t] = at;
}
// Node t names the object of type ty at a known address.
static void set_place(const Ctx *c, uint t, uint sym, ulong at) {
    uint k = rec_kind(c, c->ty[t]);
    set_addr(c, t, k == R_ARRAY || k == R_FUNC ? C_ADDR : C_PLACE, sym, at);
}
inline bool known_addr(const Ctx *c, uint t) { return c->cst[t] == C_ADDR || is_num(c, t); }
inline uint sym_of(const Ctx *c, uint t) { return is_num(c, t) ? NONE : c->csym[t]; }

static void set_const(const Ctx *c, uint t, ulong v) {
    c->cst[t] = 1;
    c->cval[t] = is_int(c->ty[t]) ? wrap(v, c->ty[t]) : v;
}

static void type_call(const Ctx *c, uint t) {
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

// Types one node whose children are already typed.
static void type_node(const Ctx *c, uint t) {
    uint r = c->role[t], k = c->kind[t], l = c->lc[t], x = c->rc[t], err;
    // Stay silent about operands that already have an error.
    if (l != NONE && c->ty[l] == TY_NONE && c->role[l] != N_ARG && c->role[l] != N_COLON) return;
    if (x != NONE && c->ty[x] == TY_NONE && c->role[x] != N_ARG && c->role[x] != N_COLON) return;
    uint a = l == NONE ? TY_NONE : value_type(c, l), b = x == NONE ? TY_NONE : value_type(c, x);
    switch (r) {
        case N_NUM: {
            uint ty = TY_INT;
            ulong v = number(c, t, &ty, &err);
            if (err) { fail(c, t, err); return; }
            c->ty[t] = ty;
            set_const(c, t, v);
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
            uint d = c->use[t];
            if (d == NONE) return;
            if (c->dcl_kind[d] == D_ENUMC) {
                c->ty[t] = TY_INT;
                set_const(c, t, (ulong)(long)(int)c->dcl_off[d]);
                return;
            }
            uint ty = c->dcl_type[d];
            if (c->dcl_def[d] != NONE && rec_kind(c, ty) == R_ARRAY && size_of(c, ty) == UNKNOWN) ty = c->dcl_type[c->dcl_def[d]];
            c->ty[t] = ty;
            c->ld[t] = is_scalar(ty);
            if (c->dcl_kind[d] == D_FUNC || has_storage(c, d)) set_place(c, t, d, 0);
            return;
        }
        case N_STR: {
            Chars s = chars_begin(c, t);
            uint n = 1, ch;
            while (chars_next(c, &s, &ch)) n++;
            c->ty_kind[t] = R_ARRAY;
            c->ty_child[t] = s.wide ? TY_USHORT : TY_CHAR;
            c->ty_n[t] = n;
            c->ty[t] = TY_REC + t;
            set_place(c, t, SYM_STR | t, 0);
            return;
        }
        case N_LITERAL: {
            uint ty = c->dcl_type[c->t2x[c->ds_end[c->t2x[t + 1]]]];
            c->ty[t] = ty;
            c->ld[t] = is_scalar(ty);
            if (size_of(c, ty) == UNKNOWN) fail(c, t + 1, E_INCOMPLETE);
            return;
        }
        case N_GROUP:
            c->ty[t] = c->ty[x];
            c->cst[t] = c->cst[x];
            c->cval[t] = c->cval[x];
            c->csym[t] = c->csym[x];
            return;
        case N_CAST: {
            uint to = c->dcl_type[c->t2x[c->ds_end[c->t2x[t + 1]]]];
            bool ok = to == TY_VOID || (is_scalar(b) && is_scalar(to) && !(is_float(b) && IS_PTR(to)) && !(IS_PTR(b) && is_float(to)));
            if (!ok) { fail(c, t, E_CONVERT); return; }
            c->ty[t] = to;
            c->conv[x] = to;
            if (is_num(c, x) && !is_float(to) && !is_float(b) && to != TY_VOID) {
                set_const(c, t, c->cval[x]);
                c->cval[x] = c->cval[t]; // literals are loaded already converted
            } else if (c->cst[x] == C_ADDR && !is_float(to) && to != TY_VOID && size_of(c, to) == 8) set_addr(c, t, C_ADDR, c->csym[x], c->cval[x]);
            return;
        }
        case N_SIZEOF_TYPE: case N_SIZEOF: {
            uint of = r == N_SIZEOF ? c->ty[x] : c->dcl_type[c->t2x[c->ds_end[c->t2x[t + 2]]]], n = size_of(c, of);
            if (n == UNKNOWN) { fail(c, t, E_OPERANDS); return; }
            c->ty[t] = TY_ULLONG;
            set_const(c, t, n);
            return;
        }
        case N_NEG: case N_PLUS: case N_NOT:
            if (!is_arith(b) || (r == N_NOT && !is_int(b))) break;
            c->ty[t] = promote(b);
            convert(c, x, c->ty[t], t);
            if (is_num(c, x) && is_int(b)) set_const(c, t, r == N_NEG ? -c->cval[x] : r == N_NOT ? ~c->cval[x] : c->cval[x]);
            return;
        case N_LNOT:
            if (!is_scalar(b)) break;
            c->ty[t] = TY_INT;
            if (is_num(c, x) && is_int(b)) set_const(c, t, c->cval[x] == 0);
            return;
        case N_DEREF:
            if (!IS_PTR(b) || b == PTR + TY_VOID) break;
            c->ty[t] = b - PTR;
            c->ld[t] = is_scalar(b - PTR);
            if (known_addr(c, x)) set_place(c, t, sym_of(c, x), c->cval[x]);
            return;
        case N_ADDR:
            if (bits_of(c, x) || !take_address(c, x)) { fail(c, t, E_LVALUE); return; }
            c->ty[t] = c->ty[x] + PTR;
            if (c->cst[x] >= C_ADDR) set_addr(c, t, C_ADDR, c->csym[x], c->cval[x]);
            return;
        case N_PREINC: case N_PREDEC: case N_POSTINC: case N_POSTDEC: {
            uint o = x == NONE ? l : x, ty = bits_of(c, o) ? c->ty[o] : value_type(c, o);
            if (!is_scalar(ty) || ty == PTR + TY_VOID) break;
            if (!take_address(c, o) || rec_kind(c, c->ty[o])) { fail(c, t, E_LVALUE); return; }
            c->ty[t] = ty;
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
            c->ld[t] = is_scalar(c->ty[t]);
            if (r == N_DOT ? c->cst[l] == C_PLACE : known_addr(c, l)) set_place(c, t, r == N_DOT ? c->csym[l] : sym_of(c, l), c->cval[l] + c->dcl_off[d]);
            return;
        }
        case N_CALL: type_call(c, t); return;
        case N_INDEX: {
            uint base = IS_PTR(a) ? a : b, index = IS_PTR(a) ? b : a;
            if (!IS_PTR(base) || !is_int(index) || base == PTR + TY_VOID) break;
            convert(c, IS_PTR(a) ? x : l, is_unsigned(index) && basic_size(index) == 8 ? TY_ULLONG : TY_LLONG, t);
            if (size_of(c, base - PTR) == UNKNOWN) break;
            c->ty[t] = base - PTR;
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
            if (ints && is_num(c, l) && is_num(c, x) && fold(k, ty, c->cval[l], c->cval[x], &v)) set_const(c, t, v);
            return;
        }
        case N_ASSIGN: case N_OPASSIGN: {
            if (!take_address(c, l) || rec_kind(c, c->ty[l]) == R_ARRAY || rec_kind(c, c->ty[l]) == R_FUNC) { fail(c, t, E_LVALUE); return; }
            a = c->ty[l];
            c->ty[t] = a;
            if (r == N_ASSIGN) { convert(c, x, a, t); return; }
            uint op = base_operator(k);
            if (IS_PTR(a)) {
                if ((op != '+' && op != '-') || !is_int(b) || size_of(c, a - PTR) == UNKNOWN) break;
                convert(c, x, is_unsigned(b) && basic_size(b) == 8 ? TY_ULLONG : TY_LLONG, t);
                return;
            }
            bool whole = op == '%' || op == '&' || op == '|' || op == '^' || op == T_SHL || op == T_SHR;
            if (!is_arith(a) || !is_arith(b) || (whole && !(is_int(a) && is_int(b)))) break;
            convert(c, x, op == T_SHL || op == T_SHR ? promote(b) : common_type(a, b), t);
            return;
        }
        case N_LAND: case N_LOR:
            if (!is_scalar(a) || !is_scalar(b)) break;
            c->ty[t] = TY_INT;
            if (is_num(c, l) && is_int(a) && ((c->cval[l] != 0) == (r == N_LOR))) set_const(c, t, r == N_LOR);
            else if (is_num(c, l) && is_num(c, x) && is_int(a) && is_int(b)) set_const(c, t, c->cval[x] != 0);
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
            convert(c, y, ty, t);
            convert(c, z, ty, t);
            if (is_num(c, l) && is_int(a) && is_int(ty)) {
                uint pick = c->cval[l] ? y : z;
                if (is_num(c, pick)) set_const(c, t, c->cval[pick]);
            }
            return;
        }
        case N_COMMA: c->ty[t] = b; return;
        case N_ARG: return;
        default: fail(c, t, E_UNSUPPORTED); return;
    }
    fail(c, t, E_OPERANDS);
}

// Applies what the surrounding statement needs from a whole expression.
static void type_context(const Ctx *c, uint root) {
    uint before = c->lo[root] ? c->lo[root] - 1 : 0, k = c->kind[before], got = value_type(c, root);
    uint after = c->hi[root] + 1, want = c->ini_ty[root];
    if (want != NONE) {
        if (rec_kind(c, want) != R_ARRAY) { convert(c, root, want, before); return; }
        uint s = strip_groups(c, root);
        if (c->role[s] != N_STR || c->ty_child[c->ty[s] - TY_REC] != plain_char(c->ty_child[want - TY_REC])) fail(c, before + 1, E_INIT);
        else if (c->ty_n[s] > c->ty_n[want - TY_REC] + 1) fail(c, before + 1, E_EXCESS);
        return;
    }
    if (k == K_RETURN) {
        uint f = c->fn[before] - 1, ret = c->ty_child[c->dcl_type[c->fn_dcl[f]] - TY_REC];
        if (ret == TY_VOID && got != TY_VOID) fail(c, before, E_RETURN);
        else convert(c, root, ret, before);
    } else if (k == '(' && c->pk[before] == P_CTRL && c->kind[before - 1] != K_FOR) {
        if (c->kind[before - 1] == K_SWITCH) {
            if (!is_int(got)) fail(c, before + 1, E_OPERANDS);
            else convert(c, root, promote(got), before);
        } else if (!is_scalar(got)) fail(c, before + 1, E_OPERANDS);
    } else if (k == ';' && c->enc[before] != NONE && c->kind[c->enc[before]] == '(' && c->kind[after] == ';') {
        if (!is_scalar(got)) fail(c, before + 1, E_OPERANDS);
    }
}

// Lets `=` find the variable it initialises.
PASS(init_vars, S_DCL) {
    uint e = c->dcl_end[i];
    if (c->kind[e] == '=' && c->dcl_kind[i] != D_ENUMC) c->eroot[e] = i;
    if (c->dcl_kind[i] == D_FUNC && c->kind[e] == '{') c->fn_dcl[c->fn[e]] = i;
}

// Types a whole expression in evaluation order.
static void type_expr(const Ctx *c, uint root) {
    for (uint p = c->lo[root]; p <= c->hi[root]; p++) {
        uint n = innermost(c, p);
        while (n != NONE && c->hi[n] == p) {
            type_node(c, n);
            if (n == root) break;
            n = c->parent[n];
        }
    }
}

PASS(ex_types, S_EXPR) {
    uint root = c->ex_tok[i];
    type_expr(c, root);
    if (c->ty[root] != TY_NONE) type_context(c, root);
}

// ---- Sizes and constants -----------------------------------------------------
// Array sizes, enumerators, struct layouts, and arrays sized by their
// initialiser depend on each other. Each is one row of REC. Rounds of `resolve`
// finish every row whose inputs were finished in an earlier round.
//   aux['[']  1 if the array's size will become known
//   aux['{']  round in which a struct's layout was finished
//   dcl_size  the same for enumerators

static uint open_array(const Ctx *c, uint d) { // the '[' of `int a[]`, or NONE
    uint ty = c->dcl_type[d];
    if (rec_kind(c, ty) != R_ARRAY) return NONE;
    uint rec = ty - TY_REC;
    return c->kind[rec] == '[' && c->kind[rec + 1] == ']' ? rec : NONE;
}
inline uint literal_dcl(const Ctx *c, uint t) { return c->t2x[c->ds_end[c->t2x[t + 1]]]; }

PASS(rec_flag, S_TOK) {
    uint k = c->kind[i], flag = 0, d = NONE;
    c->t2[i] = i;
    if (k == '[' && c->ty_kind[i] == R_ARRAY && c->ty_n[i] == UNKNOWN && c->kind[i + 1] != ']') {
        flag = 1;
        c->aux[i] = 1;
    } else if (k == '{' && (c->bk[i] == B_STRUCT || c->bk[i] == B_ENUM)) flag = 1;
    else if (k == '=' && c->role[i] == N_SEP && c->eroot[i] != NONE) d = c->eroot[i];
    else if (k == '{' && i && c->kind[i - 1] == ')' && c->role[c->match[i - 1]] == N_LITERAL) d = literal_dcl(c, c->match[i - 1]);
    if (d != NONE) {
        uint a = open_array(c, d);
        if (a != NONE) {
            if (a < c->dcl_tok[d]) fail(c, i, E_UNSUPPORTED); // the size belongs to a typedef
            flag = 1;
            c->aux[a] = 1;
        }
    }
    c->t1[i] = flag;
}
PASS(rec_clear, S_DCL) { c->dcl_size[i] = NONE; c->dcl_off[i] = 0; c->dcl_bits[i] = 0; }
PASS(rec_init, S_REC) { c->rec_done[i] = 0; }

static bool pending(const Ctx *c, uint ty, bool through, uint round) {
    for (uint steps = 0; steps < 64; steps++) {
        if (IS_PTR(ty)) {
            if (!through) return false;
            ty = TY_ID(ty);
        }
        if (ty < TY_REC) return false;
        uint rec = ty - TY_REC, k = c->ty_kind[rec];
        if (k == R_STRUCT || k == R_UNION) return c->kind[rec] == '{' && !(c->aux[rec] <= round);
        if (k != R_ARRAY) return false;
        if (c->ty_n[rec] == UNKNOWN && c->aux[rec] == 1) return true;
        ty = c->ty_child[rec];
    }
    return false;
}

// True once everything that tokens lo..hi depend on is known. `self` is the '{'
// of the enum being worked out.
static bool ready(const Ctx *c, uint lo, uint hi, uint self, uint round) {
    bool through = false;
    for (uint p = lo; p <= hi; p++) {
        uint r = c->role[p];
        if (r == N_DEREF || r == N_INDEX || r == N_DOT || r == N_ARROW) through = true;
    }
    for (uint p = lo; p <= hi; p++) {
        uint d = c->use[p];
        if (c->kind[p] == '(' && c->pk[p] == P_TYPE && pending(c, c->dcl_type[literal_dcl(c, p)], through, round)) return false;
        if (d == NONE) continue;
        if (c->dcl_kind[d] == D_ENUMC) {
            uint when = c->dcl_size[d];
            if (!(when <= round || (when != NONE && c->enc[c->dcl_tok[d]] == self))) return false;
        } else if (c->dcl_kind[d] != D_TYPEDEF && pending(c, c->dcl_type[d], true, round)) return false;
    }
    return true;
}

// Works out the integer constant expression ending before token `end`. Returns
// false if it has to wait.
static bool int_constant(const Ctx *c, uint end, uint self, uint round, uint code, long *v) {
    uint root = c->eroot[end];
    *v = 0;
    if (root == NONE) { fail(c, end, E_EXPR); return true; }
    if (!ready(c, c->lo[root], c->hi[root], self, round)) return false;
    type_expr(c, root);
    if (c->ty[root] == TY_NONE) return true;
    if (!is_num(c, root) || !is_int(c->ty[root])) { fail(c, code == E_NOT_CONST ? c->lo[root] : end, code); return true; }
    *v = (long)c->cval[root];
    return true;
}

// ---- Initialisers ------------------------------------------------------------

// The ',' or closing token after the initialiser starting at t.
static uint init_end(const Ctx *c, uint t) {
    for (;; t++) {
        uint k = c->kind[t];
        if (k == ',' || k == ';' || is_close(k) || k == T_EOF) return t;
        if (is_open(k)) t = c->match[t];
    }
}

// One open aggregate. For arrays idx and count are element numbers. For structs
// idx is the member's DCL row, or NONE after the last.
typedef struct { uint ty, off, idx, count, end; } Level;

static Level level(const Ctx *c, uint ty, uint off, uint end) {
    Level l = {ty, off, 0, 1, end};
    uint k = rec_kind(c, ty);
    if (k == R_ARRAY) l.count = c->ty_n[ty - TY_REC]; // UNKNOWN has no limit
    else if (k == R_STRUCT || k == R_UNION) {
        uint b = ty - TY_REC;
        l.idx = c->kind[b] == '{' ? next_member(c, b, first_dcl(c, b)) : NONE;
        while (l.idx != NONE && c->dcl_name[l.idx] == NONE) l.idx = next_member(c, b, l.idx + 1);
        l.count = NONE;
    }
    return l;
}
static void level_step(const Ctx *c, Level *l) {
    uint k = rec_kind(c, l->ty);
    if (k == R_STRUCT || k == R_UNION) {
        do l->idx = k == R_UNION || l->idx == NONE ? NONE : next_member(c, l->ty - TY_REC, l->idx + 1);
        while (l->idx != NONE && c->dcl_name[l->idx] == NONE);
    } else l->idx++;
}

static bool text_array(const Ctx *c, uint ty) {
    if (rec_kind(c, ty) != R_ARRAY) return false;
    uint t = c->ty_child[ty - TY_REC];
    return t == TY_CHAR || t == TY_UCHAR || t == TY_USHORT;
}

// Assigns every expression of the initialiser at token p a type and an offset
// within the object. With `place` false it only counts the outermost elements.
// Returns false if it has to wait.
static bool init_walk(const Ctx *c, uint ty, uint p, uint owner, bool place, uint round, uint *elements) {
    Level s[16];
    uint n = 0;
    *elements = 0;
#define LEAF(root, t, at, bits) { if (place) { c->ini_ty[root] = t; c->ini_off[root] = at; c->ini_own[root] = owner; c->ini_bits[root] = bits; } }
    if (c->kind[p] == '{') {
        s[n++] = level(c, ty, 0, c->match[p]);
        p++;
        if (text_array(c, ty) && c->kind[p] == T_STR) n = 0; // `{"text"}`
    }
    if (n == 0) {
        uint root = c->eroot[init_end(c, p)];
        if (root == NONE) { fail(c, p, E_INIT); return true; }
        if (text_array(c, ty) && c->role[strip_groups(c, root)] == N_STR) {
            type_expr(c, root);
            *elements = c->ty_n[c->ty[root] - TY_REC];
        }
        LEAF(root, ty, 0, 0)
        return true;
    }
    while (n) {
        Level *l = &s[n - 1];
        if (c->kind[p] == '}') {
            bool braced = l->end == p;
            if (braced) p++;
            if (--n) {
                level_step(c, &s[n - 1]);
                if (braced && c->kind[p] == ',') p++;
            }
            continue;
        }
        if ((c->kind[p] == '[' || c->kind[p] == '.') && c->role[p] == N_SEP) {
            while (s[n - 1].end == NONE) n--;
            for (;;) {
                l = &s[n - 1];
                uint k = rec_kind(c, l->ty);
                if (c->kind[p] == '[') {
                    long v;
                    if (k != R_ARRAY) { fail(c, p, E_INIT); return true; }
                    if (!int_constant(c, c->match[p], NONE, round, E_NOT_CONST, &v)) return false;
                    if (v < 0 || v >= l->count) { fail(c, p, E_EXCESS); return true; }
                    l->idx = v;
                    p = c->match[p] + 1;
                } else {
                    if (k != R_STRUCT && k != R_UNION) { fail(c, p, E_INIT); return true; }
                    l->idx = find_member(c, l->ty - TY_REC, p + 1);
                    if (l->idx == NONE) { fail(c, p + 1, E_MEMBER); return true; }
                    p += 2;
                }
                if (c->kind[p] == '=') { p++; break; }
                if (n == 16) { fail(c, p, E_TOO_COMPLEX); return true; }
                uint sub = k == R_ARRAY ? c->ty_child[l->ty - TY_REC] : c->dcl_type[l->idx];
                uint off = l->off + (k == R_ARRAY ? l->idx * size_of(c, sub) : c->dcl_off[l->idx]);
                if (n == 1) *elements = max(*elements, l->idx + 1);
                s[n++] = level(c, sub, off, NONE);
            }
        }
        uint k = rec_kind(c, l->ty), sub = l->ty, off = l->off, bits = 0;
        if (l->count == NONE && k != R_ARRAY ? l->idx == NONE : l->idx >= l->count) {
            if (l->end != NONE) { fail(c, p, E_EXCESS); return true; }
            n--;
            level_step(c, &s[n - 1]);
            continue;
        }
        if (k == R_ARRAY) {
            sub = c->ty_child[l->ty - TY_REC];
            off += l->idx * size_of(c, sub);
        } else if (k == R_STRUCT || k == R_UNION) {
            sub = c->dcl_type[l->idx];
            off += c->dcl_off[l->idx];
            bits = c->dcl_bits[l->idx];
        }
        if (n == 1) *elements = max(*elements, l->idx + 1);
        bool group = rec_kind(c, sub) == R_ARRAY || is_struct(c, sub), text = text_array(c, sub);
        bool whole = false;
        if (c->kind[p] == '{') {
            if (n == 16) { fail(c, p, E_TOO_COMPLEX); return true; }
            s[n++] = level(c, sub, off, c->match[p]);
            p++;
            if (!(text && c->kind[p] == T_STR)) continue;
            l = &s[n - 1];
            l->count = 1;
            whole = true;
        }
        uint end = init_end(c, p), root = c->eroot[end];
        if (root == NONE) { fail(c, p, E_EXPR); return true; }
        if (text && c->role[strip_groups(c, root)] == N_STR) whole = true;
        else if (group && is_struct(c, sub)) {
            if (round && !ready(c, c->lo[root], c->hi[root], NONE, round)) return false;
            type_expr(c, root);
            whole = c->ty[root] == sub;
        }
        if (group && !whole) {
            if (n == 16) { fail(c, p, E_TOO_COMPLEX); return true; }
            s[n++] = level(c, sub, off, NONE);
            continue;
        }
        LEAF(root, sub, off, bits)
        level_step(c, l);
        p = end;
        if (c->kind[p] == ',') p++;
    }
    return true;
}

// ---- Resolving ---------------------------------------------------------------

// Alignment of a type; struct alignments are in aux2.
static uint align_of(const Ctx *c, uint t) {
    for (;;) {
        if (IS_PTR(t)) return 8;
        if (t < TY_REC) return basic_size(t);
        uint rec = t - TY_REC;
        if (c->ty_kind[rec] != R_ARRAY) return is_struct(c, t) ? c->aux2[rec] : 1;
        t = c->ty_child[rec];
    }
}

// Lays out a struct or union the way MSVC does.
static bool layout(const Ctx *c, uint t, uint round) {
    bool is_union = c->ty_kind[t] == R_UNION;
    uint off = 0, size = 0, align = 1;
    uint unit = 0, unit_at = 0, used = 0; // the open bit-field unit
    for (uint d = next_member(c, t, first_dcl(c, t)); d != NONE; d = next_member(c, t, d + 1)) {
        uint ty = c->dcl_type[d], at = c->dcl_name[d] == NONE ? c->dcl_tok[d] : c->dcl_name[d], end = c->dcl_end[d];
        if (pending(c, ty, false, round)) return false;
        uint sz = size_of(c, ty), al = align_of(c, ty);
        if (sz == UNKNOWN && open_array(c, d) != NONE && next_member(c, t, d + 1) == NONE && !is_union) sz = 0; // flexible array
        if (sz == UNKNOWN || ty == TY_VOID || rec_kind(c, ty) == R_FUNC) { fail(c, at, E_INCOMPLETE); sz = 0; al = 1; }
        if (c->kind[end] == ':') {
            long w;
            if (!int_constant(c, init_end(c, end + 1), NONE, round, E_NOT_CONST, &w)) return false;
            if (!is_int(ty) || w < 0 || w > sz * 8 || (w == 0 && c->dcl_name[d] != NONE)) { fail(c, at, E_SIZE); w = 1; }
            if (w == 0) { unit = 0; continue; }
            if (is_union || unit != sz || used + w > sz * 8) {
                unit = sz;
                used = 0;
                unit_at = is_union ? 0 : (off + al - 1) & ~(al - 1);
                off = unit_at + sz;
                align = max(align, al);
            }
            c->dcl_off[d] = unit_at;
            c->dcl_bits[d] = used | (uint)w << 8;
            used += w;
        } else {
            unit = 0;
            align = max(align, al);
            c->dcl_off[d] = is_union ? 0 : (off + al - 1) & ~(al - 1);
            off = c->dcl_off[d] + sz;
        }
        size = max(size, off);
    }
    c->aux2[t] = align;
    c->ty_n[t] = max((size + align - 1) & ~(align - 1), 1u);
    c->aux[t] = round;
    return true;
}

static bool resolve_row(const Ctx *c, uint t, uint round) {
    uint k = c->kind[t];
    long v;
    if (k == '[') {
        if (!int_constant(c, c->match[t], NONE, round, E_SIZE, &v)) return false;
        if (v <= 0 || v > 0x7fffffff) { fail(c, c->match[t], E_SIZE); v = 1; }
        c->ty_n[t] = v;
        return true;
    }
    if (k == '{' && c->bk[t] == B_STRUCT) return layout(c, t, round);
    if (k == '{' && c->bk[t] == B_ENUM) {
        uint next = 0;
        for (uint p = t + 1; c->kind[p] == T_ID;) {
            uint d = c->t2x[p++];
            if (c->kind[p] == '=') {
                p = init_end(c, p + 1);
                if (!int_constant(c, p, t, round, E_NOT_CONST, &v)) return false;
                next = v;
            }
            c->dcl_off[d] = next++;
            c->dcl_size[d] = round;
            if (c->kind[p] == ',') p++;
            else if (c->kind[p] != '}') { fail(c, p, E_UNEXPECTED); return true; }
        }
        return true;
    }
    // An array whose initialiser decides its size.
    uint d = k == '=' ? c->eroot[t] : literal_dcl(c, c->match[t - 1]), n, a = c->dcl_type[d] - TY_REC;
    if (pending(c, c->ty_child[a], false, round)) return false;
    if (size_of(c, c->ty_child[a]) == UNKNOWN) { fail(c, t, E_INIT); return true; }
    if (!init_walk(c, a + TY_REC, k == '=' ? t + 1 : t, NONE, false, round, &n)) return false;
    c->ty_n[a] = max(n, 1u);
    return true;
}

#define ROUNDS 24 // must match src/compile.rs
PASS(resolve, S_REC) {
    if (c->rec_done[i] || (arg > 1 && c->link[L_PENDING] + 1 < arg)) return;
    if (resolve_row(c, c->rec_tok[i], arg)) c->rec_done[i] = 1;
    else {
        c->link[L_PENDING] = arg;
        if (arg == ROUNDS) fail(c, c->rec_tok[i], E_TOO_COMPLEX);
    }
}

// Gives every initialising expression its place.
PASS(init_place, S_TOK) {
    uint k = c->kind[i], n;
    if (k == '=' && c->role[i] == N_SEP && c->eroot[i] != NONE) {
        uint d = c->eroot[i];
        if (c->dcl_kind[d] != D_VAR) { fail(c, i, E_UNEXPECTED); return; }
        if (size_of(c, c->dcl_type[d]) == UNKNOWN) { fail(c, c->dcl_name[d], E_INCOMPLETE); return; }
        init_walk(c, c->dcl_type[d], i + 1, d, true, 0, &n);
    } else if (c->role[i] == N_LITERAL) {
        uint ty = c->dcl_type[literal_dcl(c, i)];
        if (!c->fn[i] || c->func_tok[c->fn[i] - 1] > i || c->match[c->func_tok[c->fn[i] - 1]] < i) { fail(c, i, E_UNSUPPORTED); return; }
        if (size_of(c, ty) != UNKNOWN) init_walk(c, ty, c->match[i] + 1, SYM_STR | i, true, 0, &n);
    }
}

// Static objects need values known now.
PASS(init_check, S_EXPR) {
    uint t = c->ex_tok[i], ty = c->ini_ty[t], own = c->ini_own[t];
    if (ty == NONE || (own & SYM_STR) || !has_storage(c, own) || rec_kind(c, ty) == R_ARRAY || c->ty[t] == TY_NONE) return;
    if (!is_scalar(ty) || !(is_num(c, t) || (c->cst[t] == C_ADDR && size_of(c, ty) == 8 && !is_float(ty)))) fail(c, c->lo[t], E_NOT_CONST);
}
