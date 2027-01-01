// What C23 adds to the preprocessor.
int printf(const char *, ...);
#define TEXT(...) TEXT_(__VA_ARGS__)
#define TEXT_(...) #__VA_ARGS__
#define EMPTY
#define SUM(a, ...) (a __VA_OPT__(+ __VA_ARGS__))
#define CALL(f, ...) f(1 __VA_OPT__(,) __VA_ARGS__)
#define QUOTE(a, ...) #__VA_OPT__( a  b __VA_ARGS__ )
#define JOIN(a, ...) x ## __VA_OPT__(a y) ## z
#define BAD . ## x
#define LAZY(a, ...) [__VA_OPT__(a)]
#define SHOW(x) printf("%s\n", TEXT(x))
#if __STDC_VERSION__ != 202311L || !defined __has_include || !defined __has_c_attribute || !true || false
#error
#endif
#if 0
it's the 1990's
#elifdef NOTHING
#error
#elifndef NOTHING
#define FIRST 1
#elifdef EMPTY
#error
#endif
#ifdef NOTHING
#elifdef EMPTY
#define SECOND 2
#else
#error
#endif
#ifdef EMPTY
#elifndef
#else
#endif
#warning this changes nothing
#define HEADER <stdio.h>
#if !__has_include(<stdio.h>) || !__has_include(HEADER) || __has_include("no such file") || __has_include(<no/such/file.h>)
#error
#endif
#if __has_c_attribute(nodiscard) != 202003L || __has_c_attribute(__deprecated__) != 201904L || __has_c_attribute(nonsense)
#error
#endif
#if 0b1000'0001 != 129 || 1'000 != 1000 || u8'a' != 97 || u'\x1234' != 0x1234
#error
#endif
int three(int a, ...) { return a + 2; }
int main(void) {
    printf("%d %d %d %d\n", SUM(1), SUM(1, 2), SUM(1, EMPTY), SUM(1, 2 + 3, 4));
    printf("%d %d %d\n", CALL(three), CALL(three, 5), FIRST + SECOND);
    SHOW(QUOTE(1)); SHOW(QUOTE(1, 2)); SHOW(QUOTE(EMPTY, "q\n", 3));
    SHOW(JOIN(1)); SHOW(JOIN(1, 2)); SHOW(JOIN(EMPTY, 2)); SHOW(LAZY(BAD)); SHOW(LAZY(1, 2));
    return 0;
}
