// Preprocessor data and the macro expander; see docs/DESIGN.md, section 6.
#include "program.h"
#include "operators.h"
#include "position.h"

// Token flags (lflag, tflag)
#define LF_LINE 1  // first on its line
#define LF_SPACE 2 // white space or a line end before it
// Above them, tflag of a `{` has the packing; see LF_PACK in program.h.

// Inside the expander a token is its LEX row plus flags.
#define REF 0x0fffffff
#define F_SPACE 0x10000000
#define F_FIXED 0x20000000 // names a macro that must never expand
#define F_PASTE 0x40000000 // the operator ## of a macro body

// Directives (dir_kind)
enum { PD_OTHER, PD_EOF, PD_NULL, PD_DEFINE, PD_UNDEF, PD_INCLUDE, PD_IF, PD_IFDEF, PD_IFNDEF, PD_ELIF, PD_ELSE, PD_ENDIF, PD_ERROR,
       PD_PRAGMA, PD_LINE, PD_ONCE, PD_PACK, PD_ELIFDEF, PD_ELIFNDEF };
inline bool is_elif(uint k) { return k == PD_ELIF || k == PD_ELIFDEF || k == PD_ELIFNDEF; }
// Macros (dir_flags)
#define MF_FUNC 1
#define MF_VARIADIC 2
#define MF_PASTE 4
#define MF_OPT 8 // has __VA_OPT__
#define IF_EMBED 1 // of a PD_INCLUDE: it is #embed
// Macros of the built-in file 0 whose value is computed: flags >> 4
enum { MAGIC_NONE, MAGIC_LINE, MAGIC_FILE, MAGIC_DEFINED, MAGIC_PRAGMA, MAGIC_HAS_INCLUDE, MAGIC_HAS_EMBED, MAGIC_HAS_ATTRIBUTE };

// What the host is asked for: a header, as `"` or `<`, or with the whole text after #embed a file of numbers, or only whether that exists
#define ASK_EMBED 'E'
#define ASK_HAS_EMBED 'H'

// Keys in the macro table that are not names
#define KEY_ONCE 0x80000000 // | file
#define KEY_LINE 0xc0000000

#define NO_PARAM 0xffff
#define VA_OPT 0xfffe // lpar of __VA_OPT__
#define MAC_EMPTY 0xffffffffffffffffUL
#define ANY_TIME 0xffffffff

// Reserves n rows of a table whose rows are handed out one by one. Rows past the
// end of the table must not be written; `pools` then asks for a larger one.
inline uint reserve(constant Ctx *c, uint slot, uint n) { return atomic_add(ATOMIC(c->st[ST_COUNT + slot]), n); }
inline bool fits_table(constant Ctx *c, uint slot, uint at, uint n) { uint cap = c->st[ST_CAP + slot]; return at < cap && n <= cap - at; }

inline uint mac_hash(uint unit, uint name) {
    uint h = name * 0x9e3779b1u ^ unit * 0x85ebca6bu;
    return h ^ h >> 15;
}

// The last event about `name` in a unit's first `time` tokens of text, or NONE.
static uint event_of(constant Ctx *c, uint unit, uint name, uint time) {
    ulong want = (ulong)unit << 32 | name;
    uint mask = COUNT(c->st, S_MAC) - 1, s = mac_hash(unit, name) & mask;
    for (uint n = 0; n <= mask; n++, s = (s + 1) & mask) {
        ulong key = c->mac_key[s];
        // Another unit may just have taken the slot, and this core's cache may not know yet.
        if (key == MAC_EMPTY) key = atom_cmpxchg((volatile global ulong *)&c->mac_key[s], MAC_EMPTY, MAC_EMPTY);
        if (key == MAC_EMPTY) return NONE;
        if (key != want) continue;
        uint e = c->mac_last[s];
        while (e != NONE && c->ev_at[e] > time) e = c->ev_prev[e];
        return e;
    }
    return NONE;
}

// The directive that defines `name` at that time, or NONE.
static uint macro_of(constant Ctx *c, uint unit, uint name, uint time) {
    uint e = event_of(c, unit, name, time);
    return e == NONE ? NONE : c->ev_dir[e];
}

// ---- Expander ----------------------------------------------------------------
// This follows Clang step by step. A stack of frames supplies tokens; a macro
// cannot expand while its frame is on the stack, and a name met at that time
// stays fixed for good. Arguments are collected raw, expanded on their own if
// the body needs that, and substituted. All storage is words of `pool`. The
// state is one struct, so that a long expansion can continue in a later pass.

typedef struct { uint head, tail, n; } List;
// Cell: token, next, previous, and the place whose line __LINE__ gives there, as a LEX row.
#define CELL 4
// Frame: parent, directive of its macro + 1 or 0, kind, next token or cell, end,
// whether its first token is still to come and that token's space, place.
enum { FR_PARENT, FR_MACRO, FR_KIND, FR_AT, FR_END, FR_FIRST, FR_SPACE, FR_PLACE, FRAME };
enum { IS_RANGE, IS_LIST, IS_STOP };
// Invocation being collected or expanded, followed by four words per parameter:
// raw list, its length, expanded list, its length.
enum { IV_PARENT, IV_DIR, IV_NAME, IV_PLACE, IV_ARGS, IV_ELIDED, IV_HEAD, IV_TAIL, IV_N, IV_NEED, IV_NEXT = IV_NEED + 4, IV_OPT, IV_PARAMS }; // IV_OPT: __VA_OPT__ is settled
#define MAX_PARAMS 127

enum { EX_EXPAND, EX_COLLECT, EX_PREPARE };

typedef struct {
    uint unit, time;
    uint base, end;    // tokens the expansion starts from: ASM rows in text, else LEX rows
    uint first;        // where base began
    uint origin;       // ASM row where the unit begins
    uint text;         // 1 for program text, 0 for a directive
    uint free, room;   // reserved words of the pool
    uint top, inv;     // innermost frame and invocation
    uint mode, depth, arg;
    List out, raw;     // finished tokens, and the argument being collected
    uint place;        // of the token read last
    uint space;        // an empty expansion passes its white space on
    uint defined;      // operand of `defined` or a __has_ macro in a directive: OP_...
    uint done, err, etok;
    uint work;         // memory steps in this pass, so that no pass runs for long
} Ex;

// Operands that are not expanded, by what comes next
enum { OP_NONE, OP_DEFINED, OP_NAME, OP_INCLUDE, OP_ATTRIBUTE, OP_HEADER, OP_IN_HEADER, OP_IN_ATTRIBUTE };
inline uint next_operand(uint state, uint k) {
    switch (state) {
        case OP_DEFINED: return k == '(' ? OP_NAME : OP_NONE;
        case OP_INCLUDE: return k == '(' ? OP_HEADER : OP_NONE;
        case OP_ATTRIBUTE: return k == '(' ? OP_IN_ATTRIBUTE : OP_NONE;
        case OP_HEADER: return k == '<' ? OP_IN_HEADER : OP_NONE;
        case OP_IN_HEADER: return k != '>' ? OP_IN_HEADER : OP_NONE;
        case OP_IN_ATTRIBUTE: return k != ')' ? OP_IN_ATTRIBUTE : OP_NONE;
    }
    return OP_NONE;
}

#define MAX_ARGUMENT 200000 // tokens or characters handled in one go
#define E_POOL 0xffff // a table is full; not a source error

static uint take(constant Ctx *c, Ex *e, uint n) {
    if (e->room < n) {
        uint want = max(n, 60u), at = reserve(c, S_POOL, want);
        if (!fits_table(c, S_POOL, at, want)) { e->err = E_POOL; e->room = 0; return 0; }
        e->free = at;
        e->room = want;
    }
    uint at = e->free;
    e->free += n;
    e->room -= n;
    return at;
}

static void append(constant Ctx *c, Ex *e, List *l, uint token) {
    uint x = take(c, e, CELL);
    if (e->err) return;
    c->pool[x] = token;
    c->pool[x + 1] = 0;
    c->pool[x + 2] = l->tail;
    c->pool[x + 3] = e->place;
    if (l->tail) c->pool[l->tail + 1] = x; else l->head = x;
    l->tail = x;
    l->n++;
    e->work++;
}

inline void pop_last(constant Ctx *c, List *l) {
    l->tail = c->pool[l->tail + 2];
    if (l->tail) c->pool[l->tail + 1] = 0; else l->head = 0;
    l->n--;
}

static void push(constant Ctx *c, Ex *e, uint macro, uint kind, uint at, uint end, uint first, uint space, uint place) {
    uint f = take(c, e, FRAME);
    if (e->err) return;
    c->pool[f + FR_PARENT] = e->top;
    c->pool[f + FR_MACRO] = macro;
    c->pool[f + FR_KIND] = kind;
    c->pool[f + FR_AT] = at;
    c->pool[f + FR_END] = end;
    c->pool[f + FR_FIRST] = first;
    c->pool[f + FR_SPACE] = space;
    c->pool[f + FR_PLACE] = place;
    e->top = f;
}

inline uint base_token(constant Ctx *c, const Ex *e) {
    uint t = e->text ? c->as_tok[e->base] : e->base;
    return t | (c->lflag[t] & LF_SPACE ? F_SPACE : 0);
}

enum { GOT_TOKEN, GOT_STOP, GOT_END };

// Reads the next token, leaving frames that have ended.
static uint next_token(constant Ctx *c, Ex *e, uint *token) {
    while (e->top) {
        global uint *f = &c->pool[e->top];
        uint at = f[FR_AT], t;
        if (f[FR_KIND] == IS_STOP) return GOT_STOP;
        if (f[FR_KIND] == IS_RANGE ? at == f[FR_END] : at == 0) { e->top = f[FR_PARENT]; continue; }
        e->place = f[FR_PLACE];
        if (f[FR_KIND] == IS_RANGE) {
            t = at | (c->lflag[at] & LF_SPACE ? F_SPACE : 0);
            f[FR_AT] = at + 1;
        } else {
            t = c->pool[at];
            if (!f[FR_MACRO]) e->place = c->pool[at + 3]; // an argument keeps its own places
            f[FR_AT] = c->pool[at + 1];
        }
        if (f[FR_FIRST]) { t = (t & ~F_SPACE) | f[FR_SPACE]; f[FR_FIRST] = 0; }
        *token = t;
        return GOT_TOKEN;
    }
    if (e->text && e->mode == EX_EXPAND && e->base > e->first) return GOT_END; // this use is complete
    if (e->base >= e->end) return GOT_END;
    uint t = base_token(c, e);
    if (c->lkind[t & REF] == T_EOF) return GOT_END;
    if (e->text) e->time = e->base - e->origin; // directives between arguments take effect, as in Clang
    e->base++;
    e->place = t & REF;
    *token = t;
    return GOT_TOKEN;
}

// Is the next token `(`? Looks through frames that have ended, without leaving them.
static bool before_paren(constant Ctx *c, const Ex *e) {
    for (uint f = e->top; f; f = c->pool[f + FR_PARENT]) {
        uint kind = c->pool[f + FR_KIND], at = c->pool[f + FR_AT];
        if (kind == IS_STOP) return false;
        if (kind == IS_RANGE ? at != c->pool[f + FR_END] : at != 0) return c->lkind[(kind == IS_RANGE ? at : c->pool[at]) & REF] == '(';
    }
    if (e->base >= e->end || (e->text && c->as_tok[e->base] != c->as_tok[e->base - 1] + 1)) return false; // no directive may come between
    return c->lkind[base_token(c, e) & REF] == '(';
}

static bool is_busy(constant Ctx *c, Ex *e, uint dir) {
    uint depth = 0;
    bool busy = false;
    for (uint f = e->top; f && !busy; f = c->pool[f + FR_PARENT], depth++) busy = c->pool[f + FR_MACRO] == dir + 1;
    e->work += depth;
    return busy;
}

// Text made by # and ## and the computed macros goes after the source.
typedef struct { uint at, n, cap; } Made;

static Made make_text(constant Ctx *c, Ex *e, uint cap) {
    Made m = {reserve(c, S_SRC, cap), 0, cap};
    if (!fits_table(c, S_SRC, m.at, cap)) { e->err = E_POOL; m.cap = 0; }
    return m;
}
inline void make_char(constant Ctx *c, Made *m, uchar x) { if (m->n < m->cap) c->src[m->at + m->n++] = x; }

static uint make_token(constant Ctx *c, Ex *e, const Made *m, uint kind) {
    uint t = reserve(c, S_LEX, 1), name = NONE;
    if (!fits_table(c, S_LEX, t, 1)) { e->err = E_POOL; return 0; }
    c->lkind[t] = kind;
    c->lflag[t] = 0;
    c->lpos[t] = m->at;
    c->llen[t] = m->n;
    c->lpar[t] = NO_PARAM;
    if (kind == T_ID) { // a macro's name is in the source, so only known names matter here
        uint h = 2166136261u, mask = COUNT(c->st, S_NAME) - 1;
        for (uint i = 0; i < m->n; i++) h = (h ^ c->src[m->at + i]) * 16777619u;
        h ^= h >> 15;
        for (uint s = h & mask, n = 0; n <= mask; n++, s = (s + 1) & mask) {
            uint o = c->name_tok[s];
            if (o == NONE) break;
            if (c->llen[o] == m->n && same_text(c->src, c->lpos[o], m->at, m->n)) { name = s; break; }
        }
    }
    c->lval[t] = name;
    return t;
}

inline bool is_literal(uint k) { return k == T_STR || k == T_CHR; }

// The kind of the token that is exactly src[at .. at + n), or 0.
static uint token_kind(constant Ctx *c, uint at, uint n) {
    uchar a = c->src[at], b = n > 1 ? c->src[at + 1] : 0;
    if (digit(a) || (a == '.' && digit(b))) {
        for (uint i = 1; i < n; i++) {
            uchar x = c->src[at + i], before = c->src[at + i - 1] | 32;
            if (x == '\'' && c->link[L_STD] == STD_C23 && i + 1 < n && word(c->src[at + i + 1])) continue;
            if (!word(x) && x != '.' && !((x == '+' || x == '-') && (before == 'e' || before == 'p'))) return 0;
        }
        return T_NUM;
    }
    if (word(a)) {
        for (uint i = 1; i < n; i++) if (!word(c->src[at + i])) return 0;
        return T_ID;
    }
    uint op = n <= 4 ? operator_at(c->src, at + n, at) : 0;
    return op >> 8 == n ? op & 255 : 0;
}

// a ## b
static uint paste(constant Ctx *c, Ex *e, uint a, uint b) {
    uint x = a & REF, y = b & REF, n = c->llen[x], total = n + c->llen[y], kind;
    Made m = make_text(c, e, total);
    if (e->err) return a;
    if (total > 0xffff) { e->err = E_MACRO_SIZE; return a; }
    for (uint i = 0; i < total; i++) make_char(c, &m, c->src[i < n ? c->lpos[x] + i : c->lpos[y] + i - n]);
    uchar q = c->src[c->lpos[y]], p = c->src[m.at];
    bool c11 = c->link[L_STD] != STD_C99, prefix = n == 1 ? p == 'L' || (c11 && (p == 'u' || p == 'U')) : n == 2 && c11 && p == 'u' && c->src[m.at + 1] == '8';
    if (prefix && is_literal(c->lkind[y]) && (q == '"' || q == '\'')) kind = c->lkind[y];
    else kind = is_literal(c->lkind[x]) || is_literal(c->lkind[y]) ? 0 : token_kind(c, m.at, total);
    if (!kind) { e->err = E_PASTE; return a; }
    return make_token(c, e, &m, kind) | (a & F_SPACE);
}

// Name of the file that holds a raw position, and the line there, both as set by #line.
static uint shown_line(constant Ctx *c, const Ex *e, uint t, uint *name, uint *len) {
    uint pos = c->lpos[t], f = file_of(c->file_off, COUNT(c->st, S_FILE), pos), at = lines_before(c, raw_of(c, pos));
    uint v = event_of(c, e->unit, KEY_LINE, e->time);
    *name = NONE;
    *len = f;
    // Only a #line before the token, in the same file, counts.
    while (v != NONE && (c->dir_tok[c->ev_dir[v]] > t || c->lpos[c->dir_tok[c->ev_dir[v]]] < c->file_off[f])) v = c->ev_prev[v];
    if (v != NONE) {
        uint d = c->ev_dir[v];
        if (c->dir_name[d] != NONE) *name = c->dir_name[d];
        return c->dir_par[d] + at - lines_before(c, raw_of(c, c->lpos[c->dir_tok[d]])) - 1;
    }
    return at - lines_before(c, c->raw_off[f]) + 1;
}

// The string for `# parameter`, or for __FILE__ or __LINE__ if magic is set.
static uint make_literal(constant Ctx *c, Ex *e, uint list, uint magic) {
    if (magic) {
        uint name, f, line = shown_line(c, e, e->place, &name, &f);
        if (magic == MAGIC_LINE) {
            Made m = make_text(c, e, 10);
            uint scale = 1;
            while (line / scale >= 10) scale *= 10;
            for (; scale; scale /= 10) make_char(c, &m, '0' + line / scale % 10);
            return e->err ? 0 : make_token(c, e, &m, T_NUM);
        }
        if (name != NONE) return name;
        Made m = make_text(c, e, 2 * c->name_len[f] + 2);
        make_char(c, &m, '"');
        for (uint i = 0; i < c->name_len[f]; i++) {
            uchar x = c->names[c->name_off[f] + i];
            if (x == '\\' || x == '"') make_char(c, &m, '\\');
            make_char(c, &m, x);
        }
        make_char(c, &m, '"');
        return e->err ? 0 : make_token(c, e, &m, T_STR);
    }
    uint size = 2;
    for (uint x = list; x; x = c->pool[x + 1]) {
        uint t = c->pool[x] & REF;
        size += 1 + c->llen[t] * (is_literal(c->lkind[t]) ? 2 : 1);
    }
    if (size > 0xffff) { e->err = E_MACRO_SIZE; return 0; }
    e->work += size;
    Made m = make_text(c, e, size);
    if (e->err) return 0;
    make_char(c, &m, '"');
    for (uint x = list; x; x = c->pool[x + 1]) {
        uint t = c->pool[x] & REF;
        if (x != list && c->pool[x] & F_SPACE) make_char(c, &m, ' ');
        for (uint i = 0; i < c->llen[t]; i++) {
            uchar b = c->src[c->lpos[t] + i];
            if (is_literal(c->lkind[t]) && (b == '"' || b == '\\')) make_char(c, &m, '\\');
            make_char(c, &m, b);
        }
    }
    make_char(c, &m, '"');
    return make_token(c, e, &m, T_STR);
}

// Builds the expansion of a macro that has parameters or pastes. inv is 0 for one without arguments.
static List substitute(constant Ctx *c, Ex *e, uint dir, uint inv) {
    uint from = c->dir_body[dir], end = c->dir_end[dir], params = c->dir_par[dir];
    bool func = inv != 0, space = false;
    List r = {0, 0, 0}, outer = r;
    // __VA_OPT__(...) supplies its contents only if there are variable arguments. In between,
    // `close` is its last parenthesis. After # its contents are collected on their own.
    uint b = from, close = 0, open = 0, before = 0, glue = 0, chain = 0; // chain: tokens before the first operand of the current ##
    bool blank_head = false, blank_tail = false; // its first or last token is an empty argument
    bool quoted = false, quoted_space = false, any = c->dir_flags[dir] & MF_OPT && c->pool[inv + IV_PARAMS + 4 * (params - 1) + 2];
  more:
    for (; b < end && !e->err; b++) {
        uint k = c->lkind[b];
        bool after_paste = b > from && c->lkind[b - 1] == T_HASHHASH, before_paste = b + 1 < end && c->lkind[b + 1] == T_HASHHASH;
        bool pasting = after_paste && r.tail && c->pool[r.tail] & F_PASTE;
        if (b > from && !after_paste && c->lflag[b] & LF_SPACE) space = true;
        if (!after_paste && k != T_HASHHASH) chain = r.n;
        bool quote = func && k == '#' && c->lpar[b + 1] == VA_OPT, leave = close && b == close;
        if (quote || (func && c->lpar[b] == VA_OPT)) {
            b += quote;
            open = b;
            before = r.n;
            glue = open > from && c->lkind[open - 1] == T_HASHHASH && r.tail && c->pool[r.tail] & F_PASTE ? r.tail : 0;
            blank_head = blank_tail = false;
            close = b + 2;
            bool inner = false; // white space in contents left out still counts
            for (uint depth = 0;; close++) {
                inner |= c->lflag[close] & LF_SPACE && c->lkind[close - 1] != T_HASHHASH;
                if (c->lkind[close] == ')' && !depth--) break;
                depth += c->lkind[close] == '(';
            }
            quoted = quote;
            if (quote) { outer = r; r.head = r.tail = r.n = 0; quoted_space = space; space = false; }
            space |= inner && !any;
            b = any ? b + 1 : close;
            leave = !any;
            if (!leave) continue;
        }
        if (leave) {
            if (quoted) break;
            close = 0;
            if (r.n != before) { // ## next to an empty argument joins nothing
                if (blank_head && glue) {
                    uint x = c->pool[glue + 2], y = c->pool[glue + 1];
                    if (x) c->pool[x + 1] = y; else r.head = y;
                    c->pool[y + 2] = x;
                    r.n--;
                }
                if (blank_tail && b + 1 < end && c->lkind[b + 1] == T_HASHHASH) b++;
                continue;
            }
            // Without contents it behaves like an empty argument.
            if (b + 1 < end && c->lkind[b + 1] == T_HASHHASH) b++;
            else if (glue) pop_last(c, &r);
            continue;
        }
        if (func && k == '#') {
            b++;
            append(c, e, &r, make_literal(c, e, c->pool[inv + IV_PARAMS + 4 * c->lpar[b]], MAGIC_NONE) | (space ? F_SPACE : 0));
            space = false;
            continue;
        }
        uint p = func ? c->lpar[b] : NO_PARAM;
        if (p == NO_PARAM) {
            append(c, e, &r, b | (space ? F_SPACE : 0) | (k == T_HASHHASH ? F_PASTE : 0));
            space = false;
            continue;
        }
        bool plain = !after_paste && !before_paste;
        uint arg = c->pool[inv + IV_PARAMS + 4 * p + (plain ? 2 : 0)];
        if (close && !arg) { blank_head |= plain && b == open + 2; blank_tail |= b + 1 == close && r.n == chain; }
        if (!plain && !arg) {
            if (before_paste) { b++; continue; } // an empty operand takes the operator with it
            if (pasting) pop_last(c, &r);
            // `, ## __VA_ARGS__` loses its comma if the arguments were left out entirely.
            if (c->pool[inv + IV_ELIDED] && params > 1 && p == params - 1 && r.tail && c->lkind[c->pool[r.tail] & REF] == ',') pop_last(c, &r);
            continue;
        }
        if (!plain && pasting && p == params - 1 && c->dir_flags[dir] & MF_VARIADIC) {
            uint before = c->pool[r.tail + 2];
            if (before && c->lkind[c->pool[before] & REF] == ',') pop_last(c, &r); // here ## does nothing
        }
        for (uint x = arg; x && !e->err; x = c->pool[x + 1]) {
            uint t = c->pool[x];
            if (r.n > MAX_ARGUMENT) { e->err = E_MACRO_SIZE; break; }
            if (x == arg && (plain || !pasting)) t = (t & ~F_SPACE) | (space ? F_SPACE : 0);
            append(c, e, &r, t);
        }
        if (arg) space = false;
    }
    for (uint x = r.head; x && !e->err;) {
        uint op = c->pool[x + 1], y = op ? c->pool[op + 1] : 0;
        if (!y || !(c->pool[op] & F_PASTE)) { x = op; continue; }
        c->pool[x] = paste(c, e, c->pool[x], c->pool[y]);
        c->pool[x + 1] = c->pool[y + 1];
    }
    if (quoted && !e->err) {
        uint made = make_literal(c, e, r.head, MAGIC_NONE);
        r = outer;
        append(c, e, &r, made | (quoted_space ? F_SPACE : 0));
        quoted = false;
        close = 0;
        b++;
        goto more;
    }
    return r;
}

// Notes which arguments of invocation v are needed in expanded form: those used outside
// __VA_OPT__, or else those used inside only.
static void need_arguments(constant Ctx *c, uint v, uint dir, bool inside) {
    uint params = c->dir_par[dir], from = c->dir_body[dir], end = c->dir_end[dir], depth = 0, mask[4] = {0, 0, 0, 0};
    for (uint b = from; b < end; b++) {
        uint p = c->lpar[b], k = c->lkind[b], before = b > from ? c->lkind[b - 1] : 0;
        if (p == VA_OPT) { depth = 1; b++; continue; }
        if (depth) depth += (k == '(') - (k == ')');
        if (p < params && (depth != 0) == inside && before != '#' && before != T_HASHHASH && (b + 1 == end || c->lkind[b + 1] != T_HASHHASH)) mask[p / 32] |= 1u << p % 32;
    }
    for (uint i = 0; i < 4; i++) c->pool[v + IV_NEED + i] = mask[i] & ~c->pool[v + IV_NEED + i];
}

// Handles one token of the current stream. Sets e->done at the end of the
// expansion: when a use in program text is complete, or at the end of a line.
static void expand_step(constant Ctx *c, Ex *e) {
    if (e->mode != EX_PREPARE) {
        uint t, got = next_token(c, e, &t);
        if (got != GOT_TOKEN && e->mode == EX_COLLECT) {
            e->err = E_MACRO_END;
            e->etok = c->pool[e->inv + IV_NAME] & REF;
            return;
        }
        if (got == GOT_END) { e->done = 1; return; }
        if (got == GOT_STOP) { // an argument has been expanded
            uint v = e->inv, p = c->pool[v + IV_NEXT]++;
            e->top = c->pool[e->top + FR_PARENT];
            c->pool[v + IV_PARAMS + 4 * p + 2] = e->out.head;
            e->out.head = c->pool[v + IV_HEAD];
            e->out.tail = c->pool[v + IV_TAIL];
            e->out.n = c->pool[v + IV_N];
            e->space = 0;
            e->mode = EX_PREPARE;
            return;
        }
        uint k = c->lkind[t & REF], name = c->lval[t & REF], dir = NONE;
        bool busy = false;
        if (name != NONE && !(t & F_FIXED) && (!e->defined || e->defined == OP_HEADER)) dir = macro_of(c, e->unit, name, e->time);
        if (dir != NONE && dir >= COUNT(c->st, S_DIR)) dir = NONE;
        if (dir != NONE && is_busy(c, e, dir)) { t |= F_FIXED; busy = true; }
        if (e->mode == EX_COLLECT) {
            uint v = e->inv, d = c->pool[v + IV_DIR], params = c->dir_par[d];
            bool closes = k == ')' && e->depth == 0, variadic = c->dir_flags[d] & MF_VARIADIC;
            bool splits = k == ',' && e->depth == 0 && !(variadic && e->arg + 1 >= params);
            if (k == '(') e->depth++;
            if (k == ')') e->depth--;
            if (e->raw.n > MAX_ARGUMENT) { e->err = E_MACRO_SIZE; e->etok = c->pool[v + IV_NAME] & REF; return; }
            if (!closes && !splits) { append(c, e, &e->raw, t); return; }
            if (e->arg < params) {
                c->pool[v + IV_PARAMS + 4 * e->arg] = e->raw.head;
                c->pool[v + IV_PARAMS + 4 * e->arg + 1] = e->raw.n;
            }
            uint given = e->arg + 1;
            bool blank = given == 1 && !e->raw.head;
            e->raw.head = e->raw.tail = e->raw.n = 0;
            e->arg++;
            if (!closes) return;
            e->etok = c->pool[v + IV_NAME] & REF;
            if (given > params && !(params == 0 && blank)) { e->err = E_MACRO_MANY; return; }
            if (given < params) {
                if (!variadic || given + 1 < params) { e->err = E_MACRO_FEW; return; }
                c->pool[v + IV_ELIDED] = 1;
            }
            c->pool[v + IV_PLACE] = e->place;
            if (c->dir_flags[d] >> 4 == MAGIC_PRAGMA) { // it cannot change the packing, so it must not seem to
                uint x = c->pool[v + IV_PARAMS], s = x ? c->pool[x] & REF : 0, at = c->lpos[s] + 1;
                if (!x || c->lkind[s] != T_STR) { e->err = E_PRAGMA; return; }
                while (c->src[at] == ' ' || c->src[at] == '\t') at++;
                if (text_is(c->src, at, 4, "pack") && !word(c->src[at + 4])) { e->err = E_PRAGMA; return; }
            }
            e->mode = EX_PREPARE;
            return;
        }
        if (e->space) { t |= F_SPACE; e->space = 0; }
        uint flags = dir == NONE || busy ? 0 : c->dir_flags[dir], magic = flags >> 4;
        if (e->defined == OP_HEADER && k != '<' && k != T_STR) e->defined = OP_NONE; // a macro that gives the name
        if (e->defined) { // the operand of `defined` stays as it is
            e->defined = next_operand(e->defined, k);
            append(c, e, &e->out, t | F_FIXED);
            return;
        }
        if (magic == MAGIC_DEFINED) { if (!e->text) e->defined = OP_DEFINED; dir = NONE; }
        else if (magic >= MAGIC_HAS_INCLUDE) { if (!e->text) e->defined = magic == MAGIC_HAS_ATTRIBUTE ? OP_ATTRIBUTE : OP_INCLUDE; dir = NONE; }
        else if (magic && magic != MAGIC_PRAGMA) { append(c, e, &e->out, make_literal(c, e, 0, magic) | (t & F_SPACE)); return; }
        if (dir == NONE || busy || ((flags & MF_FUNC) && !before_paren(c, e))) { append(c, e, &e->out, t); return; }
        if (!(flags & MF_FUNC)) {
            uint from = c->dir_body[dir], end = c->dir_end[dir];
            if (from == end) { e->space = t & F_SPACE; return; }
            if (!(flags & MF_PASTE)) { push(c, e, dir + 1, IS_RANGE, from, end, 1, t & F_SPACE, e->place); return; }
        }
        uint params = c->dir_par[dir], v = take(c, e, IV_PARAMS + 4 * params);
        if (e->err) return;
        for (uint i = 0; i < IV_PARAMS + 4 * params; i++) c->pool[v + i] = 0;
        c->pool[v + IV_PARENT] = e->inv;
        c->pool[v + IV_DIR] = dir;
        c->pool[v + IV_NAME] = t;
        c->pool[v + IV_PLACE] = e->place;
        e->inv = v;
        e->mode = EX_PREPARE;
        if (!(flags & MF_FUNC)) return;
        need_arguments(c, v, dir, false);
        if (flags & MF_OPT) c->pool[v + IV_NEED + (params - 1) / 32] |= 1u << (params - 1) % 32;
        next_token(c, e, &t); // the parenthesis
        e->raw.head = e->raw.tail = e->raw.n = 0;
        e->depth = e->arg = 0;
        e->mode = EX_COLLECT;
        return;
    }
    // Expand the next argument that needs it, or finish the invocation.
    uint v = e->inv, dir = c->pool[v + IV_DIR], params = c->dir_par[dir], p = c->pool[v + IV_NEXT];
    while (p < params && !((c->pool[v + IV_NEED + p / 32] >> p % 32 & 1) && c->pool[v + IV_PARAMS + 4 * p])) p++;
    c->pool[v + IV_NEXT] = p;
    if (p == params && c->dir_flags[dir] & MF_OPT && !c->pool[v + IV_OPT]) { // now it is known whether __VA_OPT__ counts
        c->pool[v + IV_OPT] = 1;
        if (c->pool[v + IV_PARAMS + 4 * (params - 1) + 2]) { need_arguments(c, v, dir, true); c->pool[v + IV_NEXT] = 0; }
        return; // and comes back here
    }
    e->mode = EX_EXPAND;
    if (p < params) {
        c->pool[v + IV_HEAD] = e->out.head;
        c->pool[v + IV_TAIL] = e->out.tail;
        c->pool[v + IV_N] = e->out.n;
        e->out.head = e->out.tail = e->out.n = 0;
        e->space = 0;
        push(c, e, 0, IS_STOP, 0, 0, 0, 0, 0);
        push(c, e, 0, IS_LIST, c->pool[v + IV_PARAMS + 4 * p], 0, 0, 0, 0);
        return;
    }
    e->etok = c->pool[v + IV_NAME] & REF;
    List r = substitute(c, e, dir, c->dir_flags[dir] & MF_FUNC ? v : 0);
    e->inv = c->pool[v + IV_PARENT];
    uint space = c->pool[v + IV_NAME] & F_SPACE;
    if (!r.head) { e->space = space; return; }
    push(c, e, dir + 1, IS_LIST, r.head, 0, 1, space, c->pool[v + IV_PLACE]);
}

// The host's answer about a header that `file` names, or NONE if it was not asked yet.
inline uint find_include(constant Ctx *c, uint file, uint style, uint pos, uint len) {
    uint k = c->inc_first[file], last = k + c->inc_count[file];
    for (; k < last; k++) {
        if (c->inc_kind[k] != style || c->inc_len[k] != len) continue;
        uint n = 0;
        while (n < len && c->names[c->inc_name[k] + n] == c->src[pos + n]) n++;
        if (n == len) return k;
    }
    return NONE;
}

// Adds token y to text that the host is to read, as far from token `last` as in the source.
static void spell(constant Ctx *c, Made *m, uint y, uint last) {
    if (last != NONE && c->lpos[y] != c->lpos[last] + c->llen[last]) make_char(c, m, ' ');
    for (uint k = 0; k < c->llen[y]; k++) make_char(c, m, c->src[c->lpos[y] + k]);
}

inline void ask_for(constant Ctx *c, uint file, uint style, uint pos, uint len) {
    uint r = reserve(c, S_REQ, 1);
    if (fits_table(c, S_REQ, r, 1)) { c->req_from[r] = file; c->req_kind[r] = style; c->req_pos[r] = pos; c->req_len[r] = len; }
}
