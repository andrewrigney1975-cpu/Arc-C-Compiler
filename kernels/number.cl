// Values of numeric constants. This is a pass of its own because exact decimal
// conversion is slow, and here every constant is a separate work-item.
#include "program.h"
#include "softfp.h"
#include "decimal.h"

// In a hexadecimal constant `f` is a digit until the exponent starts.
static bool real_suffix(global const uchar *s, uint i, uint end) {
    for (; i < end; i++) if ((s[i] | 32) == 'p') return true;
    return false;
}

static ulong number(constant Ctx *c, uint t, uint *type, uint *err) {
    global const uchar *s = c->src;
    uint i = c->pos[t], end = i + c->len[t], base = 10;
    *err = 0;
    bool hex = c->len[t] > 2 && (s[i + 1] | 32) == 'x', real = false;
    for (uint j = i; j < end; j++) real |= s[j] == '.' || (s[j] | 32) == (hex ? 'p' : 'e');
    if (real) {
        uchar last = s[end - 1] | 32;
        bool suffix = last == 'l' || (last == 'f' && !(hex && !real_suffix(s, i, end)));
        ulong bits = 0;
        *type = !suffix ? TY_DOUBLE : last == 'f' ? TY_FLOAT : TY_LDOUBLE;
        if (!read_real(s, i, end - suffix, *type == TY_FLOAT, &bits)) *err = E_CONST;
        return bits;
    }
    if (s[i] == '0') {
        base = 8;
        if (c->len[t] > 1 && (s[i + 1] | 32) == 'x') { base = 16; i += 2; }
        else if (c->len[t] > 1 && (s[i + 1] | 32) == 'b' && c->link[L_STD] == STD_C23) { base = 2; i += 2; }
    }
    uint digits = 0;
    bool big = false;
    ulong v = 0;
    for (; i < end; i++, digits++) {
        if (digits && separator(s, i, end, base)) continue;
        uint d = digit_value(s[i]);
        if (d >= base) break;
        if (v > (ULONG_MAX - d) / base) big = true;
        v = v * base + d;
    }
    bool u = false, bits = false;
    uint l = 0;
    while (i < end) {
        if (!u && (s[i] | 32) == 'u') { u = true; i++; }
        else if (!l && !bits && c->link[L_STD] == STD_C23 && i + 1 < end && ((s[i] == 'w' && s[i + 1] == 'b') || (s[i] == 'W' && s[i + 1] == 'B'))) { bits = true; i += 2; }
        else if (!l && !bits && (s[i] | 32) == 'l') { l = i + 1 < end && s[i + 1] == s[i] ? 2 : 1; i += l; }
        else { *err = E_CONST; return 0; }
    }
    if (digits == 0) *err = E_CONST;
    else if (big) *err = E_RANGE;
    if (bits) { // the narrowest _BitInt
        uint n = max(64 - (uint)clz(v), 1u) + !u;
        if (n > 64) { *err = E_RANGE; n = 64; }
        *type = TY_BITINT + 2 * (n - 1) + u;
        return v;
    }
    // The first type in C99's list that can hold the value. long is 32 bits.
    uint ty = l == 2 ? TY_LLONG : l ? TY_LONG : TY_INT;
    if (u) ty++;
    for (;; ty++) {
        if ((ty & 1) ? (!u && base == 10) : u) continue;
        ulong most = ty <= TY_ULONG ? ((ty & 1) ? 0xffffffffUL : 0x7fffffffUL) : ((ty & 1) ? ULONG_MAX : LONG_MAX);
        if (v <= most || ty >= TY_ULLONG) break;
    }
    if (ty > TY_ULLONG) { *err = E_RANGE; ty = TY_ULLONG; }
    *type = ty;
    return v;
}

PASS(numbers, S_TOK) {
    if (c->kind[i] == K_NULLPTR) return;
    if (c->kind[i] == K_TRUE || c->kind[i] == K_FALSE) { c->num_val[i] = c->kind[i] == K_TRUE; c->num_ty[i] = TY_BOOL; }
    if (c->kind[i] != T_NUM) return;
    uint ty = TY_INT, err;
    c->num_val[i] = number(c, i, &ty, &err);
    c->num_ty[i] = ty;
    if (err) fail(c, i, err);
}
