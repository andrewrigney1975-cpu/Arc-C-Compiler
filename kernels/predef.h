// Macros that exist before the first line of every file. The host puts
// __STDC_VERSION__ in front. The preprocessor
// computes __LINE__, __FILE__, `defined` and the __has_ macros itself, and checks what _Pragma is given; the values here only name them.
#define __LINE__ 0
#define __FILE__ ""
#define defined 0
#define _Pragma(text)
#define __STDC__ 1
#define __STDC_HOSTED__ 1
#if __STDC_VERSION__ >= 201112L
#define __STDC_UTF_16__ 1
#define __STDC_UTF_32__ 1
#define __STDC_NO_ATOMICS__ 1
#define __STDC_NO_COMPLEX__ 1
#define __STDC_NO_THREADS__ 1
#define __STDC_NO_VLA__ 1
#endif
#if __STDC_VERSION__ >= 202311L
#define __has_include 0
#define __has_c_attribute 0
#define __has_embed 0
#define __STDC_EMBED_NOT_FOUND__ 0
#define __STDC_EMBED_FOUND__ 1
#define __STDC_EMBED_EMPTY__ 2
#endif
#define __arccc__ 1
#define _WIN32 1
#define _WIN64 1
#define _M_X64 100
#define _M_AMD64 100
#define __x86_64__ 1
