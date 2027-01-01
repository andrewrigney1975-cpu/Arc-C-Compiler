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
        if (d == NONE) continue;
        if (c->dcl_kind[d] == D_ENUMC) {
            uint when = c->dcl_size[d];
            if (!(when < round || (when != NONE && c->enc[c->dcl_tok[d]] == self))) return false;
        } else if (c->dcl_kind[d] != D_TYPEDEF && pending(c, c->dcl_type[d], true, round)) return false;
    }
    return true;
}

// Alignment of a type; struct alignments are in aux2.
static uint align_of(constant Ctx *c, uint t) {
    for (;;) {
        if (IS_PTR(t)) return 8;
        if (t < TY_REC) return basic_size(t);
        uint rec = t - TY_REC;
        if (c->ty_kind[rec] != R_ARRAY) return is_struct(c, t) ? c->aux2[rec] : 1;
        t = c->ty_child[rec];
    }
}

// Lays out a struct or union the way Clang does for Windows. Its `{` has the packing.
typedef struct { uint d, off, size, align, unit, unit_at, used; } Layout; // unit: the open bit-field unit

static uint layout(constant Ctx *c, Work *w, Layout *s, uint t) {
    bool is_union = c->ty_kind[t] == R_UNION;
    uint pack = c->tflag[t] >> LF_PACK, most = pack ? 1u << (pack - 1) : 16;
    for (; s->d != NONE; s->d = next_member(c, t, s->d + 1)) {
        uint d = s->d, ty = c->dcl_type[d], at = c->dcl_name[d] == NONE ? c->dcl_tok[d] : c->dcl_name[d], end = c->dcl_end[d];
        if (pending(c, ty, false, w->round)) return WAIT;
        uint sz = size_of(c, ty), al = min(align_of(c, ty), most);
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
    c->aux2[t] = s->align;
    c->ty_n[t] = max((s->size + s->align - 1) & ~(s->align - 1), 1u);
    c->aux[t] = w->round;
    return DONE;
}

// Numbers the enumerators from token *p on.
static uint enumerate(constant Ctx *c, Work *w, uint *p, uint *next) {
    while (c->kind[*p] == T_ID) {
        uint d = c->t2x[*p], q = *p + 1;
        if (c->kind[q] == '=') {
            long v;
            q = init_end(c, q + 1);
            if (int_constant(c, w, q, E_NOT_CONST, &v) == NEED) return NEED;
            *next = v;
        }
        c->dcl_off[d] = (*next)++;
        if (c->dcl_size[d] == NONE) c->dcl_size[d] = w->round; // a retry must not make it look new
        if (c->kind[q] == ',') q++;
        else if (c->kind[q] != '}') { fail(c, q, E_UNEXPECTED); return DONE; }
        *p = q;
    }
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
    uint k = c->kind[t], a = 0, next = 0, p = t + 1, state;
    bool is_enum = k == '{' && c->bk[t] == B_ENUM, is_struct = k == '{' && c->bk[t] == B_STRUCT;
    Work w = {NONE, NONE, round};
    Layout s = {NONE, 0, 0, 1, 0, 0, 0};
    Walk q;
    if (is_struct) s.d = next_member(c, t, first_dcl(c, t));
    else if (k != '[' && !is_enum) { // an array whose initialiser decides its size
        a = c->dcl_type[k == '=' ? c->eroot[t] : literal_dcl(c, c->match[t - 1])] - TY_REC;
        if (pending(c, c->ty_child[a], false, round)) return false;
        if (size_of(c, c->ty_child[a]) == UNKNOWN) { fail(c, t, E_INIT); return true; }
        walk_begin(c, &q, a + TY_REC, k == '=' ? t + 1 : t);
    }
    for (;;) {
        if (k == '[') state = array_size(c, &w, t);
        else if (is_struct) state = layout(c, &w, &s, t);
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
