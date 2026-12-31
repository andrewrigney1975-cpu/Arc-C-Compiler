#pragma once
typedef unsigned short wint_t;
typedef unsigned short wctype_t;
#define WEOF ((wint_t)0xffff)
int iswalpha(wint_t);
int iswdigit(wint_t);
int iswspace(wint_t);
wint_t towlower(wint_t);
wint_t towupper(wint_t);
