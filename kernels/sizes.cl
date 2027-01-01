// Array sizes, enumerators, and struct layouts.
#include "init.h"

// Array sizes, enumerators, struct layouts, and arrays sized by their
// initialiser depend on each other. Each is one row of REC. Rounds of `resolve`
// finish every row whose inputs were finished in an earlier round.
//   aux['[']  1 if the array's size will become known
//   aux['{']  round in which a struct's layout was finished
//   dcl_size  the same for enumerators

static uint open_array(constant Ctx *c, uint d) { // the '[' of `int a[]`, or NONE
    uint ty = c->dcl_type[d];
    if (rec_kind(c, ty) != R_ARRAY) return NONE;
    uint rec = ty - TY_REC;
    return c->kind[rec] == '[' && c->kind[rec + 1] == ']' ? rec : NONE;
}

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
        if (k == '=' && is_named_constant(c, d)) flag = 1;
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

static bool pending(constant Ctx *c, uint ty, bool through, uint round) {
    for (uint steps = 0; steps < 64; steps++) {
        if (IS_PTR(ty)) {
            if (!through) return false;
            ty = TY_ID(ty);
        }
        if (ty < TY_REC) return false;
        uint rec = ty - TY_REC, k = c->ty_kind[rec];
        if (k == R_STRUCT || k == R_UNION) return c->kind[rec] == '{' && !(c->aux[rec] < round);
        if (k != R_ARRAY) return false;
        if (c->ty_n[rec] == UNKNOWN && c->aux[rec] == 1) return true;
        ty = c->ty_child[rec];
    }
    return false;
}

// True once everything that tokens lo..hi depend on is known. `self` is the '{'
// of the enum being worked out.
static bool ready(constant Ctx *c, uint lo, uint hi, uint self, uint round) {
    bool through = false;
    for (uint p = lo; p <= hi; p++) {
        uint r = c->role[p];
        if (r == N_DEREF || r == N_INDEX || r == N_DOT || r == N_ARROW) through = true;
    }
    for (uint p = lo; p <= hi; p++) {
        uint d = c->use[p];
        if (c->kind[p] == '(' && c->pk[p] == P_TYPE && pending(c, c->dcl_type[literal_dcl(c, p)], through, round)) return false;
        if (c->kind[p] == ',' && c->pk[c->enc[p]] == P_GENERIC && c->kind[p + 1] != K_DEFAULT && pending(c, c->dcl_type[literal_dcl(c, p)], true, round)) return false;
        if (d == NONE) continue;
        if (c->dcl_kind[d] == D_ENUMC) {
            uint when = c->dcl_size[d];
            if (!(when < round || (when != NONE && c->enc[c->dcl_tok[d]] == self))) return false;
        } else if (is_named_constant(c, d) && !(c->dcl_size[d] < round)) return false;
        else if (c->dcl_kind[d] != D_TYPEDEF && pending(c, c->dcl_type[d], true, round)) return false;
    }
    return true;
}

// Finds the strictest _Alignas among the specifiers in row ds; 0 if there is none.
static uint demanded(constant Ctx *c, Work *w, uint ds, uint *out) {
    *out = 0;
    if (ds == NONE || !(c->ds_flags[ds] & DF_ALIGNED)) return DONE;
    for (uint p = c->ds_tok[ds]; p < c->ds_end[ds]; p++) {
        uint k = c->kind[p];
        if (k == '{') p = c->match[p];
        if (k != K_ALIGNAS) continue;
        uint open = p + 1, close = c->match[open];
        long v;
        if (c->pk[open] == P_TYPE) {
            uint ty = c->dcl_type[c->t2x[c->ds_end[c->t2x[open + 1]]]];
            if (w->round && pending(c, ty, false, w->round)) return WAIT;
            if (size_of(c, ty) == UNKNOWN) { fail(c, open + 1, E_INCOMPLETE); return DONE; }
            v = align_of(c, ty, false);
        } else if (int_constant(c, w, close, E_NOT_CONST, &v) == NEED) return NEED;
        uint size = v;
        if (v < 0 || v > 4096 || (size & (size - 1))) { fail(c, open + 1, E_ALIGN); size = 0; }
        *out = max(*out, size);
        p = close;
    }
    return DONE;
}

// Lays out a struct or union the way Clang does for Windows. Its `{` has the packing.
typedef struct { uint d, off, size, align, unit, unit_at, used, must; } Layout; // unit: the open bit-field unit; must: from _Alignas

static uint layout(constant Ctx *c, Work *w, Layout *s, uint t) {
    bool is_union = c->ty_kind[t] == R_UNION;
    uint pack = c->tflag[t] >> LF_PACK, most = pack ? 1u << (pack - 1) : 16;
    for (; s->d != NONE; s->d = next_member(c, t, s->d + 1)) {
        uint d = s->d, ty = c->dcl_type[d], at = c->dcl_name[d] == NONE ? c->dcl_tok[d] : c->dcl_name[d], end = c->dcl_end[d];
        if (pending(c, ty, false, w->round)) return WAIT;
        uint own, state = demanded(c, w, c->dcl_ds[d], &own);
        if (state != DONE) return state;
        uint sz = size_of(c, ty), natural = align_of(c, ty, false), must = max(own, align_of(c, ty, true));
        if (own && (own < natural || c->kind[end] == ':')) fail(c, at, E_ALIGN);
        uint al = max(min(natural, most), must);
        s->must = max(s->must, must);
        if (sz == UNKNOWN && open_array(c, d) != NONE && next_member(c, t, d + 1) == NONE && !is_union) sz = 0; // flexible array
        if (sz == UNKNOWN || ty == TY_VOID || rec_kind(c, ty) == R_FUNC) { fail(c, at, E_INCOMPLETE); sz = 0; al = 1; }
        if (c->kind[end] == ':') {
            long bits;
            if (int_constant(c, w, init_end(c, end + 1), E_NOT_CONST, &bits) == NEED) return NEED;
            if (!is_int(ty) || bits < 0 || bits > sz * 8 || (bits == 0 && c->dcl_name[d] != NONE)) { fail(c, at, E_SIZE); bits = 1; }
            if (bits == 0) { // ends a unit and aligns what follows; without an open unit it does nothing
                if (!s->unit) continue;
                s->unit = 0;
                if (is_union) s->size = max(s->size, sz);
                else {
                    s->off = (s->off + al - 1) & ~(al - 1);
                    s->size = max(s->size, s->off);
                    s->align = max(s->align, al);
                }
                continue;
            }
            if (is_union || s->unit != sz || s->used + bits > sz * 8) {
                s->unit = sz;
                s->used = 0;
                s->unit_at = is_union ? 0 : (s->off + al - 1) & ~(al - 1);
                s->off = s->unit_at + sz;
                if (!is_union) s->align = max(s->align, al); // in a union, bit-fields have no alignment
            }
            c->dcl_off[d] = s->unit_at;
            c->dcl_bits[d] = s->used | (uint)bits << 8;
            s->used += bits;
        } else {
            s->unit = 0;
            s->align = max(s->align, al);
            c->dcl_off[d] = is_union ? 0 : (s->off + al - 1) & ~(al - 1);
            s->off = c->dcl_off[d] + sz;
        }
        s->size = max(s->size, s->off);
    }
    uint align = max(s->align, s->must), step = max(min(align, most), s->must);
    c->aux2[t] = align | (s->must > 1 ? s->must << 16 : 0);
    c->ty_n[t] = max((s->size + step - 1) & ~(step - 1), 1u);
    // Members of anonymous members are found in this struct, so their offsets count from here.
    for (uint d = next_member(c, t, first_dcl(c, t)); d != NONE; d = next_member(c, t, d + 1)) {
        if (c->dcl_name[d] != NONE || c->kind[c->dcl_end[d]] == ':') continue;
        uint inner = c->dcl_type[d] - TY_REC;
        for (uint e = first_dcl(c, inner); e < d; e++) if (belongs(c, e, inner)) c->dcl_off[e] += c->dcl_off[d];
    }
    c->aux[t] = w->round;
    return DONE;
}

// Numbers the enumerators from token *p on.
static uint enumerate(constant Ctx *c, Work *w, uint *p, ulong *next) {
    while (c->kind[*p] == T_ID) {
        uint d = c->t2x[*p], q = *p + 1;
        if (c->kind[q] == '=') {
            long v;
            q = init_end(c, q + 1);
            if (int_constant(c, w, q, E_NOT_CONST, &v) == NEED) return NEED;
            *next = v;
        }
        if (!is_int(c->dcl_type[d])) { fail(c, c->enc[*p], E_TYPE); return DONE; }
        if (*next != wrap(*next, c->dcl_type[d])) fail(c, *p, E_INEXACT);
        c->dcl_off[d] = (uint)*next;
        c->dcl_bits[d] = (uint)(*next >> 32);
        (*next)++;
        if (c->dcl_size[d] == NONE) c->dcl_size[d] = w->round; // a retry must not make it look new
        if (c->kind[q] == ',') q++;
        else if (c->kind[q] != '}') { fail(c, q, E_UNEXPECTED); return DONE; }
        *p = q;
    }
    return DONE;
}

// The value of the constexpr variable whose '=' is t.
static uint named_constant(constant Ctx *c, Work *w, uint t) {
    uint d = c->eroot[t], to = c->dcl_type[d], root = c->eroot[init_end(c, t + 1 + (c->kind[t + 1] == '{'))];
    if (root == NONE) { fail(c, t, E_INIT); return DONE; }
    if (!typed(w, root)) return NEED;
    if (c->ty[root] == TY_NONE) return DONE;
    uint from = value_type(c, root);
    if (!is_num(c, root)) { fail(c, c->lo[root], E_NOT_CONST); return DONE; }
    ulong v = c->cval[root], got = is_arith(from) && is_arith(to) ? const_convert(v, from, to) : v;
    bool exact = is_float(from) ? const_convert(got, to, from) == v : !is_int(to) || !is_int(from) || (got == v && ((long)v >= 0 || is_unsigned(from) == is_unsigned(to)));
    if (is_arith(from) && is_arith(to) && !exact) fail(c, c->dcl_name[d], E_INEXACT);
    c->dcl_off[d] = (uint)got;
    c->dcl_bits[d] = (uint)(got >> 32);
    c->dcl_size[d] = w->round;
    return DONE;
}

static uint array_size(constant Ctx *c, Work *w, uint t) {
    long v;
    if (int_constant(c, w, c->match[t], E_SIZE, &v) == NEED) return NEED;
    if (v <= 0 || v > 0x7fffffff) { fail(c, c->match[t], E_SIZE); v = 1; }
    c->ty_n[t] = v;
    return DONE;
}

static bool resolve_row(constant Ctx *c, uint t, uint round) {
    uint k = c->kind[t], a = 0, p = t + 1, state;
    ulong next = 0;
    bool named = k == '=' && is_named_constant(c, c->eroot[t]);
    bool is_enum = k == '{' && c->bk[t] == B_ENUM, is_struct = k == '{' && c->bk[t] == B_STRUCT;
    Work w = {NONE, NONE, round};
    Layout s = {NONE, 0, 0, 1, 0, 0, 0, 1};
    Walk q;
    if (is_struct) s.d = next_member(c, t, first_dcl(c, t));
    else if (k != '[' && !is_enum && !named) { // an array whose initialiser decides its size
        a = c->dcl_type[k == '=' ? c->eroot[t] : literal_dcl(c, c->match[t - 1])] - TY_REC;
        if (pending(c, c->ty_child[a], false, round)) return false;
        if (size_of(c, c->ty_child[a]) == UNKNOWN) { fail(c, t, E_INIT); return true; }
        walk_begin(c, &q, a + TY_REC, k == '=' ? t + 1 : t);
    }
    for (;;) {
        if (k == '[') state = array_size(c, &w, t);
        else if (is_struct) state = layout(c, &w, &s, t);
        else if (named) state = named_constant(c, &w, t);
        else if (is_enum) state = enumerate(c, &w, &p, &next);
        else state = walk(c, &w, &q, a + TY_REC, NONE, false);
        if (state != NEED) break;
        if (!ready(c, c->lo[w.want], c->hi[w.want], is_enum ? t : NONE, round)) return false;
        type_expr(c, w.want);
        w.typed = w.want;
    }
    if (a && state == DONE) c->ty_n[a] = max(q.elements, 1u);
    return state == DONE;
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

// Alignment of variables beyond what every one gets. Runs once all expressions are typed.
PASS(alignments, S_DCL) {
    uint k = c->dcl_kind[i], ty = c->dcl_type[i], own, at = c->dcl_name[i] == NONE ? c->dcl_tok[i] : c->dcl_name[i];
    Work w = {NONE, NONE, 0};
    c->dcl_align[i] = 0;
    if (c->dcl_ds[i] == NONE || k == D_MEMBER || k == D_ABSTRACT) return;
    demanded(c, &w, c->dcl_ds[i], &own);
    if (k != D_VAR) { if (c->ds_flags[c->dcl_ds[i]] & DF_ALIGNED) fail(c, at, E_ALIGN); return; }
    uint natural = align_of(c, ty, false);
    if (own && own < natural) fail(c, at, E_ALIGN);
    own = max(own, natural);
    if (own > 16 && !has_storage(c, i)) fail(c, at, E_UNSUPPORTED); // the frame is aligned to 16
    c->dcl_align[i] = own;
}
