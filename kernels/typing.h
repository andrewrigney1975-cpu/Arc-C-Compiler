// String literals, shared by typing and output.
enum { PLAIN, NUMERIC, UNIVERSAL }; // how a character was written: itself or like \n; \x41 or \101; \u0041

// Reads one possibly escaped character and advances *i.
static uint escaped(global const uchar *s, uint *i, uint end, uint *how) {
    *how = PLAIN;
    uchar ch = s[(*i)++];
    if (ch != '\\' || *i >= end) return ch;
    ch = s[(*i)++];
    uint base = 0, most = 0, v = 0;
    switch (ch) {
        case 'n': return 10;
        case 't': return 9;
        case 'r': return 13;
        case 'a': return 7;
        case 'b': return 8;
        case 'f': return 12;
        case 'v': return 11;
        case 'x': base = 16; most = NONE; break;
        case 'u': base = 16; most = 4; break;
        case 'U': base = 16; most = 8; break;
    }
    if (ch >= '0' && ch <= '7') { base = 8; most = 3; (*i)--; }
    if (!base) return ch;
    for (uint n = 0; n < most && *i < end; n++) {
        uint d = digit_value(s[*i]);
        if (d >= base) break;
        v = v * base + d;
        (*i)++;
    }
    *how = ch == 'u' || ch == 'U' ? UNIVERSAL : NUMERIC;
    return v;
}

// Walks the elements of a string literal, including adjacent pieces. The source is UTF-8.
// size: bytes per element. more: elements of the current character still to come, lowest first.
typedef struct { uint tok, at, end, size, utf8, more; } Chars;
static void chars_piece(constant Ctx *c, Chars *s) {
    uint p = c->pos[s->tok];
    s->end = p + c->len[s->tok] - 1;
    while (c->src[p] != '"' && c->src[p] != '\'') p++;
    s->at = p + 1;
}
static Chars chars_begin(constant Ctx *c, uint t) {
    Chars s = {t, 0, 0, 1, false, 0};
    for (uint q = t;; q++) {
        uint p = c->pos[q];
        uchar a = c->src[p];
        if (a == 'L' || (a == 'u' && c->src[p + 1] != '8')) s.size = 2;
        else if (a == 'U') s.size = 4;
        else if (a == 'u') s.utf8 = true;
        if (c->kind[t] != T_STR || c->kind[q + 1] != T_STR) break;
    }
    chars_piece(c, &s);
    return s;
}
static bool chars_next(constant Ctx *c, Chars *s, uint *ch) {
    if (s->more) { // never 0 in the middle of a character
        *ch = s->more & (s->size == 1 ? 0xff : 0xffff);
        s->more >>= 8 * s->size;
        return true;
    }
    while (s->at >= s->end) {
        if (c->kind[s->tok] != T_STR || c->kind[s->tok + 1] != T_STR) return false;
        s->tok++;
        chars_piece(c, s);
    }
    uint how, v = escaped(c->src, &s->at, s->end, &how);
    if (s->size > 1 && how == PLAIN && v >= 0xc0) { // decode it
        uint left = v >= 0xf0 ? 3 : v >= 0xe0 ? 2 : 1;
        v &= 0x3f >> left;
        for (; left && s->at < s->end && c->src[s->at] >> 6 == 2; left--) v = v << 6 | (c->src[s->at++] & 0x3f);
        how = UNIVERSAL;
    }
    if (how == UNIVERSAL && s->size == 1 && v >= 0x80) {
        uint a = 0x80 | (v & 63), b = 0x80 | (v >> 6 & 63), d = 0x80 | (v >> 12 & 63);
        if (v < 0x800) { s->more = a; v = 0xc0 | v >> 6; }
        else if (v < 0x10000) { s->more = b | a << 8; v = 0xe0 | v >> 12; }
        else { s->more = d | b << 8 | a << 16; v = 0xf0 | v >> 18; }
    } else if (how == UNIVERSAL && s->size == 2 && v > 0xffff) {
        v -= 0x10000;
        s->more = 0xdc00 | (v & 0x3ff);
        v = 0xd800 | v >> 10;
    }
    *ch = s->size == 1 ? v & 0xff : s->size == 2 ? v & 0xffff : v;
    return true;
}

// Wraps a 64-bit value to an integer type, keeping it sign- or zero-extended.
static ulong wrap(ulong v, uint t) {
    if (is_bitint(t)) { uint by = 64 - width_of(t); return t & 1 ? v << by >> by : (ulong)((long)(v << by) >> by); }
    switch (t) {
        case TY_BOOL: return v != 0;
        case TY_CHAR: return (ulong)(long)(char)v;
        case TY_UCHAR: return (uchar)v;
        case TY_SHORT: return (ulong)(long)(short)v;
        case TY_USHORT: return (ushort)v;
        case TY_INT: case TY_LONG: return (ulong)(long)(int)v;
        case TY_UINT: case TY_ULONG: return (uint)v;
    }
    return v;
}

