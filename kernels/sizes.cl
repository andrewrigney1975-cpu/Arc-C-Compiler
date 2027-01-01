// Array sizes, enumerators, and struct layouts.
#include "init.h"

// Array sizes, enumerators, struct layouts, and arrays sized by their
// initialiser depend on each other. Each is one row of REC. Rounds of `resolve`
// finish every row whose inputs were finished in an earlier round.
//   aux['[']  1 if the array's size will become known
//   aux['{']  round in which a struct's layout was finished
//   dcl_size  the same for enumerators

// ---- Elements of initialiser lists ----

PASS(list_clear, S_TOK) {
    uint k = c->kind[i];
    c->t0[i] = k == ',' && c->role[i] == N_SEP && c->enc[i] != NONE && is_list(c, c->enc[i]);
    if (is_list(c, i)) c->aux[i] = c->ini_off[i] = c->ini_own[i] = c->ini_bits[i] = 0;
}
PASS(list_mark, S_TOK) {
    uint list = element_of(c, i), p = i, look = 0;
    if (c->role[i] == N_LITERAL) { // the lists around a compound literal's own
        for (uint e = c->enc[i]; e != NONE; e = c->enc[e]) if (is_list(c, e)) { atomic_or(ATOMIC(c->aux[e]), HAS_LITERAL); break; }
    }
    if (list == NONE) return;
    if (c->kind[p] == '.' && c->role[p] == N_SEP) look = IRREGULAR;
    else if (c->kind[p] == '[' && c->role[p] == N_SEP) {
        p = c->match[p] + 1;
        look = c->kind[p++] == '=' ? HAS_INDEX : IRREGULAR;
    }
    if (!(look & IRREGULAR)) {
        if (c->kind[p] == '{') {
            look |= HAS_BRACES;
            p = c->match[p] + 1;
        } else {
            while (c->kind[p] == '(' && c->pk[p] != P_TYPE) p++;
            if (c->kind[p] == T_STR) {
                look |= HAS_TEXT;
                while (c->kind[p] == T_STR || c->kind[p] == ')') p++;
            } else { look |= HAS_PLAIN; p = NONE; }
        }
        if (p != NONE && c->kind[p] != ',' && c->kind[p] != '}') look |= IRREGULAR;
    }
    atomic_or(ATOMIC(c->aux[list]), look);
}
PASS(el_flag, S_TOK) {
    uint list = element_of(c, i);
    c->t2[i] = i;
    c->t1[i] = list != NONE && big_list(c, list) && has_rows(c->aux[list]);
}
// Every element points to the one before it, except the first and those with a designator, which point to themselves.
PASS(el_init, S_ELEM) {
    uint t = c->el_tok[i], list = element_of(c, t), to = i;
    if (t - 1 != list && !(c->kind[t] == '[' && c->role[t] == N_SEP)) {
        uint p = t - 2;
        while (p != list && c->kind[p] != ',') p = (is_close(c->kind[p]) ? c->match[p] : p) - 1;
        to = row_of(c, p + 1);
    }
    c->el_link0[i] = to;
    c->el_ord0[i] = to != i;
    c->el_run[i] = 0;
}
// Doubles the distance of the pointers, until all point to those.
PASS(el_jump, S_ELEM) {
    global uint *link = arg & 1 ? c->el_link1 : c->el_link0, *ord = arg & 1 ? c->el_ord1 : c->el_ord0;
    uint to = link[i];
    (arg & 1 ? c->el_link0 : c->el_link1)[i] = link[to];
    (arg & 1 ? c->el_ord0 : c->el_ord1)[i] = ord[i] + ord[to];
}
PASS(el_runs, S_ELEM) { atomic_max(ATOMIC(c->el_run[c->el_link0[i]]), c->el_ord0[i]); }
// ini_off of a list's `{` becomes the length found so far, and ini_own the number of designators to come.
PASS(el_heads, S_ELEM) {
    uint t = c->el_tok[i], list = element_of(c, t);
    if (c->el_link0[i] != i) return;
    if (c->kind[t] == '[' && c->role[t] == N_SEP) atomic_inc(ATOMIC(c->ini_own[list]));
    else atomic_max(ATOMIC(c->ini_off[list]), c->el_run[i] + 1);
}

static uint open_array(constant Ctx *c, uint d) { // the '[' of `int a[]`, or NONE
    uint ty = c->dcl_type[d];
    if (rec_kind(c, ty) != R_ARRAY) return NONE;
    uint rec = ty - TY_REC;
    return c->kind[rec] == '[' && c->kind[rec + 1] == ']' ? rec : NONE;
}

PASS(rec_flag, S_TOK) {
    uint k = c->kind[i], flag = 0, d = NONE;
    c->t2[i] = i;
    if (c->ty_kind[i] == R_TYPEOF) flag = 1;
    else if (k == '[' && c->ty_kind[i] != R_ARRAY && c->role[i] == N_SEP && element_of(c, i) != NONE) { // a designator that may decide a size
        uint list = element_of(c, i), v = big_list(c, list) && has_rows(c->aux[list]) ? list_dcl(c, list) : NONE;
        flag = v != NONE && open_array(c, v) != NONE;
    } else if (k == '[' && c->ty_kind[i] == R_ARRAY && c->ty_n[i] == UNKNOWN && c->kind[i + 1] != ']') {
        flag = 1;
        c->aux[i] = 1;
    } else if (k == '{' && (c->bk[i] == B_STRUCT || c->bk[i] == B_ENUM)) flag = 1;
    else if (k == '=' && c->role[i] == N_SEP && c->eroot[i] != NONE) d = c->eroot[i];
    else if (k == '{' && i && c->kind[i - 1] == ')' && c->role[c->match[i - 1]] == N_LITERAL) d = literal_dcl(c, c->match[i - 1]);
    if (d != NONE) {
        uint a = open_array(c, d);
        if (k == '=' && c->dcl_kind[d] == D_VAR && (decl_flags(c, d) & DF_CONSTEXPR) && (is_scalar(c->dcl_type[d]) || rec_kind(c, c->dcl_type[d]) == R_TYPEOF)) flag = 1;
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
    if (is_late(c, ty)) return true;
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
        uint f = TY_ID(c->dcl_type[d]);
        if (rec_kind(c, f) != R_FUNC) continue;
        Params q = params_begin(c, f - TY_REC);
        for (uint x = q.unprototyped ? NONE : params_next(c, &q); x != NONE; x = params_next(c, &q)) if (is_late(c, c->dcl_type[x])) return false;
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
            if (!is_int(ty) || bits < 0 || bits > (is_bitint(ty) ? width_of(ty) : sz * 8) || (bits == 0 && c->dcl_name[d] != NONE)) { fail(c, at, E_SIZE); bits = 1; }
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
        if (is_late(c, c->dcl_type[d])) return WAIT;
        if (!is_int(c->dcl_type[d]) || is_bitint(c->dcl_type[d])) { fail(c, c->enc[*p], E_TYPE); return DONE; }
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

// The type that a typeof's '(', or an `auto`, stands for.
static uint type_of(constant Ctx *c, Work *w, uint t) {
    uint ty = TY_INT, q = 0, root;
    if (t && c->kind[t - 1] == K_BITINT && c->kind[t] == '(') {
        long n;
        uint u = c->ty_child[t];
        if (int_constant(c, w, c->match[t], E_NOT_CONST, &n) == NEED) return NEED;
        if (n < 2 - (long)u || n > 64) { fail(c, t + 1, E_BITINT); n = 64; }
        ty = TY_BITINT + 2 * ((uint)n - 1) + u;
    } else if (c->kind[t] == '(' && c->pk[t] == P_TYPE) {
        uint d = literal_dcl(c, t);
        if (is_late(c, c->dcl_type[d])) return WAIT;
        ty = c->dcl_type[d];
        q = c->dcl_qual[d];
    } else {
        bool is_auto = c->kind[t] == K_AUTO;
        uint end = is_auto ? init_end(c, c->dcl_end[literal_dcl(c, t - 1)] + 1) : c->match[t];
        root = c->eroot[end];
        if (root == NONE) fail(c, end, E_EXPR);
        else if (!typed(w, root)) return NEED;
        else if (c->ty[root] != TY_NONE) {
            ty = is_auto ? value_type(c, root) : c->ty[root];
            q = is_auto ? value_qual(c, root) : c->qual[root];
            if (is_late(c, ty)) return WAIT;
            if (is_auto ? ty == TY_VOID : bits_of(c, root) != 0) { fail(c, c->lo[root], E_OPERANDS); ty = TY_INT; }
        }
    }
    if (t && c->kind[t - 1] == K_TYPEOF_UNQUAL) q &= ~Q_CV;
    c->ty_child[t] = ty;
    c->qual[t] = q;
    c->ty_n[t] = 1;
    return DONE;
}

// The array of the designator at t reaches at least as far as the elements that count from it.
static uint designator(constant Ctx *c, Work *w, uint t) {
    long v;
    uint list = element_of(c, t), run = c->el_run[row_of(c, t)];
    if (int_constant(c, w, c->match[t], E_NOT_CONST, &v) == NEED) return NEED;
    if (v < 0 || v > 0x7ffffff0L - run) { fail(c, t, E_EXCESS); v = 0; }
    atomic_max(ATOMIC(c->ini_off[list]), (uint)v + run + 1);
    atomic_dec(ATOMIC(c->ini_own[list]));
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
    bool named = false, is_typeof = c->ty_kind[t] == R_TYPEOF;
    if (k == '=') {
        uint d = c->eroot[t];
        if (is_late(c, c->dcl_type[d])) return false;
        named = is_named_constant(c, d);
        if (!named && open_array(c, d) == NONE) return true; // a typeof made it a struct
    }
    bool is_enum = k == '{' && c->bk[t] == B_ENUM, is_struct = k == '{' && c->bk[t] == B_STRUCT;
    Work w = {NONE, NONE, round};
    Layout s = {NONE, 0, 0, 1, 0, 0, 0, 1};
    Walk q;
    if (is_struct) s.d = next_member(c, t, first_dcl(c, t));
    else if (k != '[' && !is_enum && !named && !is_typeof) { // an array whose initialiser decides its size
        a = c->dcl_type[k == '=' ? c->eroot[t] : literal_dcl(c, c->match[t - 1])] - TY_REC;
        if (pending(c, c->ty_child[a], false, round)) return false;
        if (size_of(c, c->ty_child[a]) == UNKNOWN) { fail(c, t, E_INIT); return true; }
        uint list = k == '=' ? t + 1 : t, each, how = spread(c, list, a + TY_REC, k == '=' && has_storage(c, c->eroot[t]), q.s, &each);
        if (how == UNIT && c->ini_own[list]) return false;
        if (how) { c->ty_n[a] = max(div_up(how == UNIT ? c->ini_off[list] : list_length(c, list), each), 1u); return true; }
        walk_begin(c, &q, a + TY_REC, 0, list);
    }
    for (;;) {
        if (is_typeof) state = type_of(c, &w, t);
        else if (k == '[') state = c->ty_kind[t] == R_ARRAY ? array_size(c, &w, t) : designator(c, &w, t);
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

#define ROUNDS (c->link[L_STD] == STD_C23 ? 64 : 24) // must match src/compile.rs
PASS(resolve, S_REC) {
    if (c->rec_done[i] || (arg > 1 && c->link[L_PENDING] + 1 < arg)) return;
    if (resolve_row(c, c->rec_tok[i], arg)) c->rec_done[i] = 1;
    else {
        c->link[L_PENDING] = arg;
        if (arg == ROUNDS) fail(c, c->rec_tok[i], E_TOO_COMPLEX);
    }
}

// Puts types that became known in this round where they belong.
PASS(late_types, S_LATE) {
    uint rec = c->late_rec[i], d = c->late_dcl[i], at = c->late_at[i], levels = c->late_levels[i];
    if (rec == NONE || c->ty_n[rec] != 1 || (arg > 1 && c->link[L_PENDING] + 1 < arg)) return;
    uint ty = c->ty_child[rec], qual = c->qual[rec];
    uint around = (at == NONE ? c->dcl_type[d] : c->ty_child[at]) / PTR;
    c->late_rec[i] = NONE;
    c->dcl_qual[d] |= q_shift(qual, levels);
    if (at != NONE && TY_ID(c->ty_child[at]) != TY_REC + rec) return; // a declaration with the same record did it
    if (ty / PTR + around > 15) { fail(c, c->dcl_tok[d], E_TOO_COMPLEX); return; }
    uint k = around ? R_NOTHING : rec_kind(c, ty);
    if (at == NONE && (k == R_ARRAY || k == R_FUNC)) {
        if (c->dcl_kind[d] == D_PARAM) {
            ty = k == R_ARRAY ? c->ty_child[ty - TY_REC] + PTR : ty + PTR;
            c->dcl_qual[d] <<= Q_LEVEL;
        } else if (c->dcl_kind[d] == D_VAR && k == R_FUNC) fail(c, c->dcl_tok[d], E_UNSUPPORTED); // names are linked already
    }
    if (at == NONE) c->dcl_type[d] = ty + around * PTR;
    else c->ty_child[at] = ty + around * PTR;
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
