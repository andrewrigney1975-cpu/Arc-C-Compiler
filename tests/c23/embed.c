// #embed and __has_embed.
#include <stdio.h>
#include <string.h>
#define DATA "../data/bytes.bin"
#define FEW 4
#define TWICE(x) ((x) * 2)
#define NOTHING "../data/empty.bin"
static const unsigned char all[] = {
#embed "../data/bytes.bin"
};
static const unsigned char few[] = {
#embed DATA limit(TWICE(FEW) + 1)
};
static const char text[] = {
#embed "../data/text.txt" /* with a zero at the end */ suffix(, '\0')
};
static const int around[] = {
#embed "../data/text.txt" limit(2) prefix(1, FEW, ) __suffix__(, 99)
};
static const int none[] = {
#embed NOTHING if_empty(7, 8) prefix(1,) suffix(,2)
};
static const int cut[] = { 5
#embed "../data/text.txt" limit(0) prefix(, 1)
};
static const unsigned char later[] = {
#embed "../data/bytes.bin" clang::offset(256)
};
struct pair { int a; unsigned char b[3]; } pair = {
#embed "../data/text.txt" limit(4)
};
static int sum(int a, int b, int c) { return a * 10000 + b * 100 + c; }
#if __has_embed("../data/bytes.bin") != __STDC_EMBED_FOUND__ || __has_embed(NOTHING) != __STDC_EMBED_EMPTY__ || __has_embed("no/such.bin") != __STDC_EMBED_NOT_FOUND__
#error
#endif
#if __has_embed("../data/bytes.bin" limit(FEW - 4)) != 2 || __has_embed(DATA limit(1) prefix((a, b)) suffix(c)) != 1 || __has_embed(DATA strange::thing(1)) != 0 || !defined __has_embed
#error
#endif
#if 0
#embed "no/such.bin" nonsense
#endif
int main(void) {
    int total = 0;
    for (size_t i = 0; i < sizeof all; i++) total = total * 31 % 1000003 + all[i];
    printf("%d %d %d %d\n", (int)sizeof all, total, all[255], all[259]);
    printf("%d %d %s %d\n", (int)sizeof few, few[8], text, (int)sizeof text);
    printf("%d %d %d %d %d\n", around[0], around[1], around[2], around[4], (int)(sizeof around / sizeof *around));
    printf("%d %d %d %d %d\n", (int)(sizeof none / sizeof *none), none[1], (int)(sizeof cut / sizeof *cut), (int)sizeof later, later[3]);
    printf("%d %d %d\n", pair.a, pair.b[0], pair.b[2]);
    printf("%d\n", sum(
#embed "../data/text.txt" limit(3)
    ));
    printf("%d\n", __LINE__);
    return 0;
}
