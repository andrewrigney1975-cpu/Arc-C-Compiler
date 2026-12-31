#pragma once
#include <stddef.h>
#include <stdio.h>
#include <wctype.h>
#define WCHAR_MIN 0
#define WCHAR_MAX 65535
wint_t fputwc(wchar_t, FILE *);
int fputws(const wchar_t *restrict, FILE *restrict);
wchar_t *wcscat(wchar_t *restrict, const wchar_t *restrict);
int wcscmp(const wchar_t *, const wchar_t *);
wchar_t *wcscpy(wchar_t *restrict, const wchar_t *restrict);
size_t wcslen(const wchar_t *);
wchar_t *wcsncpy(wchar_t *restrict, const wchar_t *restrict, size_t);
int wprintf(const wchar_t *restrict, ...);
