// Brackets, statements, declarations, and names.
#include "program.h"

// ---- Minimum trees -----------------------------------------------------------
// arg: level | source << 4. Sources: 0 depth, 1 key, 2 inverted scope ends, 3 conditional directives.
kernel __attribute__((reqd_work_group_size(WG, 1, 1))) __attribute__((intel_reqd_sub_group_size(SG)))
void tree_build(global const Ctx *C, uint arg) {
    Ctx c = *C;
    uint level = arg & 15, source = arg >> 4, slot = source == 2 ? S_DCL : source == 3 ? S_DIR : S_TOK;
    global const uint *key = source == 0 ? c.depth : source == 1 ? c.key : source == 2 ? c.sy_inv : c.dir_key;
    global uint *tree = source == 2 ? c.tree2 : source == 3 ? c.tree3 : c.tree;
    Mins m = {key, tree, COUNT(c.st, slot), c.st[ST_CAP + slot]};
    uint i = get_global_id(0);
    if (m.n == 0 || i > (m.n - 1) >> (4 * level)) return;
    uint least = NONE;
    for (uint j = i * 16; j < i * 16 + 16; j++) least = min(least, min_at(&m, level - 1, j));
    tree[tree_level(m.cap, level) + i] = least;
}

// ---- Brackets ----------------------------------------------------------------
#define DEPTH_BIAS 0x4000

PASS(br_flag, S_TOK) {
    uint k = c->kind[i];
    c->t0[i] = is_open(k) ? 1 : is_close(k) ? NONE : 0; // NONE is -1
    c->t1[i] = is_open(k) || is_close(k);
    c->t2[i] = i;
    c->match[i] = NONE;
    if (k == T_BAD) fail(c, i, E_UNEXPECTED);
}

// Opening and closing brackets both get the depth outside them.
PASS(br_depth, S_TOK) { c->depth[i] += DEPTH_BIAS - is_close(c->kind[i]); }
PASS(br_key, S_BRK) { c->br_key[i] = c->depth[c->br_tok[i]]; }

// After a stable sort by depth, partners are neighbours.
PASS(br_pair, S_BRK) {
    uint t = c->br_tok[i], k = c->kind[t], n = COUNT(c->st, S_BRK);
    uint other = is_open(k) ? (i + 1 < n ? c->br_tok[i + 1] : NONE) : (i ? c->br_tok[i - 1] : NONE);
    uint unit = unit_of(c, t);
    if (other != NONE && (c->depth[other] != c->depth[t] || unit_of(c, other) != unit)) other = NONE;
    if (is_open(k)) {
        uint want = k == '(' ? ')' : k + 2;
        if (other != NONE && c->kind[other] == want) { c->match[t] = other; c->match[other] = t; return; }
        if (other == NONE || is_open(c->kind[other])) { // never closed: report at the end of the file
            other = t;
            while (c->kind[other] != T_EOF) other++;
        }
        fail(c, other, k == '(' ? E_RPAREN : k == '[' ? E_RBRACKET : E_RBRACE);
    } else if (other == NONE || is_close(c->kind[other])) fail(c, t, E_UNEXPECTED);
}

PASS(find_enclosing, S_TOK) {
    Mins m = token_mins(c, c->depth);
    c->enc[i] = c->depth[i] > DEPTH_BIAS ? smaller_left(&m, i, c->depth[i]) : NONE;
}

static uint brace_kind(constant Ctx *c, uint t) {
    while (t && c->kind[t - 1] == '{') t--; // `{{` nests the same kind of brace
    if (t == 0) return B_NONE;
    uint p = t - 1, k = c->kind[p];
    if (k == '=' || k == ',') return B_INIT;
    if (k == K_STRUCT || k == K_UNION) return B_STRUCT;
    if (k == K_ENUM) return B_ENUM;
    if (k == T_ID || is_type_word(k) || is_qualifier(k)) { // `enum name : type {`
        uint q = p;
        while (q && (c->kind[q] == T_ID || is_type_word(c->kind[q]) || is_qualifier(c->kind[q]))) q--;
        if (q && c->kind[q] == ':' && c->link[L_STD] == STD_C23 && (c->kind[q - 1] == K_ENUM || (q > 1 && c->kind[q - 2] == K_ENUM))) return B_ENUM;
    }
    if (k == T_ID && p) {
        uint q = c->kind[p - 1];
        return q == K_STRUCT || q == K_UNION ? B_STRUCT : q == K_ENUM ? B_ENUM : B_NONE;
    }
    if (k == ')') {
        uint m = c->match[p], q = m ? c->kind[m - 1] : 0;
        if (q == K_IF || q == K_WHILE || q == K_FOR || q == K_SWITCH) return B_BLOCK;
        return c->enc[t] == NONE && (q == T_ID || q == ')') ? B_FUNC : B_INIT;
    }
    if (k == ';' || k == '}' || k == ':' || k == K_ELSE || k == K_DO) return c->enc[t] == NONE ? B_NONE : B_BLOCK;
    return B_NONE;
}

PASS(brace_kinds, S_TOK) {
    uint k = c->kind[i] == '{' ? brace_kind(c, i) : B_NONE;
    if (c->kind[i] == '{' && k == B_NONE) fail(c, i, E_UNEXPECTED);
    if (k == B_FUNC && c->kind[i - 1] == '{') { k = B_BLOCK; } // `f() {{`
    c->bk[i] = k;
    c->t1[i] = k == B_FUNC;
    c->t2[i] = i;
    c->stmt[i] = 0;
    c->lab[i] = 0;
    c->up[i] = c->aux[i] = c->aux2[i] = c->st_end[i] = c->end_in[i] = NONE;
}
// fn[t] - 1 is the function containing token t (only meaningful inside one).

// ---- Statements --------------------------------------------------------------
// Walks one function body. Open statements form a stack linked through up[].
//   st_end[s]  last token of statement s
//   aux[]      if -> else, else -> if, do -> closing while and back,
//              break/continue/case/default -> their loop or switch,
//              for -> first semicolon (and aux2 -> second)
//   lab[]      1 on labels and on the colons of labels and cases
//   end_in[p]  innermost statement ending at token p

static uint skip_to(constant Ctx *c, uint t, uint want) {
    for (;; t++) {
        uint k = c->kind[t];
        if (k == want) return t;
        if (is_open(k)) t = c->match[t];
        else if (k == ';' || is_close(k) || k == T_EOF) return t;
    }
}

PASS(statements, S_FUNC) {
    uint labels = NONE;
    c->fn_labels[i] = NONE;
    uint body = c->func_tok[i], t = body + 1, top = NONE, end;
#define PUSH(s) { c->up[s] = top; top = s; }
#define NEED(at, k, err) if (c->kind[at] != (k)) { fail(c, at, err); return; }
    for (;;) {
        uint k = c->kind[t];
        c->stmt[t] = 1;
        switch (k) {
            case '{':
                PUSH(t)
                t++;
                continue;
            case '}':
                if (top == NONE) { c->fn_labels[i] = labels; return; }
                if (c->kind[top] != '{') { fail(c, t, E_UNEXPECTED); return; }
                end = t;
                break;
            case K_IF: case K_WHILE: case K_SWITCH: case K_FOR:
                NEED(t + 1, '(', E_LPAREN)
                if (k == K_FOR) {
                    uint a = skip_to(c, t + 2, ';');
                    NEED(a, ';', E_SEMI)
                    uint b = skip_to(c, a + 1, ';');
                    NEED(b, ';', E_SEMI)
                    uint e = skip_to(c, b + 1, ')');
                    NEED(e, ')', E_RPAREN)
                    c->aux[t] = a;
                    c->aux2[t] = b;
                }
                PUSH(t)
                t = c->match[t + 1] + 1;
                continue;
            case K_DO:
                PUSH(t)
                t++;
                continue;
            case K_CASE: case K_DEFAULT: {
                uint s = top;
                while (s != NONE && c->kind[s] != K_SWITCH) s = c->up[s];
                if (s == NONE) { fail(c, t, E_BREAK); return; }
                c->aux[t] = s; // the switch keeps a list of its labels: aux2[switch] is the last,
                c->aux2[t] = c->aux2[s]; // aux2[label] the one before
                c->aux2[s] = t;
                uint at = t + 1;
                for (;; at++) { // the colon after any complete ?: pairs
                    at = skip_to(c, at, ':');
                    NEED(at, ':', E_COLON)
                    uint asks = 0, colons = 0;
                    for (uint j = t + 1; j < at; j++) {
                        if (is_open(c->kind[j])) j = c->match[j];
                        else { asks += c->kind[j] == '?'; colons += c->kind[j] == ':'; }
                    }
                    if (asks == colons) break;
                }
                c->lab[at] = 1;
                c->up[t] = at;
                t = at + 1;
                continue;
            }
            case T_ID:
                if (c->kind[t + 1] == ':') {
                    c->lab[t] = c->lab[t + 1] = 1;
                    c->aux2[t] = labels; // list of the function's labels
                    labels = t;
                    t += 2;
                    continue;
                }
                end = skip_to(c, t, ';');
                NEED(end, ';', E_SEMI)
                break;
            case K_BREAK: case K_CONTINUE: {
                uint s = top;
                while (s != NONE && c->kind[s] != K_WHILE && c->kind[s] != K_FOR && c->kind[s] != K_DO &&
                       (k == K_CONTINUE || c->kind[s] != K_SWITCH)) s = c->up[s];
                if (s == NONE) { fail(c, t, E_BREAK); return; }
                c->aux[t] = s;
                end = t + 1;
                NEED(end, ';', E_SEMI)
                break;
            }
            case K_GOTO:
                NEED(t + 1, T_ID, E_NAME)
                c->lab[t + 1] = 1;
                end = t + 2;
                NEED(end, ';', E_SEMI)
                break;
            case K_ELSE: fail(c, t, E_UNEXPECTED); return;
            default:
                end = skip_to(c, t, ';');
                NEED(end, ';', E_SEMI)
        }
        // A statement ends at `end`; close every statement that ends with it.
        for (bool block = k == '}';;) {
            if (top == NONE) break;
            uint s = top, sk = c->kind[s];
            if (sk == '{') {
                if (!block) break;
                block = false;
            } else if (sk == K_IF && c->aux[s] == NONE && c->kind[end + 1] == K_ELSE) {
                c->aux[s] = end + 1;
                c->aux[end + 1] = s;
                c->stmt[end + 1] = 1;
                end++;
                break;
            } else if (sk == K_DO) {
                uint w = end + 1;
                NEED(w, K_WHILE, E_WHILE)
                NEED(w + 1, '(', E_LPAREN)
                c->aux[s] = w;
                c->aux[w] = s;
                end = c->match[w + 1] + 1;
                NEED(end, ';', E_SEMI)
            }
            c->st_end[s] = end;
            if (c->end_in[end] == NONE) c->end_in[end] = s;
            top = c->up[s];
        }
        t = end + 1;
    }
}

PASS(gotos, S_TOK) {
    if (!c->lab[i] || c->kind[i] != T_ID) return;
    bool jump = c->kind[i - 1] == K_GOTO;
    uint l = jump ? c->fn_labels[c->fn[i] - 1] : c->aux2[i];
    while (l != NONE && c->val[l] != c->val[i]) l = c->aux2[l];
    if (jump && l == NONE) fail(c, i, E_LABEL);
    else if (jump) c->aux[i - 1] = l + 1; // its colon
    else if (l != NONE) fail(c, i, E_REDEFINED);
}

// ---- Declarations ------------------------------------------------------------
// This runs twice. Phase 0 knows only keywords, which is enough to find every
// typedef. Phase 1 can then tell `T * x;` from a multiplication.

static bool names_type(constant Ctx *c, uint t, uint phase) {
    if (is_type_word(c->kind[t]) || is_qualifier(c->kind[t])) return true;
    if (c->kind[t] != T_ID || !phase) return false;
    uint d = lookup(c, c->val[t], t);
    return d != NONE && c->dcl_kind[d] == D_TYPEDEF;
}

static uint paren_kind(constant Ctx *c, uint t, uint phase) {
    uint q = t ? c->kind[t - 1] : 0, first = t + 1, k = c->kind[first];
    if (q == K_IF || q == K_WHILE || q == K_FOR || q == K_SWITCH || q == K_STATIC_ASSERT) return P_CTRL;
    if (q == K_GENERIC) return P_GENERIC;
    if (q == K_BITINT) return P_CTRL;
    if (q == K_TYPEOF || q == K_TYPEOF_UNQUAL) return names_type(c, first, phase) ? P_TYPE : P_CTRL;
    if (k == ')') return P_NONE; // a call or an empty parameter list
    if (q == ')' && c->match[t - 1] != NONE) {
        // `(*f)(int)` has parameters, `(int)(char)x` is two casts.
        uint m = c->match[t - 1], b = m ? c->kind[m - 1] : 0;
        if (names_type(c, m + 1, phase) || b == K_IF || b == K_WHILE || b == K_FOR || b == K_SWITCH || b == K_TYPEOF || b == K_TYPEOF_UNQUAL || b == K_BITINT) q = 0;
        if (c->enc[t] == NONE && q == ')') return P_PARAMS;
    }
    bool type = names_type(c, first, phase) || is_storage(k);
    if (q == T_ID && c->enc[t] == NONE) return k == '*' || k == '(' ? P_NONE : P_PARAMS; // not in `T (*p)(int)`
    if (q == T_ID || q == ')' || (q != K_SIZEOF && is_type_word(q))) return type || k == T_ELLIPSIS ? P_PARAMS : P_NONE;
    return type ? P_TYPE : q == K_ALIGNAS ? P_CTRL : P_NONE;
}

static bool decl_start(constant Ctx *c, uint t, uint phase, uint *flags) {
    uint k = c->kind[t], e = c->enc[t], p = t ? c->kind[t - 1] : T_EOF;
    *flags = 0;
    if (k == T_EOF || k == ';' || is_close(k) || k == K_STATIC_ASSERT) return false;
    if (e == NONE) {
        *flags = DF_FILE;
        return p == T_EOF || p == ';' || (p == '}' && c->bk[c->match[t - 1]] == B_FUNC);
    }
    if (c->kind[e] == '(') {
        uint pk = c->pk[e];
        if (pk == P_PARAMS) {
            *flags = DF_PARAM;
            return k != T_ELLIPSIS && (p == ',' || t == e + 1) && !(k == K_VOID && t == e + 1 && c->kind[t + 1] == ')');
        }
        if (pk == P_GENERIC) { *flags = DF_ABSTRACT; return p == ',' && k != K_DEFAULT; }
        if (pk == P_TYPE) { *flags = DF_ABSTRACT; return t == e + 1; }
        if (!(pk == P_CTRL && t == e + 1 && e && c->kind[e - 1] == K_FOR)) return false;
    } else if (c->bk[e] == B_STRUCT) {
        *flags = DF_MEMBER;
        return p == ';' || t == e + 1;
    } else if (!c->stmt[t]) return false;
    if (is_decl_word(k)) return true;
    if (k != T_ID || c->lab[t]) return false;
    uint next = c->kind[t + 1];
    if (next == T_ID) return true; // two names in a row can only be a declaration
    return (next == '*' || next == '(' || is_qualifier(next) || next == ';') && names_type(c, t, phase);
}

PASS(paren_kinds, S_TOK) { c->pk[i] = c->kind[i] == '(' ? paren_kind(c, i, arg) : P_NONE; }

PASS(ds_flag, S_TOK) {
    uint flags, e = c->enc[i], k = c->kind[i];
    c->t1[i] = decl_start(c, i, arg, &flags);
    c->t2[i] = i;
    // Enumerators declare a name without a declaration of their own.
    c->t3[i] = k == T_ID && e != NONE && c->bk[e] == B_ENUM && (c->kind[i - 1] == ',' || i == e + 1);
    c->isdecl[i] = c->t3[i];
    if (k == T_STR && e != NONE && e && c->kind[e - 1] == K_STATIC_ASSERT) { // its message is no expression
        uint p = i;
        while (c->kind[p - 1] == T_STR) p--;
        c->isdecl[i] = c->kind[p - 1] == ',';
    }
    c->t2x[i] = c->use[i] = NONE;
    c->ty_kind[i] = R_NOTHING;
    c->ty_n[i] = UNKNOWN;
}

static uint basic_type(uint seen, uint longs) {
#define SEEN(b) (seen & (b))
    enum { VOID = 1, CHAR = 2, SHORT = 4, INT = 8, FLOAT = 16, DOUBLE = 32, SIGNED = 64, UNSIGNED = 128, BOOL = 256 };
    uint u = SEEN(UNSIGNED) ? 1 : 0;
    if (longs > 2) return TY_NONE;
    if (SEEN(DOUBLE)) return seen == DOUBLE && longs < 2 ? (longs ? TY_LDOUBLE : TY_DOUBLE) : TY_NONE;
    if (SEEN(VOID | FLOAT | BOOL)) return longs ? TY_NONE : seen == VOID ? TY_VOID : seen == FLOAT ? TY_FLOAT : seen == BOOL ? TY_BOOL : TY_NONE;
    if (SEEN(SIGNED) && u) return TY_NONE;
    if (SEEN(CHAR)) return SEEN(SHORT | INT) || longs ? TY_NONE : TY_CHAR + u;
    if (SEEN(SHORT)) return longs ? TY_NONE : TY_SHORT + u;
    return (longs == 2 ? TY_LLONG : longs ? TY_LONG : TY_INT) + u;
}

static uint type_bit(uint k) {
    switch (k) {
        case K_VOID: return 1;
        case K_CHAR: return 2;
        case K_SHORT: return 4;
        case K_INT: return 8;
        case K_FLOAT: return 16;
        case K_DOUBLE: return 32;
        case K_SIGNED: return 64;
        case K_UNSIGNED: return 128;
        case K_BOOL: return 256;
    }
    return 0;
}

// Reads declaration specifiers, then marks where each declarator starts.
PASS(ds_walk, S_DS) {
    uint s = c->ds_tok[i], t = s, flags = 0, seen = 0, longs = 0, base = NONE;
    uint ctx, word = NONE, bits = NONE; // the `auto`, and the '(' of _BitInt
    decl_start(c, s, arg, &ctx);
    c->t2x[s] = i;
    c->ds_ref[i] = NONE;
    for (;; t++) {
        uint k = c->kind[t], bit = 0;
        if (k == K_ALIGNAS) {
            flags |= DF_ALIGNED;
            if (c->kind[t + 1] != '(') { fail(c, t + 1, E_LPAREN); return; }
            c->isdecl[t++] = 1;
            uint close = c->match[t];
            if (c->pk[t] == P_TYPE) c->isdecl[t] = c->isdecl[close] = 1;
            t = close;
            continue;
        }
        if (base == NONE && !longs && (k == K_BITINT ? !seen || seen == 64 || seen == 128 : (k == K_TYPEOF || k == K_TYPEOF_UNQUAL) && !seen)) {
            if (c->kind[t + 1] != '(') { fail(c, t + 1, E_LPAREN); return; }
            c->isdecl[t++] = 1;
            uint close = c->match[t];
            if (close == t + 1) { fail(c, close, E_EXPR); return; }
            if (c->pk[t] == P_TYPE) c->isdecl[t] = c->isdecl[close] = 1;
            base = TY_REC + t; // stands for the type until `resolve` knows it
            c->ty_kind[t] = R_TYPEOF;
            if (k == K_BITINT) bits = t;
            t = close;
            continue;
        }
        if (k == K_AUTO) word = t;
        if (k == K_CONST) flags |= DF_CONST;
        else if (k == K_VOLATILE) flags |= DF_VOLATILE;
        else if (is_qualifier(k) || k == K_INLINE || k == K_AUTO || k == K_REGISTER || k == K_NORETURN) {}
        else if (k == K_TYPEDEF) flags |= DF_TYPEDEF;
        else if (k == K_CONSTEXPR) flags |= DF_CONSTEXPR | DF_CONST | (ctx & DF_FILE ? DF_STATIC : 0);
        else if (k == K_EXTERN) flags |= DF_EXTERN;
        else if (k == K_STATIC) flags |= DF_STATIC;
        else if (type_bit(k)) bit = type_bit(k);
        else if (k == K_LONG) longs++;
        else if (k == K_COMPLEX || k == K_IMAGINARY) { fail(c, t, E_UNSUPPORTED); return; }
        else if ((k == K_STRUCT || k == K_UNION || k == K_ENUM) && base == NONE && !seen && !longs) {
            c->isdecl[t] = 1;
            c->ds_ref[i] = t;
            base = k == K_ENUM ? TY_INT : TY_REC + t;
            uint tag = t, under = TY_INT;
            if (k != K_ENUM) c->ty_kind[t] = R_TAG; // resolved once tags are known
            else if (c->link[L_STD] == STD_C23) { c->ty_kind[t] = R_TAG; base = TY_REC + t; }
            if (c->kind[t + 1] == T_ID) {
                c->isdecl[++t] = 1;
                // Bodies and `struct S;` declare the tag. Other mentions only use it.
                if (c->kind[t + 1] == '{' || (c->kind[t + 1] == ';' && t == s + 1)) c->t3[t] = 1;
            }
            uint name = t, first = c->kind[t + 1] == ':' ? c->kind[t + 2] : 0;
            if (k == K_ENUM && c->link[L_STD] == STD_C23 && (is_type_word(first) || is_qualifier(first) || (first == T_ID && (c->kind[t + 3] == '{' || !(ctx & DF_MEMBER))))) {
                uint some = 0, l = 0; // the type it is stored as
                under = TY_NONE;
                for (c->isdecl[++t] = 1;; t++) {
                    uint q = c->kind[t + 1], one = type_bit(q);
                    if (q == K_LONG) l++;
                    else if (q == T_ID && !some && !l && under == TY_NONE) { under = TY_REC + t + 1; c->ty_kind[t + 1] = R_ALIAS; }
                    else if (one && !(some & one) && under == TY_NONE) some |= one;
                    else if (!is_qualifier(q)) break;
                    c->isdecl[t + 1] = 1;
                }
                if (under == TY_NONE && (some || l)) under = basic_type(some, l);
                if (under < TY_REC && !is_int(under)) { fail(c, t + 1, E_TYPE); return; }
                if (c->kind[name] == T_ID && (c->kind[t + 1] == '{' || c->kind[t + 1] == ';')) c->t3[name] = 1;
                c->ty_child[tag] = under;
                c->ty_n[tag] = 1; // marks that it was chosen
            }
            if (k == K_ENUM && c->kind[t + 1] == '{') c->ty_child[t + 1] = under;
            if (k != K_ENUM && c->kind[t + 1] == '{') c->ty_kind[t + 1] = k == K_STRUCT ? R_STRUCT : R_UNION;
            if (c->kind[t + 1] == '{') { t = c->match[t + 1]; c->isdecl[c->match[t]] = 1; }
            else if (c->kind[name] != T_ID) { fail(c, t + 1, E_NAME); return; }
        } else if (k == T_ID && base == NONE && !seen && !longs && !(word != NONE && c->kind[t + 1] == '=')) { // not the x of `auto x = 1`
            c->ds_ref[i] = t;
            base = TY_REC + t; // an alias record, filled in once names are known
            c->ty_kind[t] = R_ALIAS;
        } else break;
        if (bit) {
            if ((seen & bit) || (base != NONE && !(bits != NONE && !seen && (bit == 64 || bit == 128)))) { fail(c, t, E_UNEXPECTED); return; }
            seen |= bit;
        }
        c->isdecl[t] = 1;
    }
    if (seen == (2 | 64)) flags |= DF_SCHAR;
    if (bits != NONE) c->ty_child[bits] = seen == 128; // `resolve` works out the width
    if (base == NONE && !seen && !longs && word != NONE && c->link[L_STD] == STD_C23 && !(ctx & (DF_PARAM | DF_ABSTRACT | DF_MEMBER))) {
        base = TY_REC + word;
        c->ty_kind[word] = R_TYPEOF;
        c->t2x[word] = i;
        flags |= DF_AUTO;
    }
    if (base == NONE) base = seen || longs ? basic_type(seen, longs) : TY_NONE;
    if (base == TY_NONE) { fail(c, t, E_TYPE); return; }
    c->ds_end[i] = t;
    c->ds_flags[i] = flags | ctx;
    c->ds_base[i] = base;
    if (ctx & (DF_PARAM | DF_ABSTRACT)) { c->t3[t] = 1; c->t2x[t] = i; return; }
    if (c->kind[t] == ';') { // declares only a tag, or an anonymous member
        uint r = c->ds_ref[i];
        if (r != NONE && c->kind[t - 1] == '}' && is_anonymous(c, c->match[t - 1])) { c->t3[t] = 1; c->t2x[t] = i; }
        return;
    }
    for (;;) {
        uint first = c->kind[t];
        if (first != T_ID && first != '*' && first != '(' && !(first == ':' && (ctx & DF_MEMBER))) { fail(c, t, E_NAME); return; }
        c->t3[t] = 1;
        c->t2x[t] = i; // becomes the DCL row once that is known
        uint at = t;
        for (;; at++) {
            uint k = c->kind[at];
            if (k == ',' || k == ';' || is_close(k) || k == T_EOF) break;
            if (k == '{' && c->bk[at] == B_FUNC) return;
            if (is_open(k)) at = c->match[at];
        }
        if (c->kind[at] == ';') return;
        if (flags & DF_AUTO) { fail(c, at, E_UNEXPECTED); return; } // it declares one name
        if (c->kind[at] != ',') { fail(c, at, E_SEMI); return; }
        t = at + 1;
    }
}

PASS(dcl_link, S_DCL) {
    uint t = c->dcl_tok[i];
    c->dcl_ds[i] = c->t2x[t]; // NONE for enumerators
}
PASS(dcl_index, S_DCL) { c->t2x[c->dcl_tok[i]] = i; }

static uint block_end(constant Ctx *c, uint t) {
    uint e = c->enc[t];
    while (e != NONE && c->kind[e] == '{' && (c->bk[e] == B_STRUCT || c->bk[e] == B_ENUM)) e = c->enc[e];
    if (e != NONE) return c->match[e];
    uint u = unit_of(c, t) + 1; // the unit's end-of-file token is its last
    return (u < COUNT(c->st, S_TU) ? c->tu_tok[u] : COUNT(c->st, S_TOK)) - 1;
}

// Finds the declared name, then builds the type from the inside out.
PASS(dcl_walk, S_DCL) {
    uint t = c->dcl_tok[i], start = t, d = c->dcl_ds[i];
    c->dcl_off[i] = 0;
    c->dcl_def[i] = NONE;
    if (d == NONE) {
        uint p = c->kind[t - 1];
        c->dcl_name[i] = t;
        c->dcl_kind[i] = p == K_STRUCT || p == K_UNION || p == K_ENUM ? D_TAG : D_ENUMC;
        c->dcl_type[i] = c->dcl_kind[i] == D_ENUMC ? c->ty_child[c->enc[t]] : TY_INT;
        c->dcl_end[i] = t + 1;
        c->dcl_scope[i] = block_end(c, t);
        return;
    }
    uint flags = c->ds_flags[d];
    while (true) {
        uint k = c->kind[t];
        if (k == '*' || is_qualifier(k)) { c->isdecl[t++] = 1; continue; }
        if (k == '(' && c->pk[t] != P_PARAMS && c->pk[t] != P_TYPE && c->kind[t + 1] != ')') {
            c->isdecl[t] = c->isdecl[c->match[t]] = 1;
            c->pk[t++] = P_DECL;
            continue;
        }
        break;
    }
    uint name = c->kind[t] == T_ID ? t : NONE, l = t, r = t;
    if (name != NONE) { c->isdecl[t] = 1; r++; }
    uint list[24], n = 0; // constructors, innermost first; a pointer is POINTER + its qualifiers
#define POINTER 0xfffffffc
#define ADD(x) { if (n == 24) { fail(c, start, E_TOO_COMPLEX); return; } list[n++] = (x); }
    for (;;) {
        while (c->kind[r] == '[' || c->kind[r] == '(') {
            ADD(r)
            if (c->kind[r] == '(' && (c->kind[r + 1] == '*' || c->kind[r + 1] == '(')) { fail(c, r + 1, E_TYPE); return; }
            c->isdecl[r] = c->isdecl[c->match[r]] = 1;
            if (c->kind[r] == '(') c->pk[r] = P_PARAMS;
            r = c->match[r] + 1;
        }
        for (uint cv = 0; l > start && (c->kind[l - 1] == '*' || is_qualifier(c->kind[l - 1]));) {
            uint k = c->kind[--l];
            if (k == '*') { ADD(POINTER + cv) cv = 0; }
            else cv |= k == K_CONST ? 1 : k == K_VOLATILE ? 2 : 0;
        }
        if (l <= start || c->kind[l - 1] != '(') break;
        l--;
        r++; // its ')' is here, because everything inside has been consumed
        if (c->match[l] != r - 1) { fail(c, r - 1, E_UNEXPECTED); return; }
    }
    uint ty = c->ds_base[d], qual = flags / DF_CONST & 7, levels = 0;
    bool func = false;
    while (n) {
        uint x = list[--n];
        func = false;
        if (x >= POINTER) {
            if (ty >= 15 * PTR) { fail(c, start, E_TOO_COMPLEX); return; }
            ty += PTR;
            qual = qual << Q_LEVEL | (x - POINTER);
            levels++;
        } else {
            func = c->kind[x] == '(';
            if (func) { qual <<= Q_LEVEL; levels++; }
            c->ty_kind[x] = func ? R_FUNC : R_ARRAY;
            c->ty_child[x] = ty;
            ty = TY_REC + x;
        }
    }
    uint after = c->kind[r];
    bool body = after == '{' && c->bk[r] == B_FUNC, ok;
    if (flags & (DF_PARAM | DF_ABSTRACT)) ok = after == ((flags & DF_ABSTRACT) && c->pk[c->enc[c->ds_tok[d]]] == P_GENERIC ? ':' : ')') || (after == ',' && (flags & DF_PARAM));
    else if (flags & DF_MEMBER) ok = after == ',' || after == ';' || after == ':';
    else ok = after == ',' || after == ';' || after == '=' || (body && func && !(flags & DF_TYPEDEF));
    if (!ok) { fail(c, r, name == NONE ? E_NAME : E_UNEXPECTED); return; }
    if (name == NONE && !(flags & (DF_PARAM | DF_ABSTRACT)) && !((flags & DF_MEMBER) && (after == ':' || t == r && after == ';' && start == t))) { fail(c, r, E_NAME); return; }
    if ((flags & DF_AUTO) && (name != start || r != start + 1 || after != '=' || c->kind[r + 1] == '{')) { fail(c, name != start ? start : r + (after == '='), name != start ? E_NAME : E_INIT); return; }
    if ((flags & DF_CONSTEXPR) && after != '=') { fail(c, r, E_INIT); return; }
    if (after == ':' && (flags & DF_ABSTRACT)) c->lab[r] = 1;
    c->t_data[i] = qual; // without what a typedef adds `levels` further in
    c->t_bss[i] = levels;
    c->dcl_name[i] = name;
    c->dcl_type[i] = ty;
    c->dcl_end[i] = r;
    c->dcl_kind[i] = flags & DF_TYPEDEF ? D_TYPEDEF : flags & DF_ABSTRACT ? D_ABSTRACT : flags & DF_MEMBER ? D_MEMBER
                   : flags & DF_PARAM ? D_PARAM : func ? D_FUNC : D_VAR;
    // Scope
    uint e = c->enc[c->ds_tok[d]], scope; // an unnamed parameter's declarator may be just the ')'
    if (flags & DF_PARAM) {
        scope = c->match[e];
        uint b = scope + 1;
        while (is_close(c->kind[b]) || is_open(c->kind[b])) {
            if (c->kind[b] == '{') { if (c->bk[b] == B_FUNC) scope = c->match[b]; break; }
            b = is_open(c->kind[b]) ? c->match[b] + 1 : b + 1;
        }
    } else if (e != NONE && c->kind[e] == '(') scope = (flags & DF_ABSTRACT) ? c->match[e] : c->st_end[e - 1];
    else scope = block_end(c, start);
    c->dcl_scope[i] = scope;
}

// ---- Names -------------------------------------------------------------------

PASS(sy_fill, S_DCL) {
    uint k = c->dcl_kind[i], name = c->dcl_name[i];
    c->sy_key[i] = name == NONE || k == D_MEMBER || k == D_ABSTRACT ? NONE : c->val[name] | (k == D_TAG ? TAG : 0);
    c->sy_dcl[i] = i;
}
PASS(sy_clear, S_NAME) { c->name_lo[i] = c->tag_lo[i] = NONE; }
PASS(sy_index, S_DCL) {
    uint k = c->sy_key[i];
    c->sy_inv[i] = ~c->dcl_scope[c->sy_dcl[i]];
    c->sy_link[i] = NONE;
    if (k == NONE) return;
    if (i == 0 || c->sy_key[i - 1] != k) *(k & TAG ? &c->tag_lo[k & ~TAG] : &c->name_lo[k]) = i;
    if (i + 1 == COUNT(c->st, S_DCL) || c->sy_key[i + 1] != k) *(k & TAG ? &c->tag_hi[k & ~TAG] : &c->name_hi[k]) = i + 1;
}
// Links each declaration to the nearest earlier one whose scope outlasts it.
PASS(sy_links, S_DCL) {
    if (c->sy_key[i] == NONE) return;
    Mins m = {c->sy_inv, c->tree2, COUNT(c->st, S_DCL), c->st[ST_CAP + S_DCL]};
    c->sy_link[i] = smaller_left(&m, i, c->sy_inv[i]);
}

inline bool is_def(constant Ctx *c, uint d) {
    uint k = c->kind[c->dcl_end[d]];
    return c->dcl_kind[d] == D_FUNC ? k == '{' : c->dcl_kind[d] == D_VAR && k == '=';
}
// `int x;` at file scope defines x unless another declaration has a value.
inline bool is_tentative(constant Ctx *c, uint d) {
    return c->dcl_kind[d] == D_VAR && c->enc[c->dcl_tok[d]] == NONE && !(decl_flags(c, d) & DF_EXTERN);
}
inline bool file_scope(constant Ctx *c, uint d) { return c->enc[c->dcl_tok[d]] == NONE; }

// Rejects two declarations of one name in one scope, unless they have linkage.
PASS(sy_check, S_DCL) {
    uint key = c->sy_key[i], d = c->sy_dcl[i];
    if (key == NONE) return;
    for (uint j = i, steps = 0; j-- > rows_from(c, key) && steps < 64; steps++) {
        if (c->sy_inv[j] < c->sy_inv[i]) break; // an outer scope
        if (c->sy_inv[j] > c->sy_inv[i]) continue; // a finished inner scope
        uint o = c->sy_dcl[j], a = c->dcl_kind[d], b = c->dcl_kind[o];
        bool linked = a == b && (a == D_FUNC || (a == D_VAR && (file_scope(c, d) || (decl_flags(c, d) & DF_EXTERN))));
        if (a == D_TAG && (c->kind[c->dcl_end[d]] != '{' || c->kind[c->dcl_end[o]] != '{')) linked = true;
        if (a == D_PARAM && c->enc[c->dcl_tok[d]] != c->enc[c->dcl_tok[o]]) linked = true; // separate prototypes
        if (!linked && !(a == D_TYPEDEF && b == a && file_scope(c, d))) fail(c, c->dcl_name[d], E_REDEFINED);
        break;
    }
}

PASS(use_names, S_TOK) {
    c->use[i] = NONE;
    if (c->kind[i] != T_ID || c->lab[i]) return;
    uint p = i ? c->kind[i - 1] : 0;
    if (p == '.' || p == T_ARROW || p == K_STRUCT || p == K_UNION || p == K_ENUM) return;
    uint d = lookup(c, c->val[i], i);
    bool alias = c->ty_kind[i] == R_ALIAS;
    if (c->isdecl[i] && !alias) return;
    c->use[i] = d;
    if (alias) {
        if (d == NONE || c->dcl_kind[d] != D_TYPEDEF) fail(c, i, E_NOT_TYPE);
        c->ty_child[i] = d;
    } else if (d == NONE) fail(c, i, E_UNDECLARED);
    else if (c->dcl_kind[d] == D_TYPEDEF) fail(c, i, E_UNEXPECTED);
}

// ---- Resolving types ---------------------------------------------------------

static bool tag_body(constant Ctx *c, uint d) { return c->kind[c->dcl_end[d]] == '{'; }

// Points each mention of a struct or union at the token that stands for it: the
// '{' of its body, or a name token if it has none.
PASS(tag_links, S_TOK) {
    if (c->ty_kind[i] != R_TAG) return;
    uint n = i + 1;
    bool is_enum = c->kind[i] == K_ENUM;
    if (is_enum) {
        c->ty_kind[i] = R_ENUM;
        if (c->ty_n[i] == 1) return; // has the type already
        if (c->kind[n] == '{' || c->kind[n + 1] == '{') { c->ty_child[i] = TY_INT; return; }
    }
    if (c->kind[n] == '{') { c->ty_child[i] = n; return; }
    if (c->kind[n + 1] == '{') { c->ty_child[i] = n + 1; return; }
    uint name = c->val[n] | TAG, d = lookup(c, name, n + 1), lo = rows_from(c, name), hi = lo == NONE ? 0 : rows_to(c, name);
    if (d == NONE) { // the first mention may come before the declaration
        uint u = unit_of(c, i);
        for (uint j = lo; j < hi && d == NONE; j++) {
            uint o = c->sy_dcl[j], end = c->dcl_scope[o];
            if (end < i || unit_of(c, c->dcl_name[o]) != u) continue;
            if (c->kind[end] == '}' ? c->match[end] < i : true) d = o;
        }
    }
    if (is_enum) {
        uint under = TY_INT;
        for (uint j = lo; d != NONE && j < hi; j++) {
            uint o = c->sy_dcl[j], word = c->dcl_name[o] - 1;
            if (c->dcl_scope[o] == c->dcl_scope[d] && c->kind[word] == K_ENUM && c->ty_n[word] == 1) { under = c->ty_child[word]; break; }
        }
        c->ty_child[i] = under;
        return;
    }
    uint rec = n;
    if (d != NONE) {
        uint first = NONE;
        rec = NONE;
        for (uint j = lo; j < hi && rec == NONE; j++) {
            uint o = c->sy_dcl[j];
            if (c->dcl_scope[o] != c->dcl_scope[d]) continue;
            if (first == NONE) first = c->dcl_name[o];
            if (tag_body(c, o)) rec = c->dcl_end[o];
        }
        if (rec == NONE) rec = first;
    }
    if (c->kind[rec] != '{') c->ty_kind[rec] = R_STRUCT;
    c->ty_child[i] = rec;
}

static uint canon(constant Ctx *c, uint t) {
    for (;;) {
        uint id = TY_ID(t);
        if (id < TY_REC) return t;
        uint k = c->ty_kind[id - TY_REC], to = c->ty_child[id - TY_REC];
        if (k == R_ALIAS) t = c->dcl_type[to] + (t - id);
        else if (k == R_ENUM) t = to + (t - id);
        else if (k == R_TAG) t = TY_REC + to + (t - id);
        else return t;
    }
}
PASS(canon_records, S_TOK) {
    uint k = c->ty_kind[i];
    if (k == R_ARRAY || k == R_FUNC) c->ty_child[i] = canon(c, c->ty_child[i]);
}
static uint all_qualifiers(constant Ctx *c, uint d) {
    uint q = 0, levels = 0;
    while (c->dcl_ds[d] != NONE) {
        q |= q_shift(c->t_data[d], levels);
        levels += c->t_bss[d];
        uint ref = c->ds_ref[c->dcl_ds[d]];
        if (ref == NONE || c->ty_kind[ref] != R_ALIAS) break;
        d = c->ty_child[ref];
    }
    return q;
}
PASS(canon_dcls, S_DCL) {
    uint qual = all_qualifiers(c, i);
    uint t = canon(c, c->dcl_type[i]);
    if (c->dcl_kind[i] == D_PARAM) {
        uint k = rec_kind(c, t);
        if (k == R_ARRAY) {
            uint rec = t - TY_REC;
            if (rec >= c->dcl_tok[i]) c->ty_n[rec] = 0; // the size of a parameter array does not matter
            t = c->ty_child[rec] + PTR;
        }
        else if (k == R_FUNC) t += PTR;
        if (k == R_ARRAY || k == R_FUNC) qual <<= Q_LEVEL;
    } else if (c->dcl_kind[i] == D_VAR && rec_kind(c, t) == R_FUNC) c->dcl_kind[i] = D_FUNC; // via a typedef
    c->dcl_type[i] = t;
    c->dcl_qual[i] = qual;
}

// Lists declarations that wait for a typeof or auto.
PASS(late_flag, S_DCL) {
    c->t_bss[i] = i;
    c->t_data[i] = c->dcl_ds[i] != NONE || c->dcl_kind[i] == D_ENUMC ? is_late(c, c->dcl_type[i]) : 0;
}
PASS(late_init, S_LATE) {
    uint t = c->dcl_type[c->late_dcl[i]], levels = t / PTR, at = NONE;
    for (t = TY_ID(t); c->ty_kind[t - TY_REC] != R_TYPEOF; t = TY_ID(t)) {
        at = t - TY_REC;
        t = c->ty_child[at];
        levels += t / PTR + (c->ty_kind[at] == R_FUNC);
    }
    c->late_rec[i] = t - TY_REC;
    c->late_at[i] = at;
    c->late_levels[i] = levels;
}

// ---- Linkage -----------------------------------------------------------------

PASS(link_clear, S_NAME) { c->ext_def[i] = c->ext_tent[i] = NONE; }

static bool internal(constant Ctx *c, uint d, uint *def) {
    // Looks at every file-scope declaration of the name in this file.
    uint name = c->val[c->dcl_name[d]];
    bool is_static = false;
    *def = NONE;
    if (!file_scope(c, d)) { // block-scope extern: refers to the file-scope name
        d = lookup(c, name, c->func_tok[c->fn[c->dcl_tok[d]] - 1]);
        if (d == NONE) return false;
    }
    uint file_end = c->dcl_scope[d];
    uint a = c->name_lo[name], b = c->name_hi[name], start = c->tu_tok[unit_of(c, c->dcl_name[d])];
    for (uint j = a; j < b; j++) {
        uint o = c->sy_dcl[j];
        if (c->dcl_scope[o] != file_end || c->dcl_name[o] < start || !file_scope(c, o)) continue;
        if (decl_flags(c, o) & DF_STATIC) is_static = true;
        if (*def == NONE || (is_def(c, o) && !is_def(c, *def)) ||
            (is_tentative(c, o) && !is_def(c, *def) && !is_tentative(c, *def))) *def = o;
    }
    return is_static;
}

inline bool has_linkage(constant Ctx *c, uint d) {
    uint k = c->dcl_kind[d];
    return k == D_FUNC || (k == D_VAR && (file_scope(c, d) || (decl_flags(c, d) & DF_EXTERN)));
}

// Definitions with external linkage claim their name across all files.
PASS(link_defs, S_DCL) {
    uint def;
    c->dcl_def[i] = i;
    if (!has_linkage(c, i)) return;
    if (internal(c, i, &def)) {
        c->dcl_def[i] = def;
        if (is_def(c, i) && def != i) fail(c, c->dcl_name[i], E_REDEFINED);
        return;
    }
    c->dcl_def[i] = NONE;
    if (is_def(c, i)) atomic_min(ATOMIC(c->ext_def[c->val[c->dcl_name[i]]]), i);
    else if (is_tentative(c, i)) atomic_min(ATOMIC(c->ext_tent[c->val[c->dcl_name[i]]]), i);
}
PASS(link_uses, S_DCL) {
    if (c->dcl_def[i] != NONE || !has_linkage(c, i)) return;
    uint name = c->dcl_name[i], def = c->ext_def[c->val[name]];
    if (def == NONE) def = c->ext_tent[c->val[name]];
    c->dcl_def[i] = def;
    if (is_def(c, i) && def != i) fail(c, name, E_REDEFINED);
    if (def == i && c->dcl_kind[i] == D_FUNC && text_is(c->src, c->pos[name], c->len[name], "main")) c->link[L_MAIN] = i;
}

// Stops the pipeline if any earlier pass reported an error.
ONCE(checkpoint) {
    if (arg && c->link[L_ERRORS] == 0 && c->link[L_MAIN] == NONE) c->link[L_ERROR] = E_NO_MAIN;
    if (c->link[L_ERRORS] == 0 && c->link[L_ERROR] == 0) return;
    c->st[ST_STATE] = STATE_SOURCE_ERROR;
    c->st[ST_PASS] = 0;
}
