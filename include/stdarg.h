#pragma once
// Every argument takes 8 bytes. A struct of another size than 1, 2, 4 or 8 is passed by address.
typedef char *va_list;
#if __STDC_VERSION__ >= 202311L
#define va_start(list, ...) ((void)((list) = __arccc_va))
#else
#define va_start(list, last) ((void)((list) = (char *)&(last) + 8))
#endif
#define va_arg(list, type) (*(sizeof(type) > 8 || (sizeof(type) & (sizeof(type) - 1)) ? *(type **)(((list) += 8) - 8) : (type *)(((list) += 8) - 8)))
#define va_copy(to, from) ((void)((to) = (from)))
#define va_end(list) ((void)0)
