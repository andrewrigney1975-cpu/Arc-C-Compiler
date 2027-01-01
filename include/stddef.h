#pragma once
typedef unsigned long long size_t;
typedef long long ptrdiff_t;
typedef unsigned short wchar_t;
#define NULL ((void *)0)
#if __STDC_VERSION__ >= 202311L
typedef typeof(nullptr) nullptr_t;
#endif
#define offsetof(type, member) ((size_t)&((type *)0)->member)
