#pragma once
#include <stddef.h>
void *memchr(const void *, int, size_t);
int memcmp(const void *, const void *, size_t);
void *memcpy(void *restrict, const void *restrict, size_t);
void *memmove(void *, const void *, size_t);
void *memset(void *, int, size_t);
char *strcat(char *restrict, const char *restrict);
char *strchr(const char *, int);
int strcmp(const char *, const char *);
int strcoll(const char *, const char *);
char *strcpy(char *restrict, const char *restrict);
size_t strcspn(const char *, const char *);
char *strerror(int);
size_t strlen(const char *);
char *strncat(char *restrict, const char *restrict, size_t);
int strncmp(const char *, const char *, size_t);
char *strncpy(char *restrict, const char *restrict, size_t);
char *strpbrk(const char *, const char *);
char *strrchr(const char *, int);
size_t strspn(const char *, const char *);
char *strstr(const char *, const char *);
char *strtok(char *restrict, const char *restrict);
size_t strxfrm(char *restrict, const char *restrict, size_t);
#if __STDC_VERSION__ >= 202311L
#define __STDC_VERSION_STRING_H__ 202311L
void *malloc(size_t);
static void *memccpy(void *restrict to, const void *restrict from, int last, size_t size) {
    unsigned char *t = to;
    const unsigned char *f = from;
    while (size--) if ((*t++ = *f++) == (unsigned char)last) return t;
    return 0;
}
static void *memset_explicit(void *to, int byte, size_t size) { return memset(to, byte, size); }
static char *strndup(const char *from, size_t most) {
    size_t n = 0;
    while (n < most && from[n]) n++;
    char *to = malloc(n + 1);
    if (!to) return 0;
    to[n] = 0;
    return memcpy(to, from, n);
}
static char *strdup(const char *from) { return strndup(from, (size_t)-1); }
#endif
