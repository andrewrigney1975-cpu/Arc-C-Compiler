// Preprocessor passes that work on all rows at once; see docs/DESIGN.md, section 6.
#include "pp.h"

// ---- Lines and directives ----------------------------------------------------

PASS(lex_flags, S_LEX) {
    uint p = c->lpos[i], flags = p == 0 ? LF_LINE : 0;
    if (p && c->mark[p - 1] != T_REST && (c->mark[p - 1] == 0 || c->mark[p - 1] == T_LINE)) flags = LF_SPACE;
    for (uint q = p; flags != LF_LINE && q-- > 0 && (c->mark[q] == 0 || c->mark[q] == T_LINE);)
        if (c->mark[q] == T_LINE) { flags |= LF_LINE; break; }
    uint f = file_of(c->file_off, COUNT(c->st, S_FILE), p);
    if (p == c->file_off[f]) flags |= LF_LINE;
    if (c->lkind[i] == T_EOF) { // a zero byte inside a file is not its end
        uint end = f + 1 < COUNT(c->st, S_FILE) ? c->file_off[f + 1] : COUNT(c->st, S_SRC);
        if (p + 1 == end) flags |= LF_LINE; else c->lkind[i] = T_BAD;
    }
    c->lflag[i] = flags;
    c->lpar[i] = NO_PARAM;
    uint k = c->lkind[i];
    c->l0[i] = k == T_EOF || (k == '#' && flags & LF_LINE);
    c->l1[i] = i;
}

constant char directive_names[17][9] = {"define", "undef", "include", "if", "ifdef", "ifndef", "elif", "else", "endif", "error", "pragma", "line", "ident",
                                           "elifdef", "elifndef", "warning", "embed"}; // these four since C23
constant uchar directive_kinds[17] = {PD_DEFINE, PD_UNDEF, PD_INCLUDE, PD_IF, PD_IFDEF, PD_IFNDEF, PD_ELIF, PD_ELSE, PD_ENDIF, PD_ERROR, PD_PRAGMA, PD_LINE, PD_NULL, PD_ELIFDEF, PD_ELIFNDEF, PD_NULL, PD_INCLUDE};

inline bool lex_is(constant Ctx *c, uint t, constant const char *s) { return text_is(c->src, c->lpos[t], c->llen[t], s); }

// Understands one directive on its own. Errors are only noted, because the
// directive may be in a part that is skipped.
PASS(dir_parse, S_DIR) {
    uint d = c->dir_tok[i], n = d + 1, kind = PD_OTHER, err = 0, etok = d, flags = 0, params = 0, name = NONE, body = n;
    bool c23 = c->link[L_STD] == STD_C23;
    if (c->lkind[d] == T_EOF) {
        c->file_dir[file_of(c->file_off, COUNT(c->st, S_FILE), c->lpos[d])] = i;
        c->dir_kind[i] = PD_EOF;
        c->dir_end[i] = n;
        c->dir_err[i] = 0;
        c->d0[i] = 0;
        return;
    }
    uint end = n;
    while (!(c->lflag[end] & LF_LINE)) end++;
    if (n == end) kind = PD_NULL;
    else if (c->lval[n] != NONE)
        for (uint k = 0; k < (c23 ? 17 : 13); k++) if (lex_is(c, n, directive_names[k])) kind = directive_kinds[k];
    if (kind == PD_OTHER) { err = E_DIRECTIVE; etok = n; }
    body = min(n + 1, end);
    if (kind == PD_INCLUDE && lex_is(c, n, "embed")) flags = IF_EMBED;
    if (kind == PD_DEFINE || kind == PD_UNDEF || kind == PD_IFDEF || kind == PD_IFNDEF || kind == PD_ELIFDEF || kind == PD_ELIFNDEF) {
        if (body == end || c->lval[body] == NONE) { err = E_MACRO_NAME; etok = body == end ? n : body; }
        else name = body++;
    } else if ((kind == PD_IF || kind == PD_ELIF) && body == end) { err = E_CONDITION; etok = n; }
    if (kind == PD_PRAGMA && body < end) {
        if (lex_is(c, body, "once")) kind = PD_ONCE;
        if (lex_is(c, body, "pack")) {
            kind = PD_PACK;
            if (++body == end) { err = E_PACK; etok = end - 1; }
        }
    }
    if (kind == PD_DEFINE && !err) {
        uint p = body, first = body + 1;
        bool dots = false;
        if (p < end && c->lkind[p] == '(' && !(c->lflag[p] & LF_SPACE)) {
            flags = MF_FUNC;
            p++;
            if (p < end && c->lkind[p] == ')') p++;
            else for (;;) { // parameter names are at first, first + 2, ...
                bool ok = p < end && !(flags & MF_VARIADIC);
                if (ok && c->lkind[p] == T_ELLIPSIS) { flags |= MF_VARIADIC; dots = true; p++; }
                else if (ok && c->lval[p] != NONE) {
                    p++;
                    if (p < end && c->lkind[p] == T_ELLIPSIS) { flags |= MF_VARIADIC; p++; } // a named list, as in GNU C
                } else { err = E_MACRO; etok = p < end ? p : name; break; }
                params++;
                if (p < end && c->lkind[p] == ',') { p++; continue; }
                if (p < end && c->lkind[p] == ')') { p++; break; }
                err = E_MACRO;
                etok = p < end ? p : name;
                break;
            }
            if (params > MAX_PARAMS) { err = E_MACRO; etok = name; }
            body = p;
        }
        uint depth = 0; // in __VA_OPT__, 1 between its own parentheses
        bool opened = false;
        for (uint b = body; b < end && !err; b++) {
            uint par = NO_PARAM;
            for (uint k = 0; k < params && c->lval[b] != NONE; k++)
                if (dots && k == params - 1 ? lex_is(c, b, "__VA_ARGS__") : c->lval[b] == c->lval[first + 2 * k]) par = k;
            if (c23 && flags & MF_VARIADIC && lex_is(c, b, "__VA_OPT__")) {
                par = VA_OPT;
                if (b + 2 < end && c->lkind[b + 2] != ')') flags |= MF_OPT; // as in Clang, an empty one evaluates nothing
                if (opened || b + 1 == end || c->lkind[b + 1] != '(') { err = E_MACRO; etok = b; }
                opened = true;
            } else if (opened) {
                if (c->lkind[b] == T_HASHHASH && depth == 1 && (c->lpar[b - 2] == VA_OPT || (b + 1 < end && c->lkind[b + 1] == ')'))) { err = E_MACRO; etok = b; }
                if (c->lkind[b] == '(') depth++;
                if (c->lkind[b] == ')' && --depth == 0) opened = false;
            }
            c->lpar[b] = par;
            if (c->lkind[b] == T_HASHHASH) {
                flags |= MF_PASTE;
                if (b == body || b + 1 == end) { err = E_MACRO; etok = b; }
            }
            if (flags & MF_FUNC && b > body && c->lkind[b - 1] == '#' && par == NO_PARAM) { err = E_MACRO; etok = b - 1; }
        }
        if (opened && !err) { err = E_MACRO; etok = end - 1; }
        if (flags & MF_FUNC && !err && body < end && c->lkind[end - 1] == '#') { err = E_MACRO; etok = end - 1; }
        if (c->lpos[d] < c->file_off[1]) { // the built-in file
            uint magic = lex_is(c, name, "__LINE__") ? MAGIC_LINE : lex_is(c, name, "__FILE__") ? MAGIC_FILE : lex_is(c, name, "defined") ? MAGIC_DEFINED : lex_is(c, name, "_Pragma") ? MAGIC_PRAGMA
                       : lex_is(c, name, "__has_include") ? MAGIC_HAS_INCLUDE : lex_is(c, name, "__has_embed") ? MAGIC_HAS_EMBED : lex_is(c, name, "__has_c_attribute") ? MAGIC_HAS_ATTRIBUTE : 0;
            flags |= magic << 4;
        }
    }
    c->dir_kind[i] = kind;
    c->dir_flags[i] = flags;
    c->dir_end[i] = end;
    c->dir_name[i] = name;
    c->dir_body[i] = body;
    c->dir_par[i] = params;
    c->dir_err[i] = err;
    c->dir_etok[i] = etok;
    c->d0[i] = kind == PD_IF || kind == PD_IFDEF || kind == PD_IFNDEF ? 1 : kind == PD_ENDIF ? NONE : 0; // NONE is -1
}

// All directives of one #if group get the same key, and those inside it larger ones.
PASS(dir_keys, S_DIR) {
    uint k = c->dir_kind[i], level = c->dir_key[i] + 0x40000000;
    bool opens = k == PD_IF || k == PD_IFDEF || k == PD_IFNDEF;
    c->dir_key[i] = opens ? level : is_elif(k) || k == PD_ELSE || k == PD_ENDIF ? level - 1 : NONE;
}

// The next #elif, #else or #endif of the same group.
PASS(dir_links, S_DIR) {
    c->dir_next[i] = NONE;
    if (c->dir_key[i] == NONE || c->dir_kind[i] == PD_ENDIF) return;
    Mins m = {c->dir_key, c->tree3, COUNT(c->st, S_DIR), c->st[ST_CAP + S_DIR]};
    uint next = smaller_right(&m, i, c->dir_key[i] + 1);
    uint f = file_of(c->file_off, COUNT(c->st, S_FILE), c->lpos[c->dir_tok[i]]);
    if (next == NONE || next >= c->file_dir[f]) return;
    c->dir_next[i] = next;
    if (c->dir_kind[i] == PD_ELSE && c->dir_kind[next] != PD_ENDIF) { c->dir_err[next] = E_ELSE; c->dir_etok[next] = c->dir_tok[next] + 1; }
}

// ---- The surviving text --------------------------------------------------------

PASS(rng_place, S_RNG) {
    uint to = c->tu_rg[c->rg_tu[i]] + c->rg_seq[i];
    c->so_tok[to] = c->rg_tok[i];
    c->so_len[to] = c->rg_len[i];
    c->so_pack[to] = c->rg_pack[i];
}

PASS(unit_text, S_TU) {
    c->tu_asm[i] = c->so_at[c->tu_rg[i]];
}

PASS(asm_fill, S_ASM) {
    uint r = file_of(c->so_at, COUNT(c->st, S_RNG), i), t = c->so_tok[r] + i - c->so_at[r], name = c->lval[t];
    c->as_tok[i] = t;
    c->a1[i] = i;
    uint use = 0;
    if (name != NONE) {
        uint u = file_of(c->tu_asm, COUNT(c->st, S_TU), i), d = macro_of(c, u, name, i - c->tu_asm[u]);
        // A function-like macro may find its parenthesis only beyond this row, but always directly after it.
        use = d != NONE && c->dir_flags[d] >> 4 != MAGIC_DEFINED;
    }
    c->a0[i] = use;
}

// Marks what each use covers, so that uses inside the arguments of another can be dropped.
PASS(cover_clear, S_ASM) { c->a0[i] = 0; c->a2[i] = NONE; }
PASS(cover_mark, S_SEG) {
    uint from = c->seg_asm[i], to = c->seg_stop[i];
    c->a2[from] = i;
    if (from + 1 >= to) return;
    atomic_inc(ATOMIC(c->a0[from + 1]));
    atomic_dec(ATOMIC(c->a0[to]));
}

PASS(cover_count, S_ASM) {
    uint s = c->a2[i], n = 1;
    if (c->a1[i] + c->a0[i] != 0) { n = 0; s = c->a2[i] = NONE; }
    if (s != NONE) {
        n = c->seg_count[s];
        if (c->seg_err[s]) {
            uint u = file_of(c->tu_asm, COUNT(c->st, S_TU), i);
            atom_min((volatile global ulong *)&c->tu_err[u], (ulong)i << 32 | c->seg_err[s]);
            atomic_inc(ATOMIC(c->link[L_ERRORS]));
        }
    }
    c->a3[i] = n;
}

// The packing in force at a token, for structs: as in Clang, the one at their `{` counts.
inline uint pack_flag(constant Ctx *c, uint t, uint i) {
    return c->lkind[t] == '{' ? c->so_pack[file_of(c->so_at, COUNT(c->st, S_RNG), i)] << LF_PACK : 0;
}

PASS(text_emit, S_ASM) {
    uint s = c->a2[i], to = c->a3[i], t = c->as_tok[i], at = c->lpos[t], flags = c->lflag[t];
    if (s == NONE) {
        if (to == (i + 1 < COUNT(c->st, S_ASM) ? c->a3[i + 1] : COUNT(c->st, S_TOK))) return; // inside a use
        c->t0[to] = t;
        c->at[to] = at;
        c->tflag[to] = flags | pack_flag(c, t, i);
        return;
    }
    uint n = c->seg_count[s], x = c->seg_head[s];
    for (uint k = 0; k < n; k++) {
        uint r = c->pool[x];
        c->t0[to + k] = r & REF;
        c->at[to + k] = at;
        c->tflag[to + k] = (k ? (r & F_SPACE ? LF_SPACE : 0) : flags) | pack_flag(c, r & REF, i);
        x = c->pool[x + 1];
    }
}

PASS(unit_tokens, S_TU) { c->tu_tok[i] = c->a3[c->tu_asm[i]]; }

PASS(text_fill, S_TOK) {
    uint t = c->t0[i], name = c->lval[t];
    c->kind[i] = name != NONE ? c->name_kind[name] : c->lkind[t];
    c->pos[i] = c->lpos[t];
    c->len[i] = c->llen[t];
    c->val[i] = name;
}

// ---- Housekeeping --------------------------------------------------------------

PASS(unit_init, S_TU) {
    c->tu_err[i] = ULONG_MAX;
    c->err_pos[i] = NONE;
    c->err_txt[i] = NONE;
    c->err_len[i] = 0;
    c->w_pack[i] = c->w_packs[i] = 0;
    c->w_state[i] = 0;
    c->tu_rgs[i] = 0;
}

// A hash table twice the size of the event list can never fill up.
kernel void mac_size(global uint *st) {
    COUNT(st, S_MAC) = 1u << (32 - clz(max(st[ST_CAP + S_EVT], 32u) * 2 - 1));
    COUNT(st, S_POOL) = 1; // 0 means none
}
PASS(mac_clear, S_MAC) { c->mac_key[i] = MAC_EMPTY; c->mac_last[i] = NONE; }

ONCE(lex_done) { c->link[L_LEX] = COUNT(c->st, S_LEX); }

// Tables that hand out rows one by one know only that they are too small, not by
// how much, so they ask for twice the space. Runs before their size is checked.
ONCE(pools) {
    uint slots[] = {S_SRC, S_LEX, S_EVT, S_RNG, S_REQ, S_POOL};
    for (uint i = 0; i < 6; i++) {
        uint cap = c->st[ST_CAP + slots[i]];
        if (COUNT(c->st, slots[i]) > cap) COUNT(c->st, slots[i]) = cap < 0x7fffffff ? max(cap * 2, 64u) : 0xffffffff;
    }
}

// Asks for every header named directly, also in parts that may be skipped, so
// that the slow walk seldom has to start again. A header nobody finds is only
// an error once the walk reaches it.
PASS(inc_scan, S_DIR) {
    if (c->dir_kind[i] != PD_INCLUDE || c->dir_body[i] >= c->dir_end[i]) return;
    uint body = c->dir_body[i], first = c->lkind[body], pos = c->lpos[body] + 1, len = 0, style = '"';
    if (c->dir_flags[i] & IF_EMBED) { // with a macro in it the text may change, and the walk asks again
        if (first != T_STR && first != '<') return;
        uint last = c->dir_end[i] - 1;
        style = ASK_EMBED;
        pos--;
        len = c->lpos[last] + c->llen[last] - pos;
    } else if (first == T_STR && c->llen[body] > 1 && c->src[pos - 1] == '"' && c->src[pos + c->llen[body] - 2] == '"') len = c->llen[body] - 2;
    else if (first == '<') {
        style = '<';
        while (len < 1024 && c->src[pos + len] != '>' && c->src[pos + len] != '\n') len++;
        if (c->src[pos + len] != '>') return;
    } else return; // a macro, which only the walk can expand
    uint f = file_of(c->file_off, COUNT(c->st, S_FILE), pos);
    if (find_include(c, f, style, pos, len) != NONE) return;
    ask_for(c, f, style, pos, len);
}

// Asks the host for headers. Errors do not count until all of them are here.
ONCE(need_files) { if (COUNT(c->st, S_REQ)) c->st[ST_STATE] = STATE_NEED_FILES; }

// ---- Attributes ----------------------------------------------------------------
// C23 lets a compiler ignore every [[attribute]], so they are taken out before parsing. `[[`
// can mean nothing else. One that never ends stays, and is an error later.
#define ATTRIBUTE_TOKENS 4096
PASS(attr_clear, S_TOK) { c->t1[i] = 1; }
PASS(attr_mark, S_TOK) {
    uint n = COUNT(c->st, S_TOK);
    if (c->kind[i] != '[' || i + 1 >= n || c->kind[i + 1] != '[') return;
    uint depth = 0, end = i;
    for (; end < n && end - i < ATTRIBUTE_TOKENS && c->kind[end] != T_EOF; end++) {
        uint k = c->kind[end];
        depth += is_open(k);
        if (is_close(k) && --depth == 0) break;
    }
    if (end == n || depth || c->kind[end - 1] != ']') return;
    for (uint p = i; p <= end; p++) c->t1[p] = 0;
}
// t2 is now each token's new place.
PASS(attr_units, S_TU) { c->tu_tok[i] = c->t2[c->tu_tok[i]]; }
PASS(attr_move, S_TOK) {
    if (!c->t1[i]) return;
    uint to = c->t2[i];
    c->t3[to] = c->t0[i];
    c->depth[to] = c->at[i];
    c->match[to] = c->tflag[i];
}
ONCE(attr_count) { COUNT(c->st, S_TOK) = COUNT(c->st, S_TMP); }
PASS(attr_back, S_TOK) { c->t0[i] = c->t3[i]; c->at[i] = c->depth[i]; c->tflag[i] = c->match[i]; }
