// String literals, shared by typing and output.
// Reads one possibly escaped character and advances *i.
static uint escaped(global const uchar *s, uint *i, uint end) {
    uchar ch = s[(*i)++];
    if (ch != '\\' || *i >= end) return ch;
    ch = s[(*i)++];
    switch (ch) {
        case 'n': return 10;
        case 't': return 9;
        case 'r': return 13;
        case 'a': return 7;
        case 'b': return 8;
        case 'f': return 12;
        case 'v': return 11;
        case 'x': {
            uint v = 0;
            while (*i < end) {
                uchar h = s[*i], low = h | 32;
                uint d = h >= '0' && h <= '9' ? h - '0' : low >= 'a' && low <= 'f' ? low - 'a' + 10 : 99;
                if (d > 15) break;
                v = v * 16 + d;
                (*i)++;
            }
            return v;
        }
    }
    if (ch >= '0' && ch <= '7') {
        uint v = ch - '0';
        for (uint n = 1; n < 3 && *i < end && s[*i] >= '0' && s[*i] <= '7'; n++) v = v * 8 + s[(*i)++] - '0';
        return v;
    }
    return ch;
}

// Walks the characters of a string literal, including adjacent pieces.
typedef struct { uint tok, at, end, wide; } Chars;
static void chars_piece(constant Ctx *c, Chars *s) {
    uint p = c->pos[s->tok];
    s->at = p + 1 + (c->src[p] == 'L');
    s->end = p + c->len[s->tok] - 1;
}
static Chars chars_begin(constant Ctx *c, uint t) {
    Chars s = {t, 0, 0, false};
    for (uint q = t; c->kind[q] == T_STR; q++) if (c->src[c->pos[q]] == 'L') s.wide = true;
    chars_piece(c, &s);
    return s;
}
static bool chars_next(constant Ctx *c, Chars *s, uint *ch) {
    while (s->at >= s->end) {
        if (c->kind[s->tok + 1] != T_STR) return false;
        s->tok++;
        chars_piece(c, s);
    }
    *ch = escaped(c->src, &s->at, s->end) & (s->wide ? 0xffff : 0xff);
    return true;
}

// Wraps a 64-bit value to an integer type, keeping it sign- or zero-extended.
static ulong wrap(ulong v, uint t) {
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

