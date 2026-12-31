// Character classes and operators, shared by the lexer and the preprocessor.
inline uchar at(global const uchar *src, uint n, uint i) { return i < n ? src[i] : 0; }
inline bool digit(uchar c) { return c >= '0' && c <= '9'; }
inline bool word(uchar c) { return digit(c) || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '$' || c >= 128; }

// Longest operator starting at i, as kind | length << 8. Kind is 0 if none.
inline uint operator_at(global const uchar *src, uint n, uint i) {
    uchar a = src[i], b = at(src, n, i + 1), c = at(src, n, i + 2), d = at(src, n, i + 3);
    if (a == '%' && b == ':' && c == '%' && d == ':') return T_HASHHASH | 4 << 8;
    if (a == '.' && b == '.' && c == '.') return T_ELLIPSIS | 3 << 8;
    if (a == '<' && b == '<') return c == '=' ? T_SHL_EQ | 3 << 8 : T_SHL | 2 << 8;
    if (a == '>' && b == '>') return c == '=' ? T_SHR_EQ | 3 << 8 : T_SHR | 2 << 8;
    if (b == '=') switch (a) {
        case '*': case '/': case '%': case '+': case '-': case '&':
        case '^': case '|': case '<': case '>': case '=': case '!': return a | 0x80 | 2 << 8;
    }
    if (a == b) switch (a) {
        case '+': return T_INC | 2 << 8;
        case '-': return T_DEC | 2 << 8;
        case '&': return T_ANDAND | 2 << 8;
        case '|': return T_OROR | 2 << 8;
        case '#': return T_HASHHASH | 2 << 8;
    }
    if (a == '-' && b == '>') return T_ARROW | 2 << 8;
    if (a == '<' && b == ':') return '[' | 2 << 8;
    if (a == ':' && b == '>') return ']' | 2 << 8;
    if (a == '<' && b == '%') return '{' | 2 << 8;
    if (a == '%' && b == '>') return '}' | 2 << 8;
    if (a == '%' && b == ':') return '#' | 2 << 8;
    switch (a) {
        case '[': case ']': case '(': case ')': case '{': case '}': case '.': case '&': case '*':
        case '+': case '-': case '~': case '!': case '/': case '%': case '<': case '>': case '^':
        case '|': case '?': case ':': case ';': case '=': case ',': case '#': return a | 1 << 8;
    }
    return 0;
}
