#pragma once
// The DLL saves registers with instructions that need a 16-byte boundary.
typedef char jmp_buf[272];
int _setjmp(void *, void *);
void longjmp(void *, int);
#define __arccc_align(buffer) ((void *)(((unsigned long long)(buffer) + 15) & ~15ULL))
#define setjmp(buffer) _setjmp(__arccc_align(buffer), (void *)0)
#define longjmp(buffer, value) longjmp(__arccc_align(buffer), value)
