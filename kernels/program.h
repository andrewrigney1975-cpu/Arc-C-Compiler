// Tables of the program being compiled. Slots must match src/compile.rs.
#include "common.h"

#define S_FILE 0    // source files
#define S_SRC 1     // source bytes
#define S_CHUNK 2   // CHUNK-byte pieces of source
#define S_REGION 3  // CHUNK-chunk pieces of source
#define S_TOK 4     // tokens
#define S_FUNC 5    // functions
#define S_INS 6     // machine instructions
#define S_CODE 7    // machine code bytes
#define S_OUT 8     // executable bytes
#define S_DIAG 9    // diagnostic text bytes
#define S_RAW 10    // source bytes before splicing
#define S_RCHUNK 11 // CHUNK-byte pieces of raw source
#define S_NAME 12   // slots of the name table (a power of two)

#define NONE 0xffffffff

#define STATE_SOURCE_ERROR 1
#define CHUNK 256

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
#define T_REST 0xff // byte marks only: continues the current token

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
};

// Error codes, turned into text by diag.cl.
#define E_INT 1
#define E_NAME 2
#define E_LPAREN 3
#define E_RPAREN 4
#define E_LBRACE 5
#define E_RETURN 6
#define E_CONST 7
#define E_SEMI 8
#define E_RBRACE 9
#define E_RANGE 10
#define E_NO_MAIN 11
#define E_REDEFINED 12

// Words of the `link` buffer.
#define L_ERRORS 0
#define L_MAIN 2
#define L_ERROR 3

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

inline bool same_text(global const uchar *src, uint a, uint b, uint len) {
    for (uint i = 0; i < len; i++) if (src[a + i] != src[b + i]) return false;
    return true;
}
