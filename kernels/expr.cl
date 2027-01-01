// Expression trees. Every operator or operand token is a node.
#include "program.h"

// ---- Roles -------------------------------------------------------------------

// True if the '[' or '.' at t starts or continues a designator like `[2].x`.
static bool designator(constant Ctx *c, uint t) {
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
static bool ends_operand(constant Ctx *c, uint t) {
    while (c->kind[t] == T_INC || c->kind[t] == T_DEC) { // postfix only if an operand precedes
        if (t == 0) return false;
        t--;
    }
    if (c->isdecl[t]) return false;
    uint k = c->kind[t];
    if (k == T_ID) return !c->lab[t] && !(t && c->kind[t - 1] == '.' && designator(c, t - 1));
    if (k == ']') return !designator(c, c->match[t]);
    if (k == T_NUM || k == T_STR || k == T_CHR || k == K_TRUE || k == K_FALSE || k == K_NULLPTR || k == K_VA) return true;
    uint m = c->match[t];
    if (k == ')') {
        if (c->pk[m] == P_CTRL) return false;
        return c->pk[m] != P_TYPE || (m && (c->kind[m - 1] == K_SIZEOF || c->kind[m - 1] == K_ALIGNOF));
    }
    return k == '}' && c->bk[m] == B_INIT && c->kind[m - 1] == ')';
}

// Position class of a token within its innermost bracket.
static bool in_expression(constant Ctx *c, uint t) {
    uint e = c->enc[t];
    if (c->isdecl[t]) return false;
    if (e == NONE) return true;
    if (c->kind[e] == '(') return c->pk[e] != P_PARAMS && c->pk[e] != P_TYPE;
    return true;
}

static uint role_of(constant Ctx *c, uint t) {
    uint k = c->kind[t], p = t ? c->kind[t - 1] : T_EOF, e = c->enc[t];
    if (!in_expression(c, t)) return k == ',' || k == ';' ? N_SEP : N_NONE;
    bool after = t && ends_operand(c, t - 1);
    switch (k) {
        case T_ID:
            if (c->lab[t]) return N_NONE;
            return p == '.' || p == T_ARROW ? N_NONE : N_ID;
        case K_VA: return N_ID;
        case K_GENERIC: return N_NONE; // its '(' is the node
        case T_NUM: case K_TRUE: case K_FALSE: case K_NULLPTR: return N_NUM;
        case T_CHR: return N_CHR;
        case T_STR: return p == T_STR ? N_NONE : N_STR; // the first string owns the rest
        case K_SIZEOF: case K_ALIGNOF: {
            bool type = c->kind[t + 1] == '(' && c->pk[t + 1] == P_TYPE && c->kind[c->match[t + 1] + 1] != '{';
            return type ? N_SIZEOF_TYPE : N_SIZEOF;
        }
        case '(':
            if (c->pk[t] == P_CTRL) return N_SEP;
            if (c->pk[t] == P_GENERIC) return N_GENERIC;
            if (c->pk[t] == P_TYPE) return c->kind[c->match[t] + 1] == '{' ? N_LITERAL : p == K_SIZEOF || p == K_ALIGNOF ? N_NONE : N_CAST;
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
        case ':': return c->lab[t] || p == K_DEFAULT || (e != NONE && c->bk[e] == B_STRUCT) ? N_SEP : N_COLON;
        case '=':
            if (e != NONE && (c->bk[e] == B_ENUM || (c->bk[e] == B_INIT && !after))) return N_SEP;
            return t && c->isdecl[t - 1] ? N_SEP : N_ASSIGN;
        case ',': // refined by ternary depth in ex_keys
            if (e != NONE && c->kind[e] == '(') return (e && c->kind[e - 1] == K_STATIC_ASSERT) || c->pk[e] == P_GENERIC ? N_SEP : N_COMMA;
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
    c->qual[i] = 0;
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

// The error for a token that cannot stand where it does, or NONE. Later passes rely on this: a
// stray `;` or keyword would send them to rows that do not exist, or round in circles.
static uint misplaced(constant Ctx *c, uint i) {
    uint k = c->kind[i], e = c->enc[i], p = i ? c->kind[i - 1] : T_EOF, b = e == NONE ? B_NONE : c->bk[e];
    if ((p == '.' || p == T_ARROW) && k != T_ID) return E_NAME;
    if (p == '(' && c->pk[i - 1] == P_PARAMS && k != ')' && k != T_ELLIPSIS && c->t2x[i] == NONE && !(k == K_VOID && c->kind[i + 1] == ')')) return E_TYPE;
    bool block = b == B_BLOCK || b == B_FUNC, init = b == B_INIT, paren = e != NONE && c->kind[e] == '(';
    switch (k) {
        case K_WHILE: if (c->aux[i] != NONE && c->kind[c->aux[i]] == K_DO) return NONE; // fall through
        case K_IF: case K_ELSE: case K_FOR: case K_DO: case K_SWITCH: case K_CASE: case K_DEFAULT:
        case K_RETURN: case K_BREAK: case K_CONTINUE: case K_GOTO:
            if (k == K_DEFAULT && paren && c->pk[e] == P_GENERIC && p == ',' && c->kind[i + 1] == ':') return NONE;
            return !c->stmt[i] ? (block ? E_SEMI : E_UNEXPECTED) : k == K_CASE && c->kind[i + 1] == ':' ? E_EXPR : NONE;
        case ';': return e == NONE || block || b == B_STRUCT || (paren && e && c->kind[e - 1] == K_FOR) ? NONE : E_UNEXPECTED;
        case ',': return paren && c->kind[i + 1] == ')' ? E_UNEXPECTED : NONE;
        case K_GENERIC: return c->kind[i + 1] != '(' || (i && ends_operand(c, i - 1)) ? E_UNEXPECTED : NONE;
        case '.': case '[': return c->role[i] != N_SEP || c->isdecl[i] || designator(c, i) ? NONE : E_EXPR;
        case T_ELLIPSIS: return paren && c->pk[e] == P_PARAMS && c->kind[i + 1] == ')' ? NONE : E_UNEXPECTED;
        case K_STATIC_ASSERT: return c->stmt[i] || p == ';' || p == '}' || p == T_EOF || (p == '{' && b == B_STRUCT) ? NONE : E_UNEXPECTED;
        case '{':
            if (c->bk[i] != B_INIT || init) return NONE;
            return (p == '=' && c->role[i - 1] == N_SEP) || (p == ')' && c->role[c->match[i - 1]] == N_LITERAL) ? NONE : E_UNEXPECTED;
        case K_VOID: if (paren && p == '(' && c->kind[i + 1] == ')') return NONE; // no parameters
    }
    return is_decl_word(k) && !c->isdecl[i] ? E_UNEXPECTED : NONE;
}

PASS(ex_closers, S_TOK) {
    uint wrong = misplaced(c, i);
    if (wrong != NONE) fail(c, i, wrong);
    if (!is_close(c->kind[i]) || !i) return;
    uint q = c->role[i - 1], m = c->match[i], r = c->role[m];
    bool cast = c->kind[i - 1] == ')' && c->role[c->match[i - 1]] == N_CAST; // without an operand
    if (is_infix(q) || is_prefix(q) || cast) fail(c, i, E_EXPR);
    else if (m == i - 1 && (r == N_GROUP || r == N_GENERIC || r == N_INDEX || (c->pk[m] == P_CTRL))) fail(c, i, E_EXPR);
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
    c->lo[i] = r == N_GENERIC ? i - 1 : is_atom(r) || is_prefix(r) ? i : L + 1; // NONE + 1 == 0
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
        c->t1[i] = c->enc[i] == NONE || c->pk[c->enc[i]] != P_GENERIC; // _Generic types its own parts
        if (c->hi[i] + 1 < COUNT(c->st, S_TOK)) c->eroot[c->hi[i] + 1] = i;
    } else if (i < P) c->lc[P] = i;
    else c->rc[P] = i;
}

// A walk through an initialiser takes one work-item about 2 us per element, too long for a large
// table. Flat ones, with neither inner braces nor designators, can do without: a scan over
// commas numbers their elements. aux of an initialiser's `{` is 1 if it is not flat.
inline bool in_list(constant Ctx *c, uint t) { uint e = c->enc[t]; return e != NONE && c->kind[e] == '{' && c->bk[e] == B_INIT; }
PASS(flat_clear, S_TOK) {
    uint k = c->kind[i];
    c->t0[i] = k == ',' && c->role[i] == N_SEP && in_list(c, i);
    if (k == '{' && c->bk[i] == B_INIT) c->aux[i] = 0;
}
PASS(flat_mark, S_TOK) {
    uint k = c->kind[i];
    if ((k == '{' || ((k == '.' || k == '[') && c->role[i] == N_SEP)) && in_list(c, i)) c->aux[c->enc[i]] = 1;
}

// Lets `=` find the variable it initialises.
PASS(init_vars, S_DCL) {
    uint e = c->dcl_end[i];
    if (c->kind[e] == '=' && c->dcl_kind[i] != D_ENUMC) c->eroot[e] = i;
    if (c->dcl_kind[i] == D_FUNC && c->kind[e] == '{') c->fn_dcl[c->fn[e]] = i;
}
