// IEEE double and float arithmetic in integers, because the A770 has no fp64.
// Only constants are evaluated here. Everything rounds to nearest, ties to even.

// A finite value is man * 2^(exp - 63), with the top bit of man set, or zero.
typedef struct { uint neg, inf, nan; int exp; ulong man; } Real;

static Real real_make(bool neg, int exp, ulong man) {
    Real r = {neg, false, false, exp, man};
    if (man) { uint z = clz(man); r.man <<= z; r.exp -= z; }
    return r;
}
static Real real_unpack(ulong bits, bool single) {
    uint m = single ? 23 : 52, e = single ? 8 : 11;
    int bias = (1 << (e - 1)) - 1, field = (bits >> m) & ((1 << e) - 1);
    ulong frac = bits & ((1UL << m) - 1);
    bool neg = bits >> (m + e) & 1;
    if (field == (1 << e) - 1) { Real r = {neg, frac == 0, frac != 0, 0, 0}; return r; }
    if (field == 0) return real_make(neg, 1 - bias + 63 - m, frac);
    return real_make(neg, field - bias, (frac | 1UL << m) << (63 - m));
}
// `sticky` says that nonzero bits were lost below man.
static ulong real_pack(Real r, bool sticky, bool single) {
    uint m = single ? 23 : 52, e = single ? 8 : 11;
    int bias = (1 << (e - 1)) - 1;
    ulong sign = (ulong)r.neg << (m + e), inf = (ulong)((1 << e) - 1) << m;
    if (r.nan) return sign | inf | 1UL << (m - 1);
    if (r.inf) return sign | inf;
    if (r.man == 0) return sign;
    int field = r.exp + bias;
    uint drop = 63 - m;
    if (field <= 0) { drop += 1 - field; field = 0; } // subnormal
    if (drop > 64) return sign;
    ulong kept = drop == 64 ? 0 : r.man >> drop;
    ulong mid = 1UL << (drop - 1), rest = drop == 64 ? r.man : r.man & ((1UL << drop) - 1);
    if (rest > mid || (rest == mid && (sticky || (kept & 1)))) kept++;
    // For normal numbers kept includes the leading one, which adds 1 to the field.
    ulong bits = (field > 0 ? (ulong)(field - 1) << m : 0) + kept;
    return sign | min(bits, inf);
}
static ulong real_resize(ulong bits, bool from_single, bool to_single) {
    return from_single == to_single ? bits : real_pack(real_unpack(bits, from_single), false, to_single);
}

static ulong shift_jam(ulong v, uint by) { return by == 0 ? v : by > 63 ? v != 0 : v >> by | ((v << (64 - by)) != 0); }

static ulong real_add(ulong x, ulong y) {
    Real a = real_unpack(x, false), b = real_unpack(y, false);
    if (a.nan || b.nan || (a.inf && b.inf && a.neg != b.neg)) { a.nan = true; return real_pack(a, false, false); }
    if (a.inf) return x;
    if (b.inf) return y;
    if (a.man == 0 && b.man == 0) return a.neg && b.neg ? x : 0;
    if (a.man == 0) return y;
    if (b.man == 0) return x;
    if (a.exp < b.exp || (a.exp == b.exp && a.man < b.man)) { Real t = a; a = b; b = t; }
    ulong p = a.man >> 1, q = shift_jam(b.man >> 1, a.exp - b.exp), sum = a.neg == b.neg ? p + q : p - q;
    if (sum == 0) return 0;
    return real_pack(real_make(a.neg, a.exp + 1, sum), false, false);
}
static ulong real_mul(ulong x, ulong y) {
    Real a = real_unpack(x, false), b = real_unpack(y, false);
    a.neg = a.neg != b.neg;
    if (a.nan || b.nan || (a.inf && !b.inf && b.man == 0) || (b.inf && !a.inf && a.man == 0)) a.nan = true;
    else if (a.inf || b.inf) a.inf = true;
    else {
        ulong high = mul_hi(a.man, b.man), low = a.man * b.man;
        a = real_make(a.neg, a.exp + b.exp + 1, high | (low != 0));
    }
    return real_pack(a, false, false);
}
static ulong real_div(ulong x, ulong y) {
    Real a = real_unpack(x, false), b = real_unpack(y, false);
    a.neg = a.neg != b.neg;
    bool za = !a.inf && a.man == 0, zb = !b.inf && b.man == 0;
    if (a.nan || b.nan || (a.inf && b.inf) || (za && zb)) a.nan = true;
    else if (a.inf || zb) a.inf = true;
    else if (b.inf || za) a.man = 0;
    else {
        // One bit at a time. The remainder stays below 2 * b.man; carry is its 65th bit.
        ulong rem = a.man, q = 0;
        bool carry = false;
        for (uint i = 0; i < 64; i++) {
            q <<= 1;
            if (carry || rem >= b.man) { rem -= b.man; q |= 1; }
            carry = rem >> 63;
            rem <<= 1;
        }
        a = real_make(a.neg, a.exp - b.exp, q | (carry || rem));
    }
    return real_pack(a, false, false);
}
static ulong real_neg(ulong x) { return x ^ 1UL << 63; }

// -1, 0 or 1, or 2 if either is not a number.
static int real_compare(ulong x, ulong y) {
    Real a = real_unpack(x, false), b = real_unpack(y, false);
    if (a.nan || b.nan) return 2;
    if ((x << 1) == 0 && (y << 1) == 0) return 0;
    long p = (long)x < 0 ? -(long)(x << 1 >> 1) : (long)x, q = (long)y < 0 ? -(long)(y << 1 >> 1) : (long)y;
    return p < q ? -1 : p > q;
}
static ulong real_from_int(ulong v, bool is_signed, bool single) {
    bool neg = is_signed && (long)v < 0;
    return real_pack(real_make(neg, 63, neg ? -v : v), false, single);
}
static ulong real_to_int(ulong x) {
    Real a = real_unpack(x, false);
    if (a.nan || a.inf || a.exp < 0 || a.man == 0) return 0;
    if (a.exp > 63) return 1UL << 63;
    ulong v = a.man >> (63 - a.exp);
    return a.neg ? -v : v;
}
