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

#define STATE_SOURCE_ERROR 1
#define CHUNK 256

// Token kinds. A one-character operator is its own ASCII code, and `X=` is X | 0x80.
#define T_ID 1
#define T_NUM 2
#define T_STR 3
#define T_CHR 4
#define T_BAD 5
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
#define E_MANY_MAIN 12

// Words of the `link` buffer.
#define K_ERRORS 0
#define K_MAINS 1
#define K_MAIN 2
#define K_ERROR 3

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
