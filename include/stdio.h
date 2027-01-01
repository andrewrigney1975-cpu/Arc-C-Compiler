#pragma once
#include <stdarg.h>
#include <stddef.h>
typedef struct _iobuf { char *_ptr; int _cnt; char *_base; int _flag, _file, _charbuf, _bufsiz; char *_tmpfname; } FILE;
typedef long long fpos_t;
FILE *__iob_func(void);
#define stdin (&__iob_func()[0])
#define stdout (&__iob_func()[1])
#define stderr (&__iob_func()[2])
#define EOF (-1)
#define BUFSIZ 512
#define FILENAME_MAX 260
#define FOPEN_MAX 20
#define L_tmpnam 260
#define TMP_MAX 32767
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define _IOFBF 0
#define _IOLBF 64
#define _IONBF 4
void clearerr(FILE *);
int fclose(FILE *);
int feof(FILE *);
int ferror(FILE *);
int fflush(FILE *);
int fgetc(FILE *);
int fgetpos(FILE *restrict, fpos_t *restrict);
char *fgets(char *restrict, int, FILE *restrict);
FILE *fopen(const char *restrict, const char *restrict);
int fprintf(FILE *restrict, const char *restrict, ...);
int fputc(int, FILE *);
int fputs(const char *restrict, FILE *restrict);
size_t fread(void *restrict, size_t, size_t, FILE *restrict);
FILE *freopen(const char *restrict, const char *restrict, FILE *restrict);
int fscanf(FILE *restrict, const char *restrict, ...);
int fseek(FILE *, long, int);
int fsetpos(FILE *, const fpos_t *);
long ftell(FILE *);
size_t fwrite(const void *restrict, size_t, size_t, FILE *restrict);
int getc(FILE *);
int getchar(void);
char *gets(char *);
void perror(const char *);
int printf(const char *restrict, ...);
int putc(int, FILE *);
int putchar(int);
int puts(const char *);
int remove(const char *);
int rename(const char *, const char *);
void rewind(FILE *);
int scanf(const char *restrict, ...);
void setbuf(FILE *restrict, char *restrict);
int setvbuf(FILE *restrict, char *restrict, int, size_t);
int sprintf(char *restrict, const char *restrict, ...);
int sscanf(const char *restrict, const char *restrict, ...);
FILE *tmpfile(void);
char *tmpnam(char *);
int ungetc(int, FILE *);
int vfprintf(FILE *restrict, const char *restrict, va_list);
int vprintf(const char *restrict, va_list);
int vsprintf(char *restrict, const char *restrict, va_list);

// The DLL's own functions neither end truncated text nor return its full length.
int _vsnprintf(char *, size_t, const char *, va_list);
int _vscprintf(const char *, va_list);
static int __arccc_vsnprintf(char *restrict to, size_t size, const char *restrict format, va_list args) {
    if (size) { _vsnprintf(to, size, format, args); to[size - 1] = 0; }
    return _vscprintf(format, args);
}
static int __arccc_snprintf(char *restrict to, size_t size, const char *restrict format, ...) {
    va_list args;
    va_start(args, format);
    return __arccc_vsnprintf(to, size, format, args);
}
// The arguments of scanf are all pointers, so they can be passed on one by one.
static int __arccc_targets(const char *f, va_list args, void **to) {
    int n = 0;
    while (*f) {
        if (*f++ != '%') continue;
        if (*f == '%') { f++; continue; }
        int skip = *f == '*';
        while (*f == '*' || (*f >= '0' && *f <= '9') || *f == 'h' || *f == 'l' || *f == 'j' || *f == 'z' || *f == 't' || *f == 'L') f++;
        if (*f == '[') { f += f[1] == '^'; if (*++f == ']') f++; while (*f && *f != ']') f++; }
        if (!*f++) break;
        if (!skip) { if (n == 24) return -1; to[n++] = va_arg(args, void *); }
    }
    return n;
}
#define __ARCCC_24(a) a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9], a[10], a[11], a[12], a[13], a[14], a[15], a[16], a[17], a[18], a[19], a[20], a[21], a[22], a[23]
static int vfscanf(FILE *restrict file, const char *restrict format, va_list args) {
    void *a[24] = {0};
    return __arccc_targets(format, args, a) < 0 ? -1 : fscanf(file, format, __ARCCC_24(a));
}
static int vsscanf(const char *restrict from, const char *restrict format, va_list args) {
    void *a[24] = {0};
    return __arccc_targets(format, args, a) < 0 ? -1 : sscanf(from, format, __ARCCC_24(a));
}
static int vscanf(const char *restrict format, va_list args) { return vfscanf(stdin, format, args); }
#define snprintf __arccc_snprintf
#define vsnprintf __arccc_vsnprintf
#if __STDC_VERSION__ >= 202311L
#define __STDC_VERSION_STDIO_H__ 202311L
// The DLL knows neither %b nor lengths such as w32. Formats with either are printed one conversion at a time.
typedef struct { FILE *file; char *to; size_t size, count; } __arccc_sink;
static void __arccc_put(__arccc_sink *s, const char *text, size_t n) {
    if (s->file) fwrite(text, 1, n, s->file);
    else for (size_t i = 0; i < n; i++) if (s->count + i + 1 < s->size) s->to[s->count + i] = text[i];
    s->count += n;
}
static void __arccc_pad(__arccc_sink *s, char c, int n) { while (n-- > 0) __arccc_put(s, &c, 1); }
static const char *__arccc_skip(const char *p, const char *set) { // past all characters that are in the set
    for (const char *q = set; *q;) if (*p && *q == *p) { p++; q = set; } else q++;
    return p;
}
static int __arccc_plain(const char *p) {
    while (*p) {
        if (*p++ != '%') continue;
        p = __arccc_skip(p, "-+ #0123456789.*hljztL");
        if (*p == 'b' || *p == 'B' || *p == 'w') return 0;
        if (*p) p++;
    }
    return 1;
}
static void __arccc_binary(__arccc_sink *s, unsigned long long v, int left, int zero, int mark, int width, int least, char letter) {
    char digits[64], prefix[2] = {'0', letter};
    int n = 0, lead = mark && v ? 2 : 0;
    for (; v; v >>= 1) digits[63 - n++] = '0' + (v & 1);
    if (zero && !left && least < 0) least = width - lead;
    if (least < 0) least = 1;
    int zeros = least > n ? least - n : 0, pad = width - lead - zeros - n;
    if (!left) __arccc_pad(s, ' ', pad);
    __arccc_put(s, prefix, lead);
    __arccc_pad(s, '0', zeros);
    __arccc_put(s, digits + 64 - n, n);
    if (left) __arccc_pad(s, ' ', pad);
}
static int __arccc_number(const char **p, va_list *args) { // a width or precision
    int n = 0;
    if (**p == '*') { ++*p; return va_arg(*args, int); }
    while (**p >= '0' && **p <= '9') n = n * 10 + *(*p)++ - '0';
    return n;
}
static int __arccc_format(__arccc_sink *s, const char *p, va_list args) {
    while (*p) {
        const char *from = p;
        while (*p && *p != '%') p++;
        __arccc_put(s, from, p - from);
        if (!*p++) break;
        char spec[48], *e = spec;
        int left = 0, zero = 0, mark = 0, width = 0, least = -1, bits = 32, longs = 0;
        *e++ = '%';
        for (from = p, p = __arccc_skip(p, "-+ #0"); from < p; from++) {
            left |= *from == '-'; zero |= *from == '0'; mark |= *from == '#';
            if (*from == '+' && e < spec + 2) *e++ = '+';
            if (*from == ' ' && e < spec + 2) *e++ = ' ';
        }
        width = __arccc_number(&p, &args);
        if (width < 0) { left = 1; width = -width; }
        if (*p == '.') { p++; least = __arccc_number(&p, &args); }
        if (left) *e++ = '-';
        if (zero) *e++ = '0';
        if (mark) *e++ = '#';
        if (width) e += sprintf(e, "%d", width);
        if (least >= 0) e += sprintf(e, ".%d", least);
        char *length = e;
        for (; *p == 'h' || *p == 'l' || *p == 'j' || *p == 'z' || *p == 't' || *p == 'L'; p++) {
            if (*p == 'h') bits /= 2;
            if (*p == 'l') longs++;
            if (*p == 'j' || *p == 'z' || *p == 't' || longs == 2) bits = 64;
            *e++ = *p;
        }
        int sized = *p == 'w';
        if (sized) {
            int fast = *++p == 'f';
            p += fast;
            bits = __arccc_number(&p, &args);
            if (fast && bits == 16) bits = 32;
        }
        char c = *p;
        if (!c) break;
        p++;
        if (c == '%') { __arccc_put(s, "%", 1); continue; }
        unsigned long long v = *(unsigned long long *)args;
        int drop = 64 - bits;
        if (c == 'b' || c == 'B') __arccc_binary(s, v << drop >> drop, left, zero, mark, width, least, c);
        else if (c == 'n') {
            void *to = *(void **)args;
            if (bits == 8) *(signed char *)to = s->count;
            else if (bits == 16) *(short *)to = s->count;
            else if (bits == 32) *(int *)to = s->count;
            else *(long long *)to = s->count;
        } else {
            char *at = args;
            if (sized) {
                v = c == 'd' || c == 'i' ? (unsigned long long)((long long)(v << drop) >> drop) : v << drop >> drop;
                e = length;
                *e++ = 'l';
                *e++ = 'l';
                at = (char *)&v;
            }
            *e++ = c;
            *e = 0;
            int n = _vscprintf(spec, at);
            if (n < 0) return -1;
            if (s->file) vfprintf(s->file, spec, at);
            else if (s->count < s->size) { _vsnprintf(s->to + s->count, s->size - s->count, spec, at); s->to[s->size - 1] = 0; }
            s->count += n;
        }
        args += 8;
    }
    if (s->file) return ferror(s->file) ? -1 : (int)s->count;
    if (s->size) s->to[s->count < s->size ? s->count : s->size - 1] = 0;
    return (int)s->count;
}
static int __arccc_vfprintf(FILE *restrict file, const char *restrict format, va_list args) {
    __arccc_sink s = {file};
    return __arccc_plain(format) ? vfprintf(file, format, args) : __arccc_format(&s, format, args);
}
static int __arccc_vnprintf(char *restrict to, size_t size, const char *restrict format, va_list args) {
    __arccc_sink s = {0, to, size};
    return __arccc_plain(format) ? __arccc_vsnprintf(to, size, format, args) : __arccc_format(&s, format, args);
}
static int __arccc_vsprintf(char *restrict to, const char *restrict format, va_list args) {
    __arccc_sink s = {0, to, (size_t)-1};
    return __arccc_plain(format) ? vsprintf(to, format, args) : __arccc_format(&s, format, args);
}
static int __arccc_vprintf(const char *restrict format, va_list args) { return __arccc_vfprintf(stdout, format, args); }
static int __arccc_printf(const char *restrict format, ...) { return __arccc_vfprintf(stdout, format, __arccc_va); }
static int __arccc_fprintf(FILE *restrict file, const char *restrict format, ...) { return __arccc_vfprintf(file, format, __arccc_va); }
static int __arccc_sprintf(char *restrict to, const char *restrict format, ...) { return __arccc_vsprintf(to, format, __arccc_va); }
static int __arccc_nprintf(char *restrict to, size_t size, const char *restrict format, ...) { return __arccc_vnprintf(to, size, format, __arccc_va); }
#undef snprintf
#undef vsnprintf
#define printf __arccc_printf
#define fprintf __arccc_fprintf
#define sprintf __arccc_sprintf
#define snprintf __arccc_nprintf
#define vprintf __arccc_vprintf
#define vfprintf __arccc_vfprintf
#define vsprintf __arccc_vsprintf
#define vsnprintf __arccc_vnprintf
// scanf: the DLL knows neither %b, nor 0b for %i, nor lengths such as w32. Formats with any of these are read here.
typedef struct { FILE *file; const char *from; int next, count; } __arccc_source; // next: a character that was looked at, or -2
double strtod(const char *restrict, char **restrict);
static int __arccc_peek(__arccc_source *s) {
    if (s->next == -2) s->next = s->file ? getc(s->file) : *s->from ? (unsigned char)*s->from++ : EOF;
    return s->next;
}
static void __arccc_step(__arccc_source *s) { s->next = -2; s->count++; }
static int __arccc_space(int c) { return c == ' ' || (c >= 9 && c <= 13); }
static int __arccc_digit(int c, int base) { int v = c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'z' ? (c | 32) - 'a' + 10 : 99; return v < base ? v : -1; }
static int __arccc_take(__arccc_source *s, int *room, char *to, int *n, int c) { // c, in either case
    int got = __arccc_peek(s);
    if (*room <= 0 || *n > 500 || got == EOF || (c >= 'a' ? got | 32 : got) != c) return 0;
    to[(*n)++] = got;
    --*room;
    __arccc_step(s);
    return 1;
}
static int __arccc_digits(__arccc_source *s, int *room, char *to, int *n, int base) {
    int from = *n;
    while (*room > 0 && *n < 500 && __arccc_digit(__arccc_peek(s), base) >= 0) { to[(*n)++] = s->next; --*room; __arccc_step(s); }
    return *n - from;
}
static int __arccc_integer(__arccc_source *s, int room, int base, unsigned long long *v) {
    int minus = __arccc_peek(s) == '-', some = 0, over = 0;
    *v = 0;
    if (minus || s->next == '+') { __arccc_step(s); if (--room <= 0) return 0; }
    if (__arccc_peek(s) == '0' && (!base || base == 16 || base == 2)) {
        __arccc_step(s);
        some = 1;
        room--;
        int c = room > 0 ? __arccc_peek(s) | 32 : 0, to = c == 'x' && base != 2 ? 16 : c == 'b' && base != 16 ? 2 : 0;
        if (to) { __arccc_step(s); room--; base = to; some = 0; }
        else if (!base) base = 8;
    }
    if (!base) base = 10;
    for (int d; room > 0 && (d = __arccc_digit(__arccc_peek(s), base)) >= 0; room--) { *v = *v * base + d; some = 1; __arccc_step(s); }
    if (minus) *v = -*v;
    return some;
}
static int __arccc_real(__arccc_source *s, int room, double *v) {
    char text[512], *end;
    int n = 0, digits;
    if (!__arccc_take(s, &room, text, &n, '-')) __arccc_take(s, &room, text, &n, '+');
    if (__arccc_take(s, &room, text, &n, 'i')) {
        for (const char *p = "nf"; *p; p++) if (!__arccc_take(s, &room, text, &n, *p)) return 0;
        if (__arccc_take(s, &room, text, &n, 'i')) for (const char *p = "nity"; *p; p++) if (!__arccc_take(s, &room, text, &n, *p)) return 0;
        *v = *text == '-' ? -1e300 * 1e300 : 1e300 * 1e300;
        return 1;
    }
    if (__arccc_take(s, &room, text, &n, 'n')) {
        for (const char *p = "an"; *p; p++) if (!__arccc_take(s, &room, text, &n, *p)) return 0;
        *v = (1e300 * 1e300) * 0;
        return 1;
    }
    int zero = __arccc_take(s, &room, text, &n, '0'), hex = zero && __arccc_take(s, &room, text, &n, 'x');
    digits = (zero && !hex) + __arccc_digits(s, &room, text, &n, hex ? 16 : 10);
    if (__arccc_take(s, &room, text, &n, '.')) digits += __arccc_digits(s, &room, text, &n, hex ? 16 : 10);
    if (!digits) return 0;
    if (__arccc_take(s, &room, text, &n, hex ? 'p' : 'e')) {
        if (!__arccc_take(s, &room, text, &n, '-')) __arccc_take(s, &room, text, &n, '+');
        if (!__arccc_digits(s, &room, text, &n, 10)) return 0;
    }
    text[n] = 0;
    if (!hex) { *v = strtod(text, &end); return 1; }
    // The older DLL does not read hexadecimal ones.
    double x = 0, unit = 1;
    int point = 0, power = 0, minus = 0;
    const char *p = text + (*text == '-' || *text == '+') + 2;
    for (; *p && (*p | 32) != 'p'; p++) {
        if (*p == '.') { point = 1; continue; }
        if (point) { unit /= 16; x += __arccc_digit(*p, 16) * unit; } else x = x * 16 + __arccc_digit(*p, 16);
    }
    if (*p) { p++; minus = *p == '-'; if (*p == '-' || *p == '+') p++; while (*p) if (power < 9999) power = power * 10 + *p++ - '0'; else p++; }
    for (; power; power--) x = minus ? x / 2 : x * 2;
    *v = *text == '-' ? -x : x;
    return 1;
}
static void __arccc_keep(void *to, unsigned long long v, int bits) {
    if (bits == 8) *(unsigned char *)to = v;
    else if (bits == 16) *(unsigned short *)to = v;
    else if (bits == 32) *(unsigned *)to = v;
    else *(unsigned long long *)to = v;
}
static int __arccc_scan(__arccc_source *s, const char *p, va_list args) {
    int got = 0;
    for (; *p; ) {
        if (__arccc_space((unsigned char)*p)) { p++; while (__arccc_space(__arccc_peek(s))) __arccc_step(s); continue; }
        if (*p != '%') {
            if (__arccc_peek(s) != (unsigned char)*p++) return s->next == EOF && !got ? EOF : got;
            __arccc_step(s);
            continue;
        }
        int skip = *++p == '*', width = 0, bits = 32, longs = 0, good = 1;
        p += skip;
        while (*p >= '0' && *p <= '9') width = width * 10 + *p++ - '0';
        for (; *p == 'h' || *p == 'l' || *p == 'j' || *p == 'z' || *p == 't' || *p == 'L'; p++) {
            if (*p == 'h') bits /= 2;
            if (*p == 'l' || *p == 'L') longs++;
            if (*p == 'j' || *p == 'z' || *p == 't' || longs == 2) bits = 64;
        }
        if (*p == 'w') {
            int fast = *++p == 'f';
            p += fast;
            for (bits = 0; *p >= '0' && *p <= '9'; p++) bits = bits * 10 + *p - '0';
            if (fast && bits == 16) bits = 32;
        }
        char c = *p;
        if (!c) break;
        p++;
        if (c != 'c' && c != '[' && c != 'n') while (__arccc_space(__arccc_peek(s))) __arccc_step(s);
        if (c == 'n') { if (!skip) __arccc_keep(va_arg(args, void *), s->count, bits); continue; }
        if (c == '%') { if (__arccc_peek(s) != '%') return s->next == EOF && !got ? EOF : got; __arccc_step(s); continue; }
        if (__arccc_peek(s) == EOF) return got ? got : EOF;
        void *to = skip ? 0 : va_arg(args, void *);
        int room = width ? width : c == 'c' ? 1 : 2147483647;
        if (c == 'c' || c == 's' || c == '[') {
            char set[256];
            int n = 0;
            for (int i = 0; i < 256; i++) set[i] = c == 'c' || (c == 's' && !__arccc_space(i));
            if (c == '[') {
                int not = *p == '^';
                p += not;
                for (const char *first = p; *p && (*p != ']' || p == first); p++) {
                    int a = (unsigned char)*p, b = a;
                    if (p[1] == '-' && p[2] && p[2] != ']') { b = (unsigned char)p[2]; p += 2; }
                    for (; a <= b; a++) set[a] = 1;
                }
                p += *p == ']';
                if (not) for (int i = 0; i < 256; i++) set[i] = !set[i];
            }
            for (; n < room && __arccc_peek(s) != EOF && set[s->next]; n++) {
                if (to) { if (longs) ((wchar_t *)to)[n] = s->next; else ((char *)to)[n] = s->next; }
                __arccc_step(s);
            }
            good = c == 'c' ? n == room : n > 0;
            if (good && to && c != 'c') { if (longs) ((wchar_t *)to)[n] = 0; else ((char *)to)[n] = 0; }
        } else if (c == 'a' || c == 'A' || c == 'e' || c == 'E' || c == 'f' || c == 'F' || c == 'g' || c == 'G') {
            double v;
            good = __arccc_real(s, room, &v);
            if (good && to) { if (longs) *(double *)to = v; else *(float *)to = (float)v; }
        } else {
            unsigned long long v;
            int base = c == 'd' || c == 'u' ? 10 : c == 'x' || c == 'X' || c == 'p' ? 16 : c == 'o' ? 8 : c == 'b' ? 2 : c == 'i' ? 0 : -1;
            if (base < 0) return got;
            good = __arccc_integer(s, room, base, &v);
            if (good && to) __arccc_keep(to, v, c == 'p' ? 64 : bits);
        }
        if (!good) break;
        got += !skip;
    }
    return got;
}
static int __arccc_simple(const char *p) { // can the DLL read this?
    while (*p) {
        if (*p++ != '%') continue;
        p = __arccc_skip(p, "*0123456789hljztL");
        if (*p == 'b' || *p == 'i' || *p == 'w') return 0;
        if (*p) p++;
    }
    return 1;
}
static int __arccc_vfscanf(FILE *restrict file, const char *restrict format, va_list args) {
    if (__arccc_simple(format)) return vfscanf(file, format, args);
    __arccc_source s = {file, 0, -2};
    int got = __arccc_scan(&s, format, args);
    if (s.next >= 0) ungetc(s.next, file);
    return got;
}
static int __arccc_vsscanf(const char *restrict from, const char *restrict format, va_list args) {
    __arccc_source s = {0, from, -2};
    return __arccc_simple(format) ? vsscanf(from, format, args) : __arccc_scan(&s, format, args);
}
static int __arccc_vscanf(const char *restrict format, va_list args) { return __arccc_vfscanf(stdin, format, args); }
static int __arccc_fscanf(FILE *restrict file, const char *restrict format, ...) { return __arccc_vfscanf(file, format, __arccc_va); }
static int __arccc_sscanf(const char *restrict from, const char *restrict format, ...) { return __arccc_vsscanf(from, format, __arccc_va); }
static int __arccc_scanf(const char *restrict format, ...) { return __arccc_vfscanf(stdin, format, __arccc_va); }
#define scanf __arccc_scanf
#define fscanf __arccc_fscanf
#define sscanf __arccc_sscanf
#define vscanf __arccc_vscanf
#define vfscanf __arccc_vfscanf
#define vsscanf __arccc_vsscanf
#endif
