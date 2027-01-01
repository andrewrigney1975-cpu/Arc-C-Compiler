// The program being compiled: tables, token kinds, and shared helpers.
#include "common.h"
#include "tables.h"
#include "errors.h"

#define STATE_SOURCE_ERROR 1
#define STATE_NEED_FILES 5
#define CHUNK 256
#define NONE 0xffffffff

// Token kinds. A one-character operator is its own ASCII code, and `X=` is X | 0x80.
#define T_ID 1
#define T_NUM 2
#define T_STR 3
#define T_CHR 4
#define T_BAD 5
#define T_EOF 6      // one at the end of every file
#define T_ELLIPSIS 0x80
#define T_SHL_EQ 0x81
#define T_SHR_EQ 0x82
#define T_SHL 0x83
#define T_SHR 0x84
#define T_INC 0x85
#define T_DEC 0x86
#define T_ANDAND 0x87
#define T_OROR 0x88
#define T_ARROW 0x89
#define T_HASHHASH 0x8a
#define T_EQ ('=' | 0x80)
#define T_NE ('!' | 0x80)
#define T_LE ('<' | 0x80)
#define T_GE ('>' | 0x80)
#define T_REST 0xff // byte marks only: continues the current token
#define T_LINE 0xfe // byte marks only: a newline that ends a line

// Keywords use letters, which are never operator codes. The order matches the
// list in lex.cl.
#define KW(i) ((i) < 26 ? 'a' + (i) : 'A' + (i) - 26)
enum {
    K_AUTO = KW(0), K_BREAK = KW(1), K_CASE = KW(2), K_CHAR = KW(3), K_CONST = KW(4), K_CONTINUE = KW(5),
    K_DEFAULT = KW(6), K_DO = KW(7), K_DOUBLE = KW(8), K_ELSE = KW(9), K_ENUM = KW(10), K_EXTERN = KW(11),
    K_FLOAT = KW(12), K_FOR = KW(13), K_GOTO = KW(14), K_IF = KW(15), K_INLINE = KW(16), K_INT = KW(17),
    K_LONG = KW(18), K_REGISTER = KW(19), K_RESTRICT = KW(20), K_RETURN = KW(21), K_SHORT = KW(22),
    K_SIGNED = KW(23), K_SIZEOF = KW(24), K_STATIC = KW(25), K_STRUCT = KW(26), K_SWITCH = KW(27),
    K_TYPEDEF = KW(28), K_UNION = KW(29), K_UNSIGNED = KW(30), K_VOID = KW(31), K_VOLATILE = KW(32),
    K_WHILE = KW(33), K_BOOL = KW(34), K_COMPLEX = KW(35), K_IMAGINARY = KW(36),
    K_STATIC_ASSERT = KW(37), K_ALIGNAS = KW(38), K_ALIGNOF = KW(39), K_NORETURN = KW(40), K_GENERIC = KW(41), K_TRUE = KW(42), K_FALSE = KW(43),
    K_CONSTEXPR = KW(45), K_TYPEOF = KW(46), K_TYPEOF_UNQUAL = KW(47), K_NULLPTR = KW(48), K_BITINT = KW(49),
    K_VA = KW(44), // the address of a function's first variable argument, for <stdarg.h>
};

// Words of the `link` table.
#define L_ERRORS 0
#define L_MAIN 2  // DCL row of main
#define L_ERROR 3 // error without a location
#define L_PENDING 4 // last round in which a size was still unknown
#define L_LIVE 15   // last round that reached a definition
#define L_IMPORTS 5 // imported functions
#define L_IMPSIZE 6 // bytes of import tables at the start of .rdata
#define L_CODE 7    // address of code offset 0; this and the rest are relative to the image
#define L_RDATA 8
#define L_STRS 9
#define L_DATA 10
#define L_BSS 11
#define L_END 12
#define L_PIECES 1  // pieces of all variables
#define L_LEX 13    // tokens that came from files
#define L_STD 14    // which C: STD_...

enum { STD_C99, STD_C11, STD_C23 }; // C17 counts as C11; must match src/compile.rs

// ---- Pass definitions --------------------------------------------------------
// PASS(name, slot) { body } runs the body for each row `i` of `slot`.
// ONCE(name) { body } runs the body as one work-item. Both do nothing after an
// error. `arg` is a number chosen by the host. The table pointers stay in constant
// memory: a private copy costs every thread 16 KB once functions are not inlined.
#define PASS(name, slot) \
    static void name##_item(constant Ctx *c, uint i, uint arg); \
    GROUP_KERNEL name(constant Ctx *c, uint arg) { \
        uint i = get_global_id(0); \
        if (i < COUNT(c->st, slot)) name##_item(c, i, arg); \
    } \
    static void name##_item(constant Ctx *c, uint i, uint arg)
#define ONCE(name) \
    static void name##_once(constant Ctx *c, uint arg); \
    kernel void name(constant Ctx *c, uint arg) { \
        if (c->st[ST_STATE] == STATE_OK) name##_once(c, arg); \
    } \
    static void name##_once(constant Ctx *c, uint arg)

#define ATOMIC(p) ((volatile global uint *)&(p))

inline uint item(void) { return get_global_id(0); }

// Last file starting at or before `pos`.
inline uint file_of(global const uint *file_off, uint files, uint pos) {
    uint lo = 0, hi = files;
    while (hi - lo > 1) {
        uint mid = (lo + hi) / 2;
        if (file_off[mid] <= pos) lo = mid; else hi = mid;
    }
    return lo;
}

// Translation unit of token t.
inline uint unit_of(constant Ctx *c, uint t) { return file_of(c->tu_tok, COUNT(c->st, S_TU), t); }

// Reports an error at token t. Each unit keeps only its earliest error.
static void fail(constant Ctx *c, uint t, uint code) {
    atom_min((volatile global ulong *)&c->tu_err[unit_of(c, t)], (ulong)t << 32 | code);
    atomic_inc(ATOMIC(c->link[L_ERRORS]));
}

// Where tflag holds the packing of a `{`: 0 for none, else n for #pragma pack(1 << (n - 1)).
#define LF_PACK 4

inline bool text_is(global const uchar *src, uint pos, uint len, constant const char *s) {
    for (uint i = 0; i < len; i++)
        if (s[i] == 0 || src[pos + i] != (uchar)s[i]) return false;
    return s[len] == 0;
}

// Line splicing and carriage returns: true if raw byte i is dropped.
inline bool spliced_out(global const uchar *raw, uint n, uint i) {
    uchar c = raw[i];
    if (c == '\r') return true;
    if (c == '\\') return (i + 1 < n && raw[i + 1] == '\n') || (i + 2 < n && raw[i + 1] == '\r' && raw[i + 2] == '\n');
    if (c == '\n') return (i >= 1 && raw[i - 1] == '\\') || (i >= 2 && raw[i - 1] == '\r' && raw[i - 2] == '\\');
    return false;
}

// Value of a digit in any base, or 99.
inline uint digit_value(uchar ch) {
    uchar low = ch | 32;
    return ch >= '0' && ch <= '9' ? ch - '0' : low >= 'a' && low <= 'f' ? low - 'a' + 10 : 99;
}
// Is s[i] a ' with digits of this base on both sides? The lexer allows it only in C23.
inline bool separator(global const uchar *s, uint i, uint end, uint base) {
    return s[i] == '\'' && i + 1 < end && digit_value(s[i - 1]) < base && digit_value(s[i + 1]) < base;
}

inline bool same_text(global const uchar *src, uint a, uint b, uint len) {
    for (uint i = 0; i < len; i++) if (src[a + i] != src[b + i]) return false;
    return true;
}

// ---- Nearest smaller value ---------------------------------------------------
// A tree of minimums with 16 children per node, over a key array of n items.
// Level 1 starts at tree[0]; each level is laid out for `cap` items.
typedef struct { global const uint *key; global const uint *tree; uint n, cap; } Mins;

inline uint tree_level(uint cap, uint level) {
    uint at = 0;
    for (uint l = 1; l < level; l++) at += (cap >> (4 * l)) + 1;
    return at;
}
inline uint min_at(const Mins *m, uint level, uint i) {
    if (level == 0) return i < m->n ? m->key[i] : NONE;
    return i <= (m->n - 1) >> (4 * level) ? m->tree[tree_level(m->cap, level) + i] : NONE;
}

// Nearest j < i with key[j] < limit, or NONE.
static uint smaller_left(const Mins *m, uint i, uint limit) {
    for (uint level = 0;; level++, i >>= 4) {
        for (uint j = i; j > (i & ~15u);) {
            j--;
            if (min_at(m, level, j) >= limit) continue;
            while (level) {
                level--;
                j = j * 16 + 15;
                while (min_at(m, level, j) >= limit) j--;
            }
            return j;
        }
        if (i < 16) return NONE;
    }
}

// Nearest j > i with key[j] < limit, or NONE.
static uint smaller_right(const Mins *m, uint i, uint limit) {
    for (uint level = 0;; level++, i >>= 4) {
        uint last = (m->n - 1) >> (4 * level);
        for (uint j = i + 1; j <= (i | 15) && j <= last; j++) {
            if (min_at(m, level, j) >= limit) continue;
            while (level) {
                level--;
                j = j * 16;
                while (min_at(m, level, j) >= limit) j++;
            }
            return j;
        }
        if ((i | 15) >= last) return NONE;
    }
}

inline Mins token_mins(constant Ctx *c, global const uint *key) {
    Mins m = {key, c->tree, COUNT(c->st, S_TOK), c->st[ST_CAP + S_TOK]};
    return m;
}

// ---- Syntax ------------------------------------------------------------------

// Brace kinds (bk)
enum { B_NONE, B_BLOCK, B_FUNC, B_STRUCT, B_ENUM, B_INIT };
// Parenthesis kinds (pk)
enum { P_NONE, P_CTRL, P_TYPE, P_PARAMS, P_GROUP, P_DECL, P_GENERIC };

inline bool is_open(uint k) { return k == '(' || k == '[' || k == '{'; }
inline bool is_close(uint k) { return k == ')' || k == ']' || k == '}'; }

inline bool is_type_word(uint k) {
    switch (k) {
        case K_VOID: case K_CHAR: case K_SHORT: case K_INT: case K_LONG: case K_FLOAT: case K_DOUBLE:
        case K_SIGNED: case K_UNSIGNED: case K_BOOL: case K_COMPLEX: case K_IMAGINARY:
        case K_STRUCT: case K_UNION: case K_ENUM: case K_TYPEOF: case K_TYPEOF_UNQUAL: case K_BITINT: return true;
    }
    return false;
}
inline bool is_qualifier(uint k) { return k == K_CONST || k == K_VOLATILE || k == K_RESTRICT; }
inline bool is_storage(uint k) {
    return k == K_TYPEDEF || k == K_EXTERN || k == K_STATIC || k == K_AUTO || k == K_REGISTER || k == K_INLINE || k == K_NORETURN || k == K_ALIGNAS || k == K_CONSTEXPR;
}
inline bool is_decl_word(uint k) { return is_type_word(k) || is_qualifier(k) || is_storage(k); }

// ---- Types -------------------------------------------------------------------
// A type is a 32-bit word: the top 4 bits count pointer levels, the rest is a
// basic type or TY_REC + the token that built the array, function, or struct.
enum {
    TY_VOID, TY_BOOL, TY_CHAR, TY_UCHAR, TY_SHORT, TY_USHORT, TY_INT, TY_UINT, TY_LONG, TY_ULONG,
    TY_LLONG, TY_ULLONG, TY_FLOAT, TY_DOUBLE, TY_LDOUBLE, TY_NONE,
    TY_BITINT = 128, // + 2 * (N - 1) + 1 if unsigned, for a _BitInt(N)
    TY_REC = 256
};
#define PTR (1u << 28)
#define TY_ID(t) ((t) & (PTR - 1))
#define IS_PTR(t) ((t) >= PTR)
#define UNKNOWN 0xffffffff
enum { R_NOTHING, R_ALIAS, R_TAG, R_ENUM, R_TYPEOF, R_ARRAY, R_FUNC, R_STRUCT, R_UNION }; // ty_kind; the first four vanish early, and R_TYPEOF in the rounds of `resolve`

inline bool is_bitint(uint t) { return t >= TY_BITINT && t < TY_REC; }
inline bool is_int(uint t) { return (t >= TY_BOOL && t <= TY_ULLONG) || is_bitint(t); }
inline bool is_float(uint t) { return t >= TY_FLOAT && t <= TY_LDOUBLE; }
inline bool is_arith(uint t) { return (t >= TY_BOOL && t <= TY_LDOUBLE) || is_bitint(t); }
inline bool is_scalar(uint t) { return is_arith(t) || IS_PTR(t); }
inline bool is_unsigned(uint t) { return IS_PTR(t) || t == TY_BOOL || (is_int(t) && t >= TY_UCHAR && (t & 1)); }
inline uint rec_kind(constant Ctx *c, uint t) { return t < PTR && t >= TY_REC ? c->ty_kind[t - TY_REC] : R_NOTHING; }
inline bool is_struct(constant Ctx *c, uint t) { uint k = rec_kind(c, t); return k == R_STRUCT || k == R_UNION; }

inline uint basic_size(uint t) {
    if (is_bitint(t)) { uint n = (t - TY_BITINT) / 2; return n < 8 ? 1 : n < 16 ? 2 : n < 32 ? 4 : 8; }
    switch (t) {
        case TY_BOOL: case TY_CHAR: case TY_UCHAR: return 1;
        case TY_SHORT: case TY_USHORT: return 2;
        case TY_INT: case TY_UINT: case TY_LONG: case TY_ULONG: case TY_FLOAT: return 4;
        case TY_VOID: return 1; // for pointer arithmetic, as Clang does
    }
    return 8;
}

inline uint width_of(uint t) { return is_bitint(t) ? (t - TY_BITINT) / 2 + 1 : 8 * basic_size(t); } // in bits
// Bits to spare in the smallest register part or memory that holds a _BitInt. Values are always extended into them.
inline uint spare_bits(uint t) { return is_bitint(t) ? 8 * basic_size(t) - width_of(t) : 0; }

// The type narrow and wide string literals must match.
inline uint plain_char(uint t) { return t == TY_UCHAR ? TY_CHAR : t; }

// Size in bytes, or UNKNOWN for incomplete types.
static uint size_of(constant Ctx *c, uint t) {
    uint count = 1;
    for (;;) {
        if (IS_PTR(t)) return count * 8;
        if (t < TY_REC) return count * basic_size(t);
        uint rec = t - TY_REC, n = c->ty_n[rec];
        switch (c->ty_kind[rec]) {
            case R_FUNC: return 1;
            case R_STRUCT: case R_UNION: return n == UNKNOWN ? UNKNOWN : count * n;
            case R_ARRAY:
                if (n == UNKNOWN) return UNKNOWN;
                count *= n;
                t = c->ty_child[rec];
                break;
            default: return UNKNOWN;
        }
    }
}

// Alignment of a type. aux2 of a struct's '{' has its alignment, and above 16 bits what _Alignas
// in it demands even if it is packed.
static uint align_of(constant Ctx *c, uint t, bool demanded) {
    for (;;) {
        if (IS_PTR(t)) return demanded ? 1 : 8;
        if (t < TY_REC) return demanded ? 1 : basic_size(t);
        uint rec = t - TY_REC;
        if (c->ty_kind[rec] != R_ARRAY) return !is_struct(c, t) ? 1 : demanded ? max(c->aux2[rec] >> 16, 1u) : c->aux2[rec] & 0xffff;
        t = c->ty_child[rec];
    }
}

// The type `*p` has; TY_NONE if p is not a pointer or array.
inline uint pointee(constant Ctx *c, uint t) {
    if (IS_PTR(t)) return t - PTR;
    return rec_kind(c, t) == R_ARRAY ? c->ty_child[t - TY_REC] : TY_NONE;
}

// Only _Generic can tell some types apart, so their words leave it out: const, volatile, and
// `signed` on char. Another word has 3 bits for each level, outermost lowest: a pointer, then
// what it points to; a function, then what it returns. An array counts as its element.
#define Q_CV 3
#define Q_LEVEL 3
#define Q_NULLPTR (4 << Q_LEVEL) // nullptr_t is a `void *` with the mark that otherwise means `signed char`
inline uint q_shift(uint q, uint levels) { return levels * Q_LEVEL < 32 ? q << levels * Q_LEVEL : 0; }

// ---- Declarations ------------------------------------------------------------

// ds_flags
#define DF_TYPEDEF 1
#define DF_EXTERN 2
#define DF_STATIC 4
#define DF_FILE 8    // at file scope
#define DF_PARAM 16
#define DF_MEMBER 32
#define DF_ABSTRACT 64 // type name in a cast or sizeof
#define DF_ALIGNED 128 // has _Alignas
#define DF_CONST 256 // these three are in the order of the Q_ bits
#define DF_VOLATILE 512
#define DF_SCHAR 1024 // `signed char`, which otherwise equals char
#define DF_CONSTEXPR 2048
#define DF_AUTO 4096 // `auto x = 1`, whose type is that of its value
enum { D_NONE, D_VAR, D_FUNC, D_TYPEDEF, D_PARAM, D_MEMBER, D_ENUMC, D_ABSTRACT, D_TAG }; // dcl_kind

#define TAG 0x80000000u // added to a name to look among struct, union and enum tags
inline uint rows_from(constant Ctx *c, uint name) { return name & TAG ? c->tag_lo[name & ~TAG] : c->name_lo[name]; }
inline uint rows_to(constant Ctx *c, uint name) { return name & TAG ? c->tag_hi[name & ~TAG] : c->name_hi[name]; }

// The declaration of `name` visible at token t, as a DCL row, or NONE.
static uint lookup(constant Ctx *c, uint name, uint t) {
    uint lo = rows_from(c, name);
    if (lo == NONE) return NONE;
    uint a = lo, b = rows_to(c, name); // last row declared before t
    while (a < b) {
        uint mid = (a + b) / 2;
        if (c->dcl_name[c->sy_dcl[mid]] < t) a = mid + 1; else b = mid;
    }
    if (a == lo) return NONE;
    for (uint j = a - 1; j != NONE && j >= lo; j = c->sy_link[j])
        if (~c->sy_inv[j] > t) return c->sy_dcl[j];
    return NONE;
}

// First DCL row at or after token t.
static uint first_dcl(constant Ctx *c, uint t) {
    uint a = 0, b = COUNT(c->st, S_DCL);
    while (a < b) { uint mid = (a + b) / 2; if (c->dcl_tok[mid] < t) a = mid + 1; else b = mid; }
    return a;
}
// Is this the '{' of a struct or union without a tag that is an unnamed member of another? Its
// members then belong to the outer one as well.
static bool is_anonymous(constant Ctx *c, uint b) {
    if (c->link[L_STD] == STD_C99 || !b || c->enc[b] == NONE || c->bk[c->enc[b]] != B_STRUCT || c->bk[b] != B_STRUCT) return false;
    return (c->kind[b - 1] == K_STRUCT || c->kind[b - 1] == K_UNION) && c->kind[c->match[b] + 1] == ';';
}
// Does row d belong to the struct at `brace`, directly or through such members?
static bool belongs(constant Ctx *c, uint d, uint brace) {
    if (c->dcl_kind[d] != D_MEMBER) return false;
    uint b = c->enc[c->dcl_tok[d]];
    while (b != brace && b != NONE && is_anonymous(c, b)) b = c->enc[b];
    return b == brace;
}
// The first member at or after row d of the struct whose '{' is `brace`, or NONE.
static uint next_member(constant Ctx *c, uint brace, uint d) {
    uint n = COUNT(c->st, S_DCL), end = c->match[brace];
    for (; d < n && c->dcl_tok[d] < end; d++) if (c->enc[c->dcl_tok[d]] == brace && c->dcl_kind[d] == D_MEMBER) return d;
    return NONE;
}

inline uint decl_flags(constant Ctx *c, uint d) { return c->dcl_ds[d] == NONE ? 0 : c->ds_flags[c->dcl_ds[d]]; }
// Is d a constexpr variable with a single value? That is in dcl_off and dcl_bits, as an
// enumerator's is, and dcl_size has the round in which it became known.
// Does t depend on a typeof or auto that is not worked out yet?
static bool is_late(constant Ctx *c, uint t) {
    for (;;) {
        t = TY_ID(t);
        if (t < TY_REC) return false;
        uint k = c->ty_kind[t - TY_REC];
        if (k != R_ARRAY && k != R_FUNC) return k == R_TYPEOF;
        t = c->ty_child[t - TY_REC];
    }
}
inline bool is_named_constant(constant Ctx *c, uint d) { return c->dcl_kind[d] == D_VAR && (decl_flags(c, d) & DF_CONSTEXPR) && is_scalar(c->dcl_type[d]); }
inline ulong constant_of(constant Ctx *c, uint d) { return (ulong)c->dcl_bits[d] << 32 | c->dcl_off[d]; }
// True for variables that live in the image rather than in a frame.
inline bool has_storage(constant Ctx *c, uint d) {
    return c->dcl_kind[d] == D_VAR && (c->enc[c->dcl_tok[d]] == NONE || (decl_flags(c, d) & (DF_STATIC | DF_EXTERN)));
}

// Walks the parameters of the function type whose '(' is token p.
typedef struct { uint tok, unprototyped, variadic; } Params;

inline Params params_begin(constant Ctx *c, uint p) {
    Params q = {p + 1, false, false};
    if (c->kind[p + 1] == ')') { q.unprototyped = c->link[L_STD] != STD_C23; q.tok = NONE; }
    else if (c->kind[p + 1] == K_VOID && c->kind[p + 2] == ')') q.tok = NONE;
    return q;
}
// Returns the DCL row of the next parameter, or NONE at the end.
static uint params_next(constant Ctx *c, Params *q) {
    if (q->tok == NONE) return NONE;
    if (c->kind[q->tok] == T_ELLIPSIS) { q->variadic = true; q->tok = NONE; return NONE; }
    uint d = c->t2x[c->ds_end[c->t2x[q->tok]]], end = c->dcl_end[d];
    q->tok = c->kind[end] == ',' ? end + 1 : NONE;
    return d;
}

// ---- Expressions -------------------------------------------------------------

enum { // role
    N_NONE, N_SEP,
    N_ID, N_NUM, N_STR, N_CHR, N_SIZEOF_TYPE, N_GROUP, N_GENERIC, N_LITERAL, // typing turns N_GENERIC into N_GROUP
    N_CAST, N_SIZEOF, N_NEG, N_PLUS, N_NOT, N_LNOT, N_DEREF, N_ADDR, N_PREINC, N_PREDEC,
    N_CALL, N_INDEX, N_DOT, N_ARROW, N_POSTINC, N_POSTDEC,
    N_BINARY, N_ASSIGN, N_OPASSIGN, N_LAND, N_LOR, N_COND, N_COLON, N_COMMA, N_ARG,
};
inline bool is_prefix(uint r) { return r >= N_CAST && r <= N_PREDEC; }
inline bool is_postfix(uint r) { return r >= N_CALL && r <= N_POSTDEC; }
inline bool is_infix(uint r) { return r >= N_BINARY; }
inline bool is_atom(uint r) { return r >= N_ID && r <= N_LITERAL; }

// The operator behind a compound assignment such as `+=`.
inline uint base_operator(uint k) { return k == T_SHL_EQ ? T_SHL : k == T_SHR_EQ ? T_SHR : k & 0x7f; }

// The innermost node whose last token is p, or NONE.
static uint innermost(constant Ctx *c, uint p) {
    uint r = c->role[p];
    if (c->kind[p] == T_STR) { // adjacent strings form one node, owned by the first
        if (c->kind[p + 1] == T_STR) return NONE;
        while (p && c->kind[p - 1] == T_STR) p--;
        return c->role[p] == N_STR ? p : NONE;
    }
    if (is_atom(r) && r != N_GROUP && r != N_GENERIC && r != N_LITERAL && r != N_SIZEOF_TYPE) return p;
    if (r == N_POSTINC || r == N_POSTDEC) return p;
    uint k = c->kind[p];
    if (k == T_ID && p && (c->role[p - 1] == N_DOT || c->role[p - 1] == N_ARROW)) return p - 1;
    if (is_close(k)) {
        uint m = c->match[p], q = c->role[m];
        if (q == N_GROUP || q == N_GENERIC || q == N_CALL || q == N_INDEX) return m;
        if (k == ')' && m && c->role[m - 1] == N_SIZEOF_TYPE) return m - 1;
        if (k == '}' && c->kind[m - 1] == ')' && c->role[c->match[m - 1]] == N_LITERAL) return c->match[m - 1];
    }
    return NONE;
}

// What is known about a node while compiling (cst). An address is csym (a DCL
// row, or SYM_STR + token, or NONE) plus cval.
enum { C_NONE, C_NUM, C_ADDR, C_PLACE }; // C_PLACE: an lvalue at a known address
#define SYM_STR 0x80000000u
inline bool is_num(constant Ctx *c, uint t) { return c->cst[t] == C_NUM; }

inline uint strip_groups(constant Ctx *c, uint t) {
    while (t != NONE && c->role[t] == N_GROUP) t = c->rc[t];
    return t;
}

inline uint promote(uint t) { return is_int(t) && t < TY_INT ? TY_INT : t; } // a _BitInt stays as it is
// Integer types by rank: by width, and a _BitInt is below the others of its width
inline uint int_rank(uint t) { return 4 * width_of(t) + (is_bitint(t) ? 0 : t >= TY_LLONG ? 3 : t >= TY_LONG ? 2 : 1); }
static uint common_type(uint a, uint b) {
    if (is_float(a) || is_float(b)) return max(is_float(a) ? a : 0, is_float(b) ? b : 0);
    a = promote(a);
    b = promote(b);
    if ((a & 1) == (b & 1)) return int_rank(a) > int_rank(b) ? a : b;
    uint u = a & 1 ? a : b, s = a & 1 ? b : a;
    if (int_rank(u) > int_rank(s)) return u;
    return width_of(s) > width_of(u) ? s : s + 1;
}

// Bit-field of the member that node t names: start | width << 8, or 0.
static uint bits_of(constant Ctx *c, uint t) {
    t = strip_groups(c, t);
    return (c->role[t] == N_DOT || c->role[t] == N_ARROW) && c->use[t + 1] != NONE ? c->dcl_bits[c->use[t + 1]] : 0;
}

// Structs of 1, 2, 4 or 8 bytes travel in registers, others by address.
static bool by_address(constant Ctx *c, uint ty) {
    if (!is_struct(c, ty)) return false;
    uint n = size_of(c, ty);
    return n > 8 || (n & (n - 1));
}

// The type in which arithmetic reads a member of type ty. As in Clang and GCC, the
// width of a bit-field decides, even for a declared type that is wider than int.
inline uint field_type(uint ty, uint bits) {
    return !bits || ty < TY_INT || is_bitint(ty) || bits >> 8 > 32 ? ty : bits >> 8 == 32 && (ty & 1) == (TY_UINT & 1) ? TY_UINT : TY_INT;
}

// The type of node t once used as a value: arrays and functions become pointers.
static uint value_type(constant Ctx *c, uint t) {
    uint ty = c->ty[t];
    if (is_int(ty) && ty >= TY_INT) {
        uint s = strip_groups(c, t), r = c->role[s], field = NONE;
        if (r == N_DOT || r == N_ARROW) field = c->ld[s] ? s : NONE;
        else if (r == N_ASSIGN || r == N_OPASSIGN) field = c->lc[s];
        else if (r == N_PREINC || r == N_PREDEC) field = c->rc[s];
        return field == NONE ? ty : field_type(ty, bits_of(c, field));
    }
    uint k = rec_kind(c, ty);
    return k == R_ARRAY ? c->ty_child[ty - TY_REC] + PTR : k == R_FUNC ? ty + PTR : ty;
}

