// Initialisers, shared by the passes that size arrays and that place values.
#include "types.h"

inline uint literal_dcl(constant Ctx *c, uint t) { return c->t2x[c->ds_end[c->t2x[t + 1]]]; }

// Work on one row that may need the types of some expressions first. A step
// function returns NEED after setting `want`, and is called again once that
// expression is typed. Types are worked out in one place this way: the code for
// it is huge, and calling it as a function hangs the GPU (see common.h).
enum { WAIT, DONE, NEED };
// A step may look at earlier expressions again, but must meet new ones in source order. So all
// up to `typed` are done, every NEED gets further than the last one, and the work ends.
typedef struct { uint want, typed, round; } Work; // round 0: everything is typed already

inline bool typed(Work *w, uint root) {
    w->want = root;
    return !w->round || (w->typed != NONE && root <= w->typed);
}

// Works out the integer constant expression ending before token `end`.
static uint int_constant(constant Ctx *c, Work *w, uint end, uint code, long *v) {
    uint root = c->eroot[end];
    *v = 0;
    if (root == NONE) { fail(c, end, E_EXPR); return DONE; }
    if (!typed(w, root)) return NEED;
    if (c->ty[root] == TY_NONE) return DONE;
    if (!is_num(c, root) || !is_int(c->ty[root])) fail(c, code == E_NOT_CONST ? c->lo[root] : end, code);
    else *v = (long)c->cval[root];
    return DONE;
}

// The ',' or closing token after the initialiser starting at t.
static uint init_end(constant Ctx *c, uint t) {
    for (;; t++) {
        uint k = c->kind[t];
        if (k == ',' || k == ';' || is_close(k) || k == T_EOF) return t;
        if (is_open(k)) t = c->match[t];
    }
}

// One open aggregate. For arrays idx and count are element numbers. For structs
// idx is the member's DCL row, or NONE after the last.
typedef struct { uint ty, off, idx, count, end; } Level;

// Unnamed bit-fields take no value. Members of an anonymous struct have offsets within the outer one.
inline bool takes_none(constant Ctx *c, uint d) { return c->dcl_name[d] == NONE && c->kind[c->dcl_end[d]] == ':'; }
inline uint member_offset(constant Ctx *c, uint d) { return c->dcl_name[d] == NONE ? 0 : c->dcl_off[d]; }

static Level level(constant Ctx *c, uint ty, uint off, uint end) {
    Level l = {ty, off, 0, 1, end};
    uint k = rec_kind(c, ty);
    if (k == R_ARRAY) l.count = c->ty_n[ty - TY_REC]; // UNKNOWN has no limit
    else if (k == R_STRUCT || k == R_UNION) {
        uint b = ty - TY_REC;
        l.idx = c->kind[b] == '{' ? next_member(c, b, first_dcl(c, b)) : NONE;
        while (l.idx != NONE && takes_none(c, l.idx)) l.idx = next_member(c, b, l.idx + 1);
        l.count = NONE;
    }
    return l;
}
static void level_step(constant Ctx *c, Level *l) {
    uint k = rec_kind(c, l->ty);
    if (k == R_STRUCT || k == R_UNION) {
        do l->idx = k == R_UNION || l->idx == NONE ? NONE : next_member(c, l->ty - TY_REC, l->idx + 1);
        while (l->idx != NONE && takes_none(c, l->idx));
    } else l->idx++;
}

static bool text_array(constant Ctx *c, uint ty) {
    if (rec_kind(c, ty) != R_ARRAY) return false;
    uint t = c->ty_child[ty - TY_REC];
    return t == TY_CHAR || t == TY_UCHAR || t == TY_USHORT || t == TY_UINT; // what string literals consist of
}

// Is the initialiser at t, for an object of type ty, a flat list of numbers or pointers? See flat_clear.
static bool is_flat(constant Ctx *c, uint t, uint ty) {
    return c->kind[t] == '{' && c->bk[t] == B_INIT && !c->aux[t] && c->kind[t + 1] != '}' && rec_kind(c, ty) == R_ARRAY &&
           is_scalar(c->ty_child[ty - TY_REC]) && !(c->kind[t + 1] == T_STR && text_array(c, ty));
}

// Assigns every expression of an initialiser a type and an offset within the
// object. With `place` false it only counts the outermost elements.
typedef struct { Level s[16]; uint n, p, elements, chain; } Walk; // chain: inside designators like [1].x

static void walk_begin(constant Ctx *c, Walk *k, uint ty, uint p) {
    k->n = k->elements = k->chain = 0;
    if (c->kind[p] == '{') {
        k->s[k->n++] = level(c, ty, 0, c->match[p]);
        p++;
        if (text_array(c, ty) && c->kind[p] == T_STR) k->n = 0; // `{"text"}`
    }
    k->p = p;
}

static uint walk(constant Ctx *c, Work *w, Walk *q, uint ty, uint owner, bool place) {
    Level *s = q->s;
#define LEAF(root, t, at, bits) { if (place) { c->ini_ty[root] = t; c->ini_off[root] = at; c->ini_own[root] = owner; c->ini_bits[root] = bits; } }
#define STOP(at, code) { fail(c, at, code); return DONE; }
    if (q->n == 0) {
        uint root = c->eroot[init_end(c, q->p)];
        if (root == NONE) STOP(q->p, E_INIT)
        if (text_array(c, ty) && c->role[strip_groups(c, root)] == N_STR) {
            if (!typed(w, root)) return NEED;
            if (c->ty[root] != TY_NONE) q->elements = c->ty_n[c->ty[root] - TY_REC];
        }
        LEAF(root, ty, 0, 0)
        return DONE;
    }
    while (q->n) {
        uint p = q->p;
        Level *l = &s[q->n - 1];
        if (c->kind[p] == '}' && !q->chain) {
            bool braced = l->end == p;
            if (braced) p++;
            if (--q->n) {
                level_step(c, &s[q->n - 1]);
                if (braced && c->kind[p] == ',') p++;
            }
            q->p = p;
            continue;
        }
        uint k = rec_kind(c, l->ty);
        if (q->chain || ((c->kind[p] == '[' || c->kind[p] == '.') && c->role[p] == N_SEP)) { // one designator
            if (!q->chain) {
                while (s[q->n - 1].end == NONE) q->n--;
                q->chain = true;
                continue;
            }
            if (c->kind[p] == '[') {
                long v;
                if (k != R_ARRAY) STOP(p, E_INIT)
                if (int_constant(c, w, c->match[p], E_NOT_CONST, &v) == NEED) return NEED;
                if (v < 0 || v >= l->count) STOP(p, E_EXCESS)
                l->idx = v;
                p = c->match[p] + 1;
            } else {
                if (k != R_STRUCT && k != R_UNION) STOP(p, E_INIT)
                l->idx = find_member(c, l->ty - TY_REC, p + 1);
                if (l->idx == NONE) STOP(p + 1, E_MEMBER)
                p += 2;
            }
            if (k != R_ARRAY && c->enc[c->dcl_tok[l->idx]] != l->ty - TY_REC) { // in an anonymous member: enter that first
                uint b = c->enc[c->dcl_tok[l->idx]];
                while (c->enc[b] != l->ty - TY_REC) b = c->enc[b];
                l->idx = c->t2x[c->match[b] + 1];
                p -= 2;
            }
            q->chain = c->kind[p] != '=';
            q->p = p + !q->chain;
            if (!q->chain) continue;
            if (q->n == 16) STOP(p, E_TOO_COMPLEX)
            uint sub = k == R_ARRAY ? c->ty_child[l->ty - TY_REC] : c->dcl_type[l->idx];
            uint off = l->off + (k == R_ARRAY ? l->idx * size_of(c, sub) : member_offset(c, l->idx));
            if (q->n == 1) q->elements = max(q->elements, l->idx + 1);
            s[q->n++] = level(c, sub, off, NONE);
            continue;
        }
        uint sub = l->ty, off = l->off, bits = 0;
        if (l->count == NONE && k != R_ARRAY ? l->idx == NONE : l->idx >= l->count) {
            if (l->end != NONE) STOP(p, E_EXCESS)
            q->n--;
            level_step(c, &s[q->n - 1]);
            continue;
        }
        if (k == R_ARRAY) {
            sub = c->ty_child[l->ty - TY_REC];
            off += l->idx * size_of(c, sub);
        } else if (k == R_STRUCT || k == R_UNION) {
            sub = c->dcl_type[l->idx];
            off += member_offset(c, l->idx);
            bits = c->dcl_bits[l->idx];
        }
        bool group = rec_kind(c, sub) == R_ARRAY || is_struct(c, sub), text = text_array(c, sub);
        bool braced = c->kind[p] == '{', whole = braced;
        if (braced && !(text && c->kind[p + 1] == T_STR)) {
            if (q->n == 1) q->elements = max(q->elements, l->idx + 1);
            if (q->n == 16) STOP(p, E_TOO_COMPLEX)
            s[q->n++] = level(c, sub, off, c->match[p]);
            q->p = p + 1;
            continue;
        }
        uint end = init_end(c, p + braced), root = c->eroot[end];
        if (root == NONE) STOP(p, E_EXPR)
        if (text && c->role[strip_groups(c, root)] == N_STR) whole = true;
        else if (group && is_struct(c, sub)) {
            if (!typed(w, root)) return NEED;
            whole = c->ty[root] == sub;
        }
        if (q->n == 1) q->elements = max(q->elements, l->idx + 1);
        if (group && !whole) {
            if (q->n == 16) STOP(p, E_TOO_COMPLEX)
            s[q->n++] = level(c, sub, off, NONE);
            continue;
        }
        LEAF(root, sub, off, bits)
        if (braced) { // `{"text"}`: only the closing brace may follow
            if (c->kind[end] == ',') end++;
            if (c->kind[end] != '}') STOP(end, E_EXCESS)
            end++;
        }
        level_step(c, l);
        q->p = end + (c->kind[end] == ',');
    }
    return DONE;
}
