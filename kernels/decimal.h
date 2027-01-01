// ---- Decimal constants -------------------------------------------------------
// value = digits * 10^exp, computed exactly with big integers.
#define BIG 64
#define MAX_DIGITS 120 // later digits only matter as "not zero"

typedef struct { uint w[BIG], n; } Big; // n words are in use; the top one is not zero

static void big_mul_add(Big *b, uint m, uint add) {
    ulong carry = add;
    for (uint i = 0; i < b->n; i++) { carry += (ulong)b->w[i] * m; b->w[i] = (uint)carry; carry >>= 32; }
    if (carry) b->w[b->n++] = (uint)carry;
}
static void big_mul_pow10(Big *b, uint e) {
    for (; e >= 9; e -= 9) big_mul_add(b, 1000000000, 0);
    uint m = 1;
    while (e--) m *= 10;
    if (m > 1) big_mul_add(b, m, 0);
}
static uint big_bits(const Big *b) { return b->n ? 32 * b->n - clz(b->w[b->n - 1]) : 0; }
static void big_shl(Big *b, uint k) {
    uint words = k / 32, bits = k % 32, n = b->n + words + 1;
    for (uint i = n; i-- > 0;) {
        uint hi = i >= words && i - words < b->n ? b->w[i - words] : 0, lo = i > words ? b->w[i - words - 1] : 0;
        b->w[i] = bits ? hi << bits | lo >> (32 - bits) : hi;
    }
    b->n = b->w[n - 1] ? n : n - 1;
}
static bool big_ge(const Big *a, const Big *b) {
    if (a->n != b->n) return a->n > b->n;
    for (uint i = a->n; i-- > 0;) if (a->w[i] != b->w[i]) return a->w[i] > b->w[i];
    return true;
}
static void big_sub(Big *a, const Big *b) { // a >= b
    ulong borrow = 0;
    for (uint i = 0; i < a->n; i++) {
        ulong d = (ulong)a->w[i] - (i < b->n ? b->w[i] : 0) - borrow;
        a->w[i] = (uint)d;
        borrow = d >> 63;
    }
    while (a->n && a->w[a->n - 1] == 0) a->n--;
}

// Reads the floating constant at s[i..end), without its suffix. False if malformed.
static bool read_real(global const uchar *s, uint i, uint end, bool single, ulong *bits) {
    bool hex = i + 1 < end && s[i] == '0' && (s[i + 1] | 32) == 'x', dot = false, any = false, sticky = false;
    uint base = hex ? 16 : 10, used = 0, group = 0, grouped = 0;
    int exp = 0;
    Big num;
    num.n = 0;
    if (hex) i += 2;
    for (; i < end; i++) {
        uchar ch = s[i];
        if (any && separator(s, i, end, base)) continue;
        if (ch == '.') { if (dot) return false; dot = true; continue; }
        uint d = digit_value(ch);
        if (d >= base) break;
        any = true;
        if (used < MAX_DIGITS) {
            // Gather digits, and move them into num a word at a time.
            group = group * base + d;
            if (++grouped == (hex ? 7 : 9)) { big_mul_add(&num, hex ? 1u << 28 : 1000000000, group); group = grouped = 0; }
            if (used || d) used++;
            exp -= dot;
        } else { sticky |= d != 0; exp += !dot; }
    }
    if (!any) return false;
    if (grouped) {
        uint m = 1;
        for (uint k = 0; k < grouped; k++) m *= base;
        big_mul_add(&num, m, group);
    }
    if (hex) exp *= 4;
    if (i < end && (s[i] | 32) == (hex ? 'p' : 'e')) {
        i++;
        bool neg = i < end && s[i] == '-';
        if (i < end && (s[i] == '-' || s[i] == '+')) i++;
        if (i == end) return false;
        int e = 0;
        for (; i < end; i++) {
            if (separator(s, i, end, 10)) continue;
            if (digit_value(s[i]) > 9) break;
            e = min(e * 10 + s[i] - '0', 100000);
        }
        exp += neg ? -e : e;
    } else if (hex) return false; // hexadecimal constants need an exponent
    if (i != end) return false;
    uint nb = big_bits(&num);
    if (nb == 0) { *bits = 0; return true; }
    int two = 0; // the value is num / den * 2^two
    Big den;
    den.n = den.w[0] = 1;
    if (hex) two = exp;
    else if (exp >= 0) {
        if (exp > 310) { Real r = {false, true, false, 0, 0}; *bits = real_pack(r, false, single); return true; }
        big_mul_pow10(&num, exp);
    } else {
        if (exp < -480) { *bits = 0; return true; }
        big_mul_pow10(&den, -exp);
    }
    // Line up the top bits, then divide one bit at a time.
    nb = big_bits(&num);
    uint db = big_bits(&den);
    if (nb < db) big_shl(&num, db - nb); else big_shl(&den, nb - db);
    two += (int)nb - (int)db;
    ulong q = 0;
    for (uint k = 0; k < 64; k++) {
        q <<= 1;
        if (big_ge(&num, &den)) { big_sub(&num, &den); q |= 1; }
        big_shl(&num, 1);
    }
    if (big_bits(&num)) sticky = true;
    if (!(q >> 63)) { // the first digit was 0, so there is room for one more
        q <<= 1;
        if (big_ge(&num, &den)) { big_sub(&num, &den); q |= 1; }
        sticky |= big_bits(&num) != 0;
        two--;
    }
    *bits = real_pack(real_make(false, two, q), sticky, single);
    return true;
}
