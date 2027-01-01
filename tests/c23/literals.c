int printf(const char *, ...);
#define P(s) show(#s, sizeof(s), sizeof((s)[0]), s)
static void show(const char *n, unsigned long long size, unsigned long long e, const void *p) {
    printf("%d %d:", (int)size, (int)e); for (int i = 0; i < (int)size; i++) printf(" %02x", ((const unsigned char *)p)[i]); printf("\n");
}
static const unsigned short w[] = u"é€😀\x1234\u20ac\U0001F600"; static unsigned u[4] = {U"😀"}; unsigned char b[] = u8"é\u00e9"; char c[3] = u8"\u20ac"; unsigned char d[] = "plain";
int main(void) {
    P("é\u00e9\u20ac\U0001F600"); P(L"é€😀 a\n"); P(u"é\u20ac😀"); P(U"é\u20ac😀\x12345678"); P(u8"é\u00e9 x"); P(u8"a" "é"); P("a" L"é"); P("x" U"€"); P(w); P(u); P(b); P(c); P(d);
    printf("%d %d %d %d %d %d\n", u'é', U'😀', L'€', u8'a', 'ab', u'\u20ac');
    printf("%d %d %d %d\n", (int)sizeof u'a', (int)sizeof U'a', (int)sizeof u8'a', (int)sizeof 'a');
    printf("%d %d %lld %d %u\n", 0b1011, 1'000'000, 0xffff'ffff'ffffll, 0'17, 0B1111'0000u);
    printf("%.3f %.3f %.3f %.1f\n", 1'234.5'6, 1e1'0, 0x1'0.8p0'1, 1'0.5f);
    printf("%d\n", sizeof 0b1111'1111'1111'1111'1111'1111'1111'1111 == 4);
    return 0;
}
