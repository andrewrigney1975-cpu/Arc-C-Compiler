// The less common parts of the C99 library.
#include <errno.h>
#include <fenv.h>
#include <inttypes.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wchar.h>
#include <wctype.h>
static int scan(const char *from, const char *format, ...) { va_list a; va_start(a, format); int n = vsscanf(from, format, a); va_end(a); return n; }
static int wscan(const wchar_t *from, const wchar_t *format, ...) { va_list a; va_start(a, format); int n = vswscanf(from, format, a); va_end(a); return n; }
static int print(wchar_t *to, size_t size, const wchar_t *format, ...) { va_list a; va_start(a, format); int n = vswprintf(to, size, format, a); va_end(a); return n; }
int main(void) {
    int a = 0, b = 0, n; char s[40] = "", t[40] = ""; double d = 0; wchar_t w[80], *rest; char *end;
    n = scan("12 abc x]y 3.5 %7", "%d %s %[]xy] %*f %%%d", &a, s, t, &b); printf("%d %d %s %s %d\n", n, a, s, t, b);
    n = scan("", "%d", &a); printf("%d\n", n); n = wscan(L"5 word 2.25", L"%d %ls %lf", &a, w, &d); printf("%d %d %ls %g\n", n, a, w, d);
    printf("%d %d %d\n", print(w, 80, L"%d-%ls-%c", 42, L"wide", 'x'), (int)wcslen(w), print(w, 4, L"%d", 123456) < 0);
    wcscpy(w, L"one,two;;three"); for (wchar_t *p = wcstok(w, L",;", &rest); p; p = wcstok(0, L",;", &rest)) printf("[%ls]", p); puts("");
    printf("%ls %ls %d %d\n", wcschr(L"hello", L'l'), wcsstr(L"a needle here", L"needle"), (int)wcsspn(L"aabbc", L"ab"), (int)wcscspn(L"xyz1", L"0123"));
    printf("%ls %ls %d %d\n", wcsrchr(L"a/b/c", L'/'), wcspbrk(L"key=value", L"=:"), wcsncmp(L"abcd", L"abce", 3), wcscmp(L"a", L"b") < 0);
    wmemset(w, L'z', 5); w[5] = 0; wmemcpy(w + 1, L"ab", 2); wmemmove(w + 2, w, 3); printf("%ls %d %d\n", w, wmemcmp(L"ab", L"ac", 2), (int)(wmemchr(w, L'b', 5) - w)); wcsncat(w, L"12345", 2); printf("%ls\n", w);
    printf("%ld %lu %lld %llu %g %g\n", wcstol(L" -77x", &rest, 10), wcstoul(L"ff", 0, 16), wcstoll(L"-9000000000", 0, 0), wcstoull(L"0777", 0, 0), wcstod(L"1.5e3z", 0), (double)wcstof(L"0.25", 0)); printf("%ls\n", rest);
    errno = 0; printf("%lld", strtoll("99999999999999999999", &end, 10)); printf(" %d %d\n", errno == ERANGE, *end); errno = 0; printf("%llu", strtoull("-1", 0, 10)); printf(" %d\n", errno);
    printf("%" PRIdMAX " %" PRIuMAX " %" PRIdMAX "\n", strtoimax("-123456789012", 0, 10), strtoumax("0xffffffffff", 0, 0), wcstoimax(L"77", 0, 8)); imaxdiv_t q = imaxdiv(-17, 5); printf("%d %d\n", (int)q.quot, (int)q.rem);
    mbstate_t state = {0}; wchar_t c; const char *from = "abc"; const wchar_t *wide = L"xyz"; printf("%d %d %d ", (int)mbrtowc(&c, "q", 1, &state), c, mbsinit(&state)); printf("%d %ls ", (int)mbsrtowcs(w, &from, 80, &state), w); printf("%d %s %d %d\n", (int)wcsrtombs(s, &wide, 40, &state), s, btowc('a'), wctob(L'b'));
    for (const char *k = "alnum\0alpha\0blank\0cntrl\0digit\0graph\0lower\0print\0punct\0space\0upper\0xdigit\0"; *k; k += strlen(k) + 1) { unsigned h = 0; for (int i = 0; i < 128; i++) h = h * 3 + (iswctype(i, wctype(k)) != 0); printf("%x ", h); }
    unsigned h = 0; for (int i = 0; i < 128; i++) h = h * 5 + !!iswalnum(i) + !!iswblank(i) * 2 + !!iswcntrl(i) + !!iswgraph(i) + !!iswlower(i) + !!iswprint(i) + !!iswpunct(i) + !!iswupper(i) + !!iswxdigit(i); printf("%x %c%c\n", h, towctrans('a', wctrans("toupper")), towctrans('Q', wctrans("tolower")));
    struct tm day = {.tm_year = 124, .tm_mon = 1, .tm_mday = 29}; wcsftime(w, 80, L"%Y-%m-%d", &day); printf("%ls\n", w);
    volatile double one = 1, three = 3, zero = 0, big = 1e300; feclearexcept(FE_ALL_EXCEPT); one / zero; printf("%d ", fetestexcept(FE_ALL_EXCEPT) == FE_DIVBYZERO); big * big; printf("%d %d\n", fetestexcept(FE_OVERFLOW) != 0, fetestexcept(FE_INVALID));
    fesetround(FE_UPWARD); double up = one / three; printf("%d ", fegetround() == FE_UPWARD); fesetround(FE_DOWNWARD); double down = one / three; fesetround(FE_TONEAREST); printf("%d %d\n", up > down, (up - down) * 18014398509481984.0 == 1);
    fenv_t env; feraiseexcept(FE_INVALID); feholdexcept(&env); printf("%d ", fetestexcept(FE_ALL_EXCEPT)); feraiseexcept(FE_DIVBYZERO); feupdateenv(&env); printf("%d\n", fetestexcept(FE_INVALID | FE_DIVBYZERO) == (FE_INVALID | FE_DIVBYZERO)); fesetround(FE_UPWARD); fesetenv(FE_DFL_ENV); printf("%d %d\n", fegetround() == FE_TONEAREST, fetestexcept(FE_ALL_EXCEPT)); fexcept_t flag; feraiseexcept(FE_OVERFLOW); fegetexceptflag(&flag, FE_OVERFLOW); feclearexcept(FE_ALL_EXCEPT); fesetexceptflag(&flag, FE_OVERFLOW); printf("%d\n", fetestexcept(FE_OVERFLOW) != 0);
    long double whole, part = modfl(3.75L, &whole); int e, qu; printf("%.3f %.3f %.6f %.6f %.6f\n", (double)whole, (double)part, (double)sinl(1), (double)powl(2, 0.5L), (double)fmal(2, 3, 4)); printf("%.4f %d %.4f %.4f ", (double)frexpl(10, &e), e, (double)ldexpl(1.5L, 3), (double)scalbnl(1, 4)); printf("%d %.3f\n", ilogbl(100), (double)remquol(7, 2, &qu));
    printf("%d %d %d\n", nextafterf(1, 2) > 1, nexttoward(1, 2) > 1, (int)((nextafterf(1, 2) - 1) * 8388608)); printf("%ld %ld %lld %g %g %d\n", lrintf(2.5f), lroundf(2.5f), llroundl(-2.5L), scalbln(1, 10L), (double)scalblnf(1, 3), ilogbf(0.1f)); printf("%.5f %.5f %.5f %.5f\n", (double)erff(0.5f), (double)tgammaf(4.5f), (double)log1pf(0.1f), (double)acoshf(2));
    return 0;
}
