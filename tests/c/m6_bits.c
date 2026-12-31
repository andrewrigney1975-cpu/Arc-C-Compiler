// The width of a bit-field decides its type in arithmetic, not its declared type.
int printf(const char *, ...);
struct s {
    unsigned u5 : 5, u32 : 32; int i5 : 5, i32 : 32;
    unsigned long k5 : 5, k32 : 32; long l5 : 5, l32 : 32;
    unsigned long long q5 : 5, q31 : 31, q32 : 32, q33 : 33, q64 : 64;
    long long r5 : 5, r32 : 32, r33 : 33;
    unsigned char c5 : 5; short h5 : 5;
} s;
static void show(const char *name, int below, int above, int size) { printf(" %s %d%d%d", name, below, above, size); }
static void u5(void) {
    int a, b;
    printf("u5");
    s.u5 = 9; a = s.u5 - 100 < 0; b = -1 < s.u5; show("value", a, b, (int)sizeof(+s.u5));
    s.u5 = 9; a = (s.u5 = 9) - 100 < 0; b = -1 < (s.u5 = 9); show("assign", a, b, (int)sizeof(+(s.u5 = 9)));
    s.u5 = 9; a = (s.u5 += 1) - 100 < 0; b = -1 < (s.u5 += 1); show("add", a, b, (int)sizeof(+(s.u5 += 1)));
    s.u5 = 9; a = ++s.u5 - 100 < 0; b = -1 < ++s.u5; show("pre", a, b, (int)sizeof(+ ++s.u5));
    s.u5 = 9; a = s.u5++ - 100 < 0; b = -1 < s.u5++; show("post", a, b, (int)sizeof(+s.u5++));
    s.u5 = 9; a = (0, (s.u5)) - 100 < 0; b = -1 < (0, (s.u5)); show("comma", a, b, (int)sizeof(+(0, (s.u5))));
    s.u5 = 9; a = (s.u5 ? s.u5 : s.u5) - 100 < 0; b = -1 < (s.u5 ? s.u5 : s.u5); show("cond", a, b, (int)sizeof(+(s.u5 ? s.u5 : s.u5)));
    s.u5 = 13; s.u5 /= -3; printf(" div %lld", (long long)s.u5);
    s.u5 = 13; s.u5 %= -5; printf(" mod %lld", (long long)s.u5);
    s.u5 = 13; s.u5 *= 1.5; printf(" mul %lld", (long long)s.u5);
    s.u5 = 13; s.u5 <<= 1; printf(" shl %lld", (long long)s.u5);
    s.u5 = -1; printf(" top %lld %lld %d", (long long)s.u5, (long long)(s.u5 * 0.25), s.u5 >> 1 > 0); s.u5 >>= 1; printf(" shr %lld\n", (long long)s.u5);
}
static void u32(void) {
    int a, b;
    printf("u32");
    s.u32 = 9; a = s.u32 - 100 < 0; b = -1 < s.u32; show("value", a, b, (int)sizeof(+s.u32));
    s.u32 = 9; a = (s.u32 = 9) - 100 < 0; b = -1 < (s.u32 = 9); show("assign", a, b, (int)sizeof(+(s.u32 = 9)));
    s.u32 = 9; a = (s.u32 += 1) - 100 < 0; b = -1 < (s.u32 += 1); show("add", a, b, (int)sizeof(+(s.u32 += 1)));
    s.u32 = 9; a = ++s.u32 - 100 < 0; b = -1 < ++s.u32; show("pre", a, b, (int)sizeof(+ ++s.u32));
    s.u32 = 9; a = s.u32++ - 100 < 0; b = -1 < s.u32++; show("post", a, b, (int)sizeof(+s.u32++));
    s.u32 = 9; a = (0, (s.u32)) - 100 < 0; b = -1 < (0, (s.u32)); show("comma", a, b, (int)sizeof(+(0, (s.u32))));
    s.u32 = 9; a = (s.u32 ? s.u32 : s.u32) - 100 < 0; b = -1 < (s.u32 ? s.u32 : s.u32); show("cond", a, b, (int)sizeof(+(s.u32 ? s.u32 : s.u32)));
    s.u32 = 13; s.u32 /= -3; printf(" div %lld", (long long)s.u32);
    s.u32 = 13; s.u32 %= -5; printf(" mod %lld", (long long)s.u32);
    s.u32 = 13; s.u32 *= 1.5; printf(" mul %lld", (long long)s.u32);
    s.u32 = 13; s.u32 <<= 1; printf(" shl %lld", (long long)s.u32);
    s.u32 = -1; printf(" top %lld %lld %d", (long long)s.u32, (long long)(s.u32 * 0.25), s.u32 >> 1 > 0); s.u32 >>= 1; printf(" shr %lld\n", (long long)s.u32);
}
static void i5(void) {
    int a, b;
    printf("i5");
    s.i5 = 9; a = s.i5 - 100 < 0; b = -1 < s.i5; show("value", a, b, (int)sizeof(+s.i5));
    s.i5 = 9; a = (s.i5 = 9) - 100 < 0; b = -1 < (s.i5 = 9); show("assign", a, b, (int)sizeof(+(s.i5 = 9)));
    s.i5 = 9; a = (s.i5 += 1) - 100 < 0; b = -1 < (s.i5 += 1); show("add", a, b, (int)sizeof(+(s.i5 += 1)));
    s.i5 = 9; a = ++s.i5 - 100 < 0; b = -1 < ++s.i5; show("pre", a, b, (int)sizeof(+ ++s.i5));
    s.i5 = 9; a = s.i5++ - 100 < 0; b = -1 < s.i5++; show("post", a, b, (int)sizeof(+s.i5++));
    s.i5 = 9; a = (0, (s.i5)) - 100 < 0; b = -1 < (0, (s.i5)); show("comma", a, b, (int)sizeof(+(0, (s.i5))));
    s.i5 = 9; a = (s.i5 ? s.i5 : s.i5) - 100 < 0; b = -1 < (s.i5 ? s.i5 : s.i5); show("cond", a, b, (int)sizeof(+(s.i5 ? s.i5 : s.i5)));
    s.i5 = 13; s.i5 /= -3; printf(" div %lld", (long long)s.i5);
    s.i5 = 13; s.i5 %= -5; printf(" mod %lld", (long long)s.i5);
    s.i5 = 13; s.i5 *= 1.5; printf(" mul %lld", (long long)s.i5);
    s.i5 = 13; s.i5 <<= 1; printf(" shl %lld", (long long)s.i5);
    s.i5 = -1; printf(" top %lld %lld %d", (long long)s.i5, (long long)(s.i5 * 0.25), s.i5 >> 1 > 0); s.i5 >>= 1; printf(" shr %lld\n", (long long)s.i5);
}
static void i32(void) {
    int a, b;
    printf("i32");
    s.i32 = 9; a = s.i32 - 100 < 0; b = -1 < s.i32; show("value", a, b, (int)sizeof(+s.i32));
    s.i32 = 9; a = (s.i32 = 9) - 100 < 0; b = -1 < (s.i32 = 9); show("assign", a, b, (int)sizeof(+(s.i32 = 9)));
    s.i32 = 9; a = (s.i32 += 1) - 100 < 0; b = -1 < (s.i32 += 1); show("add", a, b, (int)sizeof(+(s.i32 += 1)));
    s.i32 = 9; a = ++s.i32 - 100 < 0; b = -1 < ++s.i32; show("pre", a, b, (int)sizeof(+ ++s.i32));
    s.i32 = 9; a = s.i32++ - 100 < 0; b = -1 < s.i32++; show("post", a, b, (int)sizeof(+s.i32++));
    s.i32 = 9; a = (0, (s.i32)) - 100 < 0; b = -1 < (0, (s.i32)); show("comma", a, b, (int)sizeof(+(0, (s.i32))));
    s.i32 = 9; a = (s.i32 ? s.i32 : s.i32) - 100 < 0; b = -1 < (s.i32 ? s.i32 : s.i32); show("cond", a, b, (int)sizeof(+(s.i32 ? s.i32 : s.i32)));
    s.i32 = 13; s.i32 /= -3; printf(" div %lld", (long long)s.i32);
    s.i32 = 13; s.i32 %= -5; printf(" mod %lld", (long long)s.i32);
    s.i32 = 13; s.i32 *= 1.5; printf(" mul %lld", (long long)s.i32);
    s.i32 = 13; s.i32 <<= 1; printf(" shl %lld", (long long)s.i32);
    s.i32 = -1; printf(" top %lld %lld %d", (long long)s.i32, (long long)(s.i32 * 0.25), s.i32 >> 1 > 0); s.i32 >>= 1; printf(" shr %lld\n", (long long)s.i32);
}
static void k5(void) {
    int a, b;
    printf("k5");
    s.k5 = 9; a = s.k5 - 100 < 0; b = -1 < s.k5; show("value", a, b, (int)sizeof(+s.k5));
    s.k5 = 9; a = (s.k5 = 9) - 100 < 0; b = -1 < (s.k5 = 9); show("assign", a, b, (int)sizeof(+(s.k5 = 9)));
    s.k5 = 9; a = (s.k5 += 1) - 100 < 0; b = -1 < (s.k5 += 1); show("add", a, b, (int)sizeof(+(s.k5 += 1)));
    s.k5 = 9; a = ++s.k5 - 100 < 0; b = -1 < ++s.k5; show("pre", a, b, (int)sizeof(+ ++s.k5));
    s.k5 = 9; a = s.k5++ - 100 < 0; b = -1 < s.k5++; show("post", a, b, (int)sizeof(+s.k5++));
    s.k5 = 9; a = (0, (s.k5)) - 100 < 0; b = -1 < (0, (s.k5)); show("comma", a, b, (int)sizeof(+(0, (s.k5))));
    s.k5 = 9; a = (s.k5 ? s.k5 : s.k5) - 100 < 0; b = -1 < (s.k5 ? s.k5 : s.k5); show("cond", a, b, (int)sizeof(+(s.k5 ? s.k5 : s.k5)));
    s.k5 = 13; s.k5 /= -3; printf(" div %lld", (long long)s.k5);
    s.k5 = 13; s.k5 %= -5; printf(" mod %lld", (long long)s.k5);
    s.k5 = 13; s.k5 *= 1.5; printf(" mul %lld", (long long)s.k5);
    s.k5 = 13; s.k5 <<= 1; printf(" shl %lld", (long long)s.k5);
    s.k5 = -1; printf(" top %lld %lld %d", (long long)s.k5, (long long)(s.k5 * 0.25), s.k5 >> 1 > 0); s.k5 >>= 1; printf(" shr %lld\n", (long long)s.k5);
}
static void k32(void) {
    int a, b;
    printf("k32");
    s.k32 = 9; a = s.k32 - 100 < 0; b = -1 < s.k32; show("value", a, b, (int)sizeof(+s.k32));
    s.k32 = 9; a = (s.k32 = 9) - 100 < 0; b = -1 < (s.k32 = 9); show("assign", a, b, (int)sizeof(+(s.k32 = 9)));
    s.k32 = 9; a = (s.k32 += 1) - 100 < 0; b = -1 < (s.k32 += 1); show("add", a, b, (int)sizeof(+(s.k32 += 1)));
    s.k32 = 9; a = ++s.k32 - 100 < 0; b = -1 < ++s.k32; show("pre", a, b, (int)sizeof(+ ++s.k32));
    s.k32 = 9; a = s.k32++ - 100 < 0; b = -1 < s.k32++; show("post", a, b, (int)sizeof(+s.k32++));
    s.k32 = 9; a = (0, (s.k32)) - 100 < 0; b = -1 < (0, (s.k32)); show("comma", a, b, (int)sizeof(+(0, (s.k32))));
    s.k32 = 9; a = (s.k32 ? s.k32 : s.k32) - 100 < 0; b = -1 < (s.k32 ? s.k32 : s.k32); show("cond", a, b, (int)sizeof(+(s.k32 ? s.k32 : s.k32)));
    s.k32 = 13; s.k32 /= -3; printf(" div %lld", (long long)s.k32);
    s.k32 = 13; s.k32 %= -5; printf(" mod %lld", (long long)s.k32);
    s.k32 = 13; s.k32 *= 1.5; printf(" mul %lld", (long long)s.k32);
    s.k32 = 13; s.k32 <<= 1; printf(" shl %lld", (long long)s.k32);
    s.k32 = -1; printf(" top %lld %lld %d", (long long)s.k32, (long long)(s.k32 * 0.25), s.k32 >> 1 > 0); s.k32 >>= 1; printf(" shr %lld\n", (long long)s.k32);
}
static void l5(void) {
    int a, b;
    printf("l5");
    s.l5 = 9; a = s.l5 - 100 < 0; b = -1 < s.l5; show("value", a, b, (int)sizeof(+s.l5));
    s.l5 = 9; a = (s.l5 = 9) - 100 < 0; b = -1 < (s.l5 = 9); show("assign", a, b, (int)sizeof(+(s.l5 = 9)));
    s.l5 = 9; a = (s.l5 += 1) - 100 < 0; b = -1 < (s.l5 += 1); show("add", a, b, (int)sizeof(+(s.l5 += 1)));
    s.l5 = 9; a = ++s.l5 - 100 < 0; b = -1 < ++s.l5; show("pre", a, b, (int)sizeof(+ ++s.l5));
    s.l5 = 9; a = s.l5++ - 100 < 0; b = -1 < s.l5++; show("post", a, b, (int)sizeof(+s.l5++));
    s.l5 = 9; a = (0, (s.l5)) - 100 < 0; b = -1 < (0, (s.l5)); show("comma", a, b, (int)sizeof(+(0, (s.l5))));
    s.l5 = 9; a = (s.l5 ? s.l5 : s.l5) - 100 < 0; b = -1 < (s.l5 ? s.l5 : s.l5); show("cond", a, b, (int)sizeof(+(s.l5 ? s.l5 : s.l5)));
    s.l5 = 13; s.l5 /= -3; printf(" div %lld", (long long)s.l5);
    s.l5 = 13; s.l5 %= -5; printf(" mod %lld", (long long)s.l5);
    s.l5 = 13; s.l5 *= 1.5; printf(" mul %lld", (long long)s.l5);
    s.l5 = 13; s.l5 <<= 1; printf(" shl %lld", (long long)s.l5);
    s.l5 = -1; printf(" top %lld %lld %d", (long long)s.l5, (long long)(s.l5 * 0.25), s.l5 >> 1 > 0); s.l5 >>= 1; printf(" shr %lld\n", (long long)s.l5);
}
static void l32(void) {
    int a, b;
    printf("l32");
    s.l32 = 9; a = s.l32 - 100 < 0; b = -1 < s.l32; show("value", a, b, (int)sizeof(+s.l32));
    s.l32 = 9; a = (s.l32 = 9) - 100 < 0; b = -1 < (s.l32 = 9); show("assign", a, b, (int)sizeof(+(s.l32 = 9)));
    s.l32 = 9; a = (s.l32 += 1) - 100 < 0; b = -1 < (s.l32 += 1); show("add", a, b, (int)sizeof(+(s.l32 += 1)));
    s.l32 = 9; a = ++s.l32 - 100 < 0; b = -1 < ++s.l32; show("pre", a, b, (int)sizeof(+ ++s.l32));
    s.l32 = 9; a = s.l32++ - 100 < 0; b = -1 < s.l32++; show("post", a, b, (int)sizeof(+s.l32++));
    s.l32 = 9; a = (0, (s.l32)) - 100 < 0; b = -1 < (0, (s.l32)); show("comma", a, b, (int)sizeof(+(0, (s.l32))));
    s.l32 = 9; a = (s.l32 ? s.l32 : s.l32) - 100 < 0; b = -1 < (s.l32 ? s.l32 : s.l32); show("cond", a, b, (int)sizeof(+(s.l32 ? s.l32 : s.l32)));
    s.l32 = 13; s.l32 /= -3; printf(" div %lld", (long long)s.l32);
    s.l32 = 13; s.l32 %= -5; printf(" mod %lld", (long long)s.l32);
    s.l32 = 13; s.l32 *= 1.5; printf(" mul %lld", (long long)s.l32);
    s.l32 = 13; s.l32 <<= 1; printf(" shl %lld", (long long)s.l32);
    s.l32 = -1; printf(" top %lld %lld %d", (long long)s.l32, (long long)(s.l32 * 0.25), s.l32 >> 1 > 0); s.l32 >>= 1; printf(" shr %lld\n", (long long)s.l32);
}
static void q5(void) {
    int a, b;
    printf("q5");
    s.q5 = 9; a = s.q5 - 100 < 0; b = -1 < s.q5; show("value", a, b, (int)sizeof(+s.q5));
    s.q5 = 9; a = (s.q5 = 9) - 100 < 0; b = -1 < (s.q5 = 9); show("assign", a, b, (int)sizeof(+(s.q5 = 9)));
    s.q5 = 9; a = (s.q5 += 1) - 100 < 0; b = -1 < (s.q5 += 1); show("add", a, b, (int)sizeof(+(s.q5 += 1)));
    s.q5 = 9; a = ++s.q5 - 100 < 0; b = -1 < ++s.q5; show("pre", a, b, (int)sizeof(+ ++s.q5));
    s.q5 = 9; a = s.q5++ - 100 < 0; b = -1 < s.q5++; show("post", a, b, (int)sizeof(+s.q5++));
    s.q5 = 9; a = (0, (s.q5)) - 100 < 0; b = -1 < (0, (s.q5)); show("comma", a, b, (int)sizeof(+(0, (s.q5))));
    s.q5 = 9; a = (s.q5 ? s.q5 : s.q5) - 100 < 0; b = -1 < (s.q5 ? s.q5 : s.q5); show("cond", a, b, (int)sizeof(+(s.q5 ? s.q5 : s.q5)));
    s.q5 = 13; s.q5 /= -3; printf(" div %lld", (long long)s.q5);
    s.q5 = 13; s.q5 %= -5; printf(" mod %lld", (long long)s.q5);
    s.q5 = 13; s.q5 *= 1.5; printf(" mul %lld", (long long)s.q5);
    s.q5 = 13; s.q5 <<= 1; printf(" shl %lld", (long long)s.q5);
    s.q5 = -1; printf(" top %lld %lld %d", (long long)s.q5, (long long)(s.q5 * 0.25), s.q5 >> 1 > 0); s.q5 >>= 1; printf(" shr %lld\n", (long long)s.q5);
}
static void q31(void) {
    int a, b;
    printf("q31");
    s.q31 = 9; a = s.q31 - 100 < 0; b = -1 < s.q31; show("value", a, b, (int)sizeof(+s.q31));
    s.q31 = 9; a = (s.q31 = 9) - 100 < 0; b = -1 < (s.q31 = 9); show("assign", a, b, (int)sizeof(+(s.q31 = 9)));
    s.q31 = 9; a = (s.q31 += 1) - 100 < 0; b = -1 < (s.q31 += 1); show("add", a, b, (int)sizeof(+(s.q31 += 1)));
    s.q31 = 9; a = ++s.q31 - 100 < 0; b = -1 < ++s.q31; show("pre", a, b, (int)sizeof(+ ++s.q31));
    s.q31 = 9; a = s.q31++ - 100 < 0; b = -1 < s.q31++; show("post", a, b, (int)sizeof(+s.q31++));
    s.q31 = 9; a = (0, (s.q31)) - 100 < 0; b = -1 < (0, (s.q31)); show("comma", a, b, (int)sizeof(+(0, (s.q31))));
    s.q31 = 9; a = (s.q31 ? s.q31 : s.q31) - 100 < 0; b = -1 < (s.q31 ? s.q31 : s.q31); show("cond", a, b, (int)sizeof(+(s.q31 ? s.q31 : s.q31)));
    s.q31 = 13; s.q31 /= -3; printf(" div %lld", (long long)s.q31);
    s.q31 = 13; s.q31 %= -5; printf(" mod %lld", (long long)s.q31);
    s.q31 = 13; s.q31 *= 1.5; printf(" mul %lld", (long long)s.q31);
    s.q31 = 13; s.q31 <<= 1; printf(" shl %lld", (long long)s.q31);
    s.q31 = -1; printf(" top %lld %lld %d", (long long)s.q31, (long long)(s.q31 * 0.25), s.q31 >> 1 > 0); s.q31 >>= 1; printf(" shr %lld\n", (long long)s.q31);
}
static void q32(void) {
    int a, b;
    printf("q32");
    s.q32 = 9; a = s.q32 - 100 < 0; b = -1 < s.q32; show("value", a, b, (int)sizeof(+s.q32));
    s.q32 = 9; a = (s.q32 = 9) - 100 < 0; b = -1 < (s.q32 = 9); show("assign", a, b, (int)sizeof(+(s.q32 = 9)));
    s.q32 = 9; a = (s.q32 += 1) - 100 < 0; b = -1 < (s.q32 += 1); show("add", a, b, (int)sizeof(+(s.q32 += 1)));
    s.q32 = 9; a = ++s.q32 - 100 < 0; b = -1 < ++s.q32; show("pre", a, b, (int)sizeof(+ ++s.q32));
    s.q32 = 9; a = s.q32++ - 100 < 0; b = -1 < s.q32++; show("post", a, b, (int)sizeof(+s.q32++));
    s.q32 = 9; a = (0, (s.q32)) - 100 < 0; b = -1 < (0, (s.q32)); show("comma", a, b, (int)sizeof(+(0, (s.q32))));
    s.q32 = 9; a = (s.q32 ? s.q32 : s.q32) - 100 < 0; b = -1 < (s.q32 ? s.q32 : s.q32); show("cond", a, b, (int)sizeof(+(s.q32 ? s.q32 : s.q32)));
    s.q32 = 13; s.q32 /= -3; printf(" div %lld", (long long)s.q32);
    s.q32 = 13; s.q32 %= -5; printf(" mod %lld", (long long)s.q32);
    s.q32 = 13; s.q32 *= 1.5; printf(" mul %lld", (long long)s.q32);
    s.q32 = 13; s.q32 <<= 1; printf(" shl %lld", (long long)s.q32);
    s.q32 = -1; printf(" top %lld %lld %d", (long long)s.q32, (long long)(s.q32 * 0.25), s.q32 >> 1 > 0); s.q32 >>= 1; printf(" shr %lld\n", (long long)s.q32);
}
static void q33(void) {
    int a, b;
    printf("q33");
    s.q33 = 9; a = s.q33 - 100 < 0; b = -1 < s.q33; show("value", a, b, (int)sizeof(+s.q33));
    s.q33 = 9; a = (s.q33 = 9) - 100 < 0; b = -1 < (s.q33 = 9); show("assign", a, b, (int)sizeof(+(s.q33 = 9)));
    s.q33 = 9; a = (s.q33 += 1) - 100 < 0; b = -1 < (s.q33 += 1); show("add", a, b, (int)sizeof(+(s.q33 += 1)));
    s.q33 = 9; a = ++s.q33 - 100 < 0; b = -1 < ++s.q33; show("pre", a, b, (int)sizeof(+ ++s.q33));
    s.q33 = 9; a = s.q33++ - 100 < 0; b = -1 < s.q33++; show("post", a, b, (int)sizeof(+s.q33++));
    s.q33 = 9; a = (0, (s.q33)) - 100 < 0; b = -1 < (0, (s.q33)); show("comma", a, b, (int)sizeof(+(0, (s.q33))));
    s.q33 = 9; a = (s.q33 ? s.q33 : s.q33) - 100 < 0; b = -1 < (s.q33 ? s.q33 : s.q33); show("cond", a, b, (int)sizeof(+(s.q33 ? s.q33 : s.q33)));
    s.q33 = 13; s.q33 /= -3; printf(" div %lld", (long long)s.q33);
    s.q33 = 13; s.q33 %= -5; printf(" mod %lld", (long long)s.q33);
    s.q33 = 13; s.q33 *= 1.5; printf(" mul %lld", (long long)s.q33);
    s.q33 = 13; s.q33 <<= 1; printf(" shl %lld", (long long)s.q33);
    s.q33 = -1; printf(" top %lld %lld %d", (long long)s.q33, (long long)(s.q33 * 0.25), s.q33 >> 1 > 0); s.q33 >>= 1; printf(" shr %lld\n", (long long)s.q33);
}
static void q64(void) {
    int a, b;
    printf("q64");
    s.q64 = 9; a = s.q64 - 100 < 0; b = -1 < s.q64; show("value", a, b, (int)sizeof(+s.q64));
    s.q64 = 9; a = (s.q64 = 9) - 100 < 0; b = -1 < (s.q64 = 9); show("assign", a, b, (int)sizeof(+(s.q64 = 9)));
    s.q64 = 9; a = (s.q64 += 1) - 100 < 0; b = -1 < (s.q64 += 1); show("add", a, b, (int)sizeof(+(s.q64 += 1)));
    s.q64 = 9; a = ++s.q64 - 100 < 0; b = -1 < ++s.q64; show("pre", a, b, (int)sizeof(+ ++s.q64));
    s.q64 = 9; a = s.q64++ - 100 < 0; b = -1 < s.q64++; show("post", a, b, (int)sizeof(+s.q64++));
    s.q64 = 9; a = (0, (s.q64)) - 100 < 0; b = -1 < (0, (s.q64)); show("comma", a, b, (int)sizeof(+(0, (s.q64))));
    s.q64 = 9; a = (s.q64 ? s.q64 : s.q64) - 100 < 0; b = -1 < (s.q64 ? s.q64 : s.q64); show("cond", a, b, (int)sizeof(+(s.q64 ? s.q64 : s.q64)));
    s.q64 = 13; s.q64 /= -3; printf(" div %lld", (long long)s.q64);
    s.q64 = 13; s.q64 %= -5; printf(" mod %lld", (long long)s.q64);
    s.q64 = 13; s.q64 *= 1.5; printf(" mul %lld", (long long)s.q64);
    s.q64 = 13; s.q64 <<= 1; printf(" shl %lld", (long long)s.q64);
    s.q64 = -1; printf(" top %lld %lld %d", (long long)s.q64, (long long)(s.q64 * 0.25), s.q64 >> 1 > 0); s.q64 >>= 1; printf(" shr %lld\n", (long long)s.q64);
}
static void r5(void) {
    int a, b;
    printf("r5");
    s.r5 = 9; a = s.r5 - 100 < 0; b = -1 < s.r5; show("value", a, b, (int)sizeof(+s.r5));
    s.r5 = 9; a = (s.r5 = 9) - 100 < 0; b = -1 < (s.r5 = 9); show("assign", a, b, (int)sizeof(+(s.r5 = 9)));
    s.r5 = 9; a = (s.r5 += 1) - 100 < 0; b = -1 < (s.r5 += 1); show("add", a, b, (int)sizeof(+(s.r5 += 1)));
    s.r5 = 9; a = ++s.r5 - 100 < 0; b = -1 < ++s.r5; show("pre", a, b, (int)sizeof(+ ++s.r5));
    s.r5 = 9; a = s.r5++ - 100 < 0; b = -1 < s.r5++; show("post", a, b, (int)sizeof(+s.r5++));
    s.r5 = 9; a = (0, (s.r5)) - 100 < 0; b = -1 < (0, (s.r5)); show("comma", a, b, (int)sizeof(+(0, (s.r5))));
    s.r5 = 9; a = (s.r5 ? s.r5 : s.r5) - 100 < 0; b = -1 < (s.r5 ? s.r5 : s.r5); show("cond", a, b, (int)sizeof(+(s.r5 ? s.r5 : s.r5)));
    s.r5 = 13; s.r5 /= -3; printf(" div %lld", (long long)s.r5);
    s.r5 = 13; s.r5 %= -5; printf(" mod %lld", (long long)s.r5);
    s.r5 = 13; s.r5 *= 1.5; printf(" mul %lld", (long long)s.r5);
    s.r5 = 13; s.r5 <<= 1; printf(" shl %lld", (long long)s.r5);
    s.r5 = -1; printf(" top %lld %lld %d", (long long)s.r5, (long long)(s.r5 * 0.25), s.r5 >> 1 > 0); s.r5 >>= 1; printf(" shr %lld\n", (long long)s.r5);
}
static void r32(void) {
    int a, b;
    printf("r32");
    s.r32 = 9; a = s.r32 - 100 < 0; b = -1 < s.r32; show("value", a, b, (int)sizeof(+s.r32));
    s.r32 = 9; a = (s.r32 = 9) - 100 < 0; b = -1 < (s.r32 = 9); show("assign", a, b, (int)sizeof(+(s.r32 = 9)));
    s.r32 = 9; a = (s.r32 += 1) - 100 < 0; b = -1 < (s.r32 += 1); show("add", a, b, (int)sizeof(+(s.r32 += 1)));
    s.r32 = 9; a = ++s.r32 - 100 < 0; b = -1 < ++s.r32; show("pre", a, b, (int)sizeof(+ ++s.r32));
    s.r32 = 9; a = s.r32++ - 100 < 0; b = -1 < s.r32++; show("post", a, b, (int)sizeof(+s.r32++));
    s.r32 = 9; a = (0, (s.r32)) - 100 < 0; b = -1 < (0, (s.r32)); show("comma", a, b, (int)sizeof(+(0, (s.r32))));
    s.r32 = 9; a = (s.r32 ? s.r32 : s.r32) - 100 < 0; b = -1 < (s.r32 ? s.r32 : s.r32); show("cond", a, b, (int)sizeof(+(s.r32 ? s.r32 : s.r32)));
    s.r32 = 13; s.r32 /= -3; printf(" div %lld", (long long)s.r32);
    s.r32 = 13; s.r32 %= -5; printf(" mod %lld", (long long)s.r32);
    s.r32 = 13; s.r32 *= 1.5; printf(" mul %lld", (long long)s.r32);
    s.r32 = 13; s.r32 <<= 1; printf(" shl %lld", (long long)s.r32);
    s.r32 = -1; printf(" top %lld %lld %d", (long long)s.r32, (long long)(s.r32 * 0.25), s.r32 >> 1 > 0); s.r32 >>= 1; printf(" shr %lld\n", (long long)s.r32);
}
static void r33(void) {
    int a, b;
    printf("r33");
    s.r33 = 9; a = s.r33 - 100 < 0; b = -1 < s.r33; show("value", a, b, (int)sizeof(+s.r33));
    s.r33 = 9; a = (s.r33 = 9) - 100 < 0; b = -1 < (s.r33 = 9); show("assign", a, b, (int)sizeof(+(s.r33 = 9)));
    s.r33 = 9; a = (s.r33 += 1) - 100 < 0; b = -1 < (s.r33 += 1); show("add", a, b, (int)sizeof(+(s.r33 += 1)));
    s.r33 = 9; a = ++s.r33 - 100 < 0; b = -1 < ++s.r33; show("pre", a, b, (int)sizeof(+ ++s.r33));
    s.r33 = 9; a = s.r33++ - 100 < 0; b = -1 < s.r33++; show("post", a, b, (int)sizeof(+s.r33++));
    s.r33 = 9; a = (0, (s.r33)) - 100 < 0; b = -1 < (0, (s.r33)); show("comma", a, b, (int)sizeof(+(0, (s.r33))));
    s.r33 = 9; a = (s.r33 ? s.r33 : s.r33) - 100 < 0; b = -1 < (s.r33 ? s.r33 : s.r33); show("cond", a, b, (int)sizeof(+(s.r33 ? s.r33 : s.r33)));
    s.r33 = 13; s.r33 /= -3; printf(" div %lld", (long long)s.r33);
    s.r33 = 13; s.r33 %= -5; printf(" mod %lld", (long long)s.r33);
    s.r33 = 13; s.r33 *= 1.5; printf(" mul %lld", (long long)s.r33);
    s.r33 = 13; s.r33 <<= 1; printf(" shl %lld", (long long)s.r33);
    s.r33 = -1; printf(" top %lld %lld %d", (long long)s.r33, (long long)(s.r33 * 0.25), s.r33 >> 1 > 0); s.r33 >>= 1; printf(" shr %lld\n", (long long)s.r33);
}
static void c5(void) {
    int a, b;
    printf("c5");
    s.c5 = 9; a = s.c5 - 100 < 0; b = -1 < s.c5; show("value", a, b, (int)sizeof(+s.c5));
    s.c5 = 9; a = (s.c5 = 9) - 100 < 0; b = -1 < (s.c5 = 9); show("assign", a, b, (int)sizeof(+(s.c5 = 9)));
    s.c5 = 9; a = (s.c5 += 1) - 100 < 0; b = -1 < (s.c5 += 1); show("add", a, b, (int)sizeof(+(s.c5 += 1)));
    s.c5 = 9; a = ++s.c5 - 100 < 0; b = -1 < ++s.c5; show("pre", a, b, (int)sizeof(+ ++s.c5));
    s.c5 = 9; a = s.c5++ - 100 < 0; b = -1 < s.c5++; show("post", a, b, (int)sizeof(+s.c5++));
    s.c5 = 9; a = (0, (s.c5)) - 100 < 0; b = -1 < (0, (s.c5)); show("comma", a, b, (int)sizeof(+(0, (s.c5))));
    s.c5 = 9; a = (s.c5 ? s.c5 : s.c5) - 100 < 0; b = -1 < (s.c5 ? s.c5 : s.c5); show("cond", a, b, (int)sizeof(+(s.c5 ? s.c5 : s.c5)));
    s.c5 = 13; s.c5 /= -3; printf(" div %lld", (long long)s.c5);
    s.c5 = 13; s.c5 %= -5; printf(" mod %lld", (long long)s.c5);
    s.c5 = 13; s.c5 *= 1.5; printf(" mul %lld", (long long)s.c5);
    s.c5 = 13; s.c5 <<= 1; printf(" shl %lld", (long long)s.c5);
    s.c5 = -1; printf(" top %lld %lld %d", (long long)s.c5, (long long)(s.c5 * 0.25), s.c5 >> 1 > 0); s.c5 >>= 1; printf(" shr %lld\n", (long long)s.c5);
}
static void h5(void) {
    int a, b;
    printf("h5");
    s.h5 = 9; a = s.h5 - 100 < 0; b = -1 < s.h5; show("value", a, b, (int)sizeof(+s.h5));
    s.h5 = 9; a = (s.h5 = 9) - 100 < 0; b = -1 < (s.h5 = 9); show("assign", a, b, (int)sizeof(+(s.h5 = 9)));
    s.h5 = 9; a = (s.h5 += 1) - 100 < 0; b = -1 < (s.h5 += 1); show("add", a, b, (int)sizeof(+(s.h5 += 1)));
    s.h5 = 9; a = ++s.h5 - 100 < 0; b = -1 < ++s.h5; show("pre", a, b, (int)sizeof(+ ++s.h5));
    s.h5 = 9; a = s.h5++ - 100 < 0; b = -1 < s.h5++; show("post", a, b, (int)sizeof(+s.h5++));
    s.h5 = 9; a = (0, (s.h5)) - 100 < 0; b = -1 < (0, (s.h5)); show("comma", a, b, (int)sizeof(+(0, (s.h5))));
    s.h5 = 9; a = (s.h5 ? s.h5 : s.h5) - 100 < 0; b = -1 < (s.h5 ? s.h5 : s.h5); show("cond", a, b, (int)sizeof(+(s.h5 ? s.h5 : s.h5)));
    s.h5 = 13; s.h5 /= -3; printf(" div %lld", (long long)s.h5);
    s.h5 = 13; s.h5 %= -5; printf(" mod %lld", (long long)s.h5);
    s.h5 = 13; s.h5 *= 1.5; printf(" mul %lld", (long long)s.h5);
    s.h5 = 13; s.h5 <<= 1; printf(" shl %lld", (long long)s.h5);
    s.h5 = -1; printf(" top %lld %lld %d", (long long)s.h5, (long long)(s.h5 * 0.25), s.h5 >> 1 > 0); s.h5 >>= 1; printf(" shr %lld\n", (long long)s.h5);
}
int main(void) {
    u5(); u32(); i5(); i32(); k5(); k32(); l5(); l32(); q5(); q31(); q32(); q33(); q64(); r5(); r32(); r33(); c5(); h5();
    struct s *p = &s; short g = -6042; p->q5 = 3;
    switch (g <= (p->q5 & p->q5)) { case 1: printf("signed\n"); break; default: printf("unsigned\n"); }
    return 0;
}
