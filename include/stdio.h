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
#endif
