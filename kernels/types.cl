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

// Gives every initialising expression its place.
PASS(init_place, S_TOK) {
    uint k = c->kind[i], ty, p, owner;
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
    if (is_flat(c, p, ty)) return; // flat_place does it
    Work w = {NONE, NONE, 0};
    Walk q;
    walk_begin(c, &q, ty, p);
    walk(c, &w, &q, ty, owner, true);
}

// The same for flat lists. Every element is found by the ',' or '}' after it.
PASS(flat_place, S_TOK) {
    uint k = c->kind[i], open = k == ',' ? c->enc[i] : k == '}' ? c->match[i] : NONE, ty, owner;
    if (open == NONE || !open || c->kind[open] != '{' || c->bk[open] != B_INIT || c->aux[open] || (k == ',' && c->role[i] != N_SEP)) return;
    if (c->kind[open - 1] == '=' && c->role[open - 1] == N_SEP && c->eroot[open - 1] != NONE) {
        owner = c->eroot[open - 1];
        if (c->dcl_kind[owner] != D_VAR) return;
        ty = c->dcl_type[owner];
    } else if (c->kind[open - 1] == ')' && c->role[c->match[open - 1]] == N_LITERAL) {
        owner = SYM_STR | c->match[open - 1];
        ty = c->dcl_type[literal_dcl(c, c->match[open - 1])];
    } else return;
    if (!is_flat(c, open, ty) || size_of(c, ty) == UNKNOWN || (k == '}' && c->kind[i - 1] == ',')) return;
    uint root = c->eroot[i], at = c->elem[i] - c->elem[open], sub = c->ty_child[ty - TY_REC];
    if (root == NONE) { fail(c, i, E_EXPR); return; }
    if (at >= c->ty_n[ty - TY_REC]) { fail(c, c->lo[root], E_EXCESS); return; }
    c->ini_ty[root] = sub;
    c->ini_off[root] = at * size_of(c, sub);
    c->ini_own[root] = owner;
    c->ini_bits[root] = 0;
}

// Static objects need values known now.
PASS(init_check, S_EXPR) {
    uint t = c->ex_tok[i], ty = c->ini_ty[t], own = c->ini_own[t];
    if (ty == NONE || (own & SYM_STR) || !(has_storage(c, own) || (decl_flags(c, own) & DF_CONSTEXPR)) || rec_kind(c, ty) == R_ARRAY || c->ty[t] == TY_NONE) return;
    if (!is_scalar(ty) || !(is_num(c, t) || (c->cst[t] == C_ADDR && size_of(c, ty) == 8 && !is_float(ty)))) fail(c, c->lo[t], E_NOT_CONST);
}
