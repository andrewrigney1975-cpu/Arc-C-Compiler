// Types of expressions, and where initialising values go.
#include "init.h"

PASS(ex_types, S_EXPR) { type_expr(c, c->ex_tok[i]); }

// Applies what the surrounding statement needs from a whole expression.
static void type_context(constant Ctx *c, uint root) {
    if (c->lo[root] && c->kind[c->lo[root] - 1] == K_CASE) {
        if (!is_num(c, root) || !is_int(c->ty[root])) fail(c, c->lo[root], E_NOT_CONST);
        return;
    }
    if (c->lo[root] > 1 && (c->kind[c->lo[root] - 2] == K_TYPEOF || c->kind[c->lo[root] - 2] == K_TYPEOF_UNQUAL || c->kind[c->lo[root] - 2] == K_BITINT)) {
        for (uint i = c->lo[root]; i <= c->hi[root]; i++) c->use[i] = NONE; // it is not evaluated, so its names need no definition
        return;
    }
    uint before = c->lo[root] ? c->lo[root] - 1 : 0, k = c->kind[before], got = value_type(c, root);
    uint after = c->hi[root] + 1, want = c->ini_ty[root];
    if (want != NONE) {
        if (rec_kind(c, want) != R_ARRAY) { convert(c, root, want, before); return; }
        uint s = strip_groups(c, root);
        if (c->role[s] != N_STR || plain_char(c->ty_child[c->ty[s] - TY_REC]) != plain_char(c->ty_child[want - TY_REC])) fail(c, before + 1, E_INIT);
        else if (c->ty_n[s] > c->ty_n[want - TY_REC] + 1) fail(c, before + 1, E_EXCESS);
        return;
    }
    if (k == K_RETURN) {
        uint f = c->fn[before] - 1, ret = c->ty_child[c->dcl_type[c->fn_dcl[f]] - TY_REC];
        if (ret == TY_VOID && got != TY_VOID) fail(c, before, E_RETURN);
        else convert(c, root, ret, before);
    } else if (k == '(' && c->pk[before] == P_CTRL && c->kind[before - 1] != K_FOR) {
        uint q = c->kind[before - 1];
        if (q == K_STATIC_ASSERT || q == K_ALIGNAS) {
            if (!is_num(c, root) || !is_int(c->ty[root])) fail(c, before + 1, E_NOT_CONST);
            else if (q == K_STATIC_ASSERT && !c->cval[root]) fail(c, c->kind[after] == ',' ? after + 1 : before - 1, c->kind[after] == ',' ? E_ASSERT_TEXT : E_ASSERT);
            return;
        }
        if (c->kind[before - 1] == K_SWITCH) {
            if (!is_int(got)) fail(c, before + 1, E_OPERANDS);
            else convert(c, root, promote(got), before);
        } else if (!is_scalar(got)) fail(c, before + 1, E_OPERANDS);
    } else if (k == ';' && c->enc[before] != NONE && c->kind[c->enc[before]] == '(' && c->kind[after] == ';') {
        if (!is_scalar(got)) fail(c, before + 1, E_OPERANDS);
    }
}

PASS(ex_context, S_EXPR) {
    uint root = c->ex_tok[i];
    if (c->ty[root] != TY_NONE) type_context(c, root);
}

// Gives every initialising expression its place. Pass 0 starts at the variables and compound literals, and leaves big lists
// to the next pass. Odd passes look at those lists, and even ones place their elements, each with a work-item of its own.
// Big lists inside them wait for the next odd pass. In the last passes there is no next one, so one walk goes through all.
#define LAST_LIST_PASS 7 // src/compile.rs runs one more
PASS(init_place, S_TOK) {
    uint k = c->kind[i], ty, owner;
    Work w = {NONE, NONE, 0};
    Walk q;
    if (!arg) {
        uint p;
        if (k == '=' && c->role[i] == N_SEP && c->eroot[i] != NONE) {
            uint d = c->eroot[i];
            if (c->dcl_kind[d] != D_VAR) { fail(c, i, E_UNEXPECTED); return; }
            if (size_of(c, c->dcl_type[d]) == UNKNOWN) { fail(c, c->dcl_name[d], E_INCOMPLETE); return; }
            ty = c->dcl_type[d];
            p = i + 1;
            owner = d;
        } else if (c->role[i] == N_LITERAL) {
            ty = c->dcl_type[literal_dcl(c, i)];
            if (!c->fn[i] || c->func_tok[c->fn[i] - 1] > i || c->match[c->func_tok[c->fn[i] - 1]] < i) { fail(c, i, E_UNSUPPORTED); return; }
            if (size_of(c, ty) == UNKNOWN) return;
            p = c->match[i] + 1;
            owner = SYM_STR | i;
        } else return;
        if (big_list(c, p)) { hand_over(c, p, ty, 0, owner, 1); return; }
        walk_begin(c, &q, ty, 0, p);
    } else if (arg & 1) {
        if (!is_list(c, i) || c->ini_ty[i] == NONE || c->ini_bits[i] != arg) return;
        ty = c->ini_ty[i];
        owner = c->ini_own[i];
        uint each, how = spread(c, i, ty, !(owner & SYM_STR) && has_storage(c, owner), q.s, &each);
        if (how) {
            c->aux2[i] = how == GROUP ? GROUP | each << 2 : how;
            c->ini_bits[i] = arg + 1;
            return;
        }
        walk_begin(c, &q, ty, c->ini_off[i], i);
    } else {
        uint list = element_of(c, i);
        if (list == NONE || c->ini_ty[list] == NONE || c->ini_bits[list] != arg) return;
        ty = c->ini_ty[list];
        owner = c->ini_own[list];
        uint off = c->ini_off[list], look = c->aux[list], how = c->aux2[list] & 3, each = c->aux2[list] >> 2, count = c->ty_n[ty - TY_REC];
        uint row = has_rows(look) ? row_of(c, i) : 0, at = has_rows(look) ? c->el_ord0[row] : c->elem[i] - c->elem[list];
        if (how == FLAT) {
            uint root = c->eroot[init_end(c, i)], sub = c->ty_child[ty - TY_REC];
            if (!((look & HAS_TEXT) && text_array(c, sub))) while (rec_kind(c, sub) == R_ARRAY) sub = c->ty_child[sub - TY_REC];
            uint size = size_of(c, sub);
            if (root == NONE) fail(c, i, E_EXPR);
            else if ((ulong)at * size >= size_of(c, ty)) fail(c, i, E_EXCESS);
            else {
                c->ini_ty[root] = sub;
                c->ini_off[root] = off + at * size;
                c->ini_own[root] = owner;
                c->ini_bits[root] = 0;
            }
            return;
        }
        if (how == GROUP) {
            if (at % each) return;
            at /= each;
        } else {
            uint head = c->el_link0[row], t = c->el_tok[head];
            if (head != row && c->kind[t] == '[' && c->role[t] == N_SEP) { // counts from a designator, which reports its own mistakes
                uint root = c->eroot[c->match[t]];
                if (root == NONE || !is_num(c, root) || c->cval[root] >= count) return;
                at += (uint)c->cval[root];
            }
        }
        if (at >= count) { fail(c, i, E_EXCESS); return; }
        walk_begin(c, &q, ty, off, list);
        q.n = 1;
        q.s[0].ty = ty;
        q.s[0].off = off;
        q.s[0].idx = at;
        q.s[0].count = count;
        q.s[0].end = c->match[list];
        q.p = q.start = i;
    }
    uint later = (arg + 1) | 1;
    q.later = later <= LAST_LIST_PASS ? later : 0;
    walk(c, &w, &q, ty, owner, true);
}

// Static objects need values known now.
PASS(init_check, S_EXPR) {
    uint t = c->ex_tok[i], ty = c->ini_ty[t], own = c->ini_own[t];
    if (ty == NONE || (own & SYM_STR) || !(has_storage(c, own) || (decl_flags(c, own) & DF_CONSTEXPR)) || rec_kind(c, ty) == R_ARRAY || c->ty[t] == TY_NONE) return;
    if (!is_scalar(ty) || !(is_num(c, t) || (c->cst[t] == C_ADDR && size_of(c, ty) == 8 && !is_float(ty)))) fail(c, c->lo[t], E_NOT_CONST);
}
