// Lets a kernel file compile as C for the CPU. See replay.c.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <limits.h>
#include <process.h>
typedef unsigned uint; typedef unsigned char uchar; typedef unsigned short ushort; typedef unsigned long long u64;
#undef min
#undef max
#undef LONG_MIN
#undef LONG_MAX
#undef ULONG_MAX
#define LONG_MIN LLONG_MIN
#define LONG_MAX LLONG_MAX
#define ULONG_MAX ULLONG_MAX
#define ulong u64
#define long long long
#define global
#define constant
#define kernel
#define reqd_work_group_size(x, y, z)
#define intel_reqd_sub_group_size(n)
#define inline static inline
#define clz(x) (sizeof(x) == 8 ? ((x) ? __builtin_clzll(x) : 64) : ((x) ? __builtin_clz((uint)(x)) : 32))
#define mul_hi(a, b) (u64)((unsigned __int128)(a) * (b) >> 64)
#define min(a, b) ((a) < (b) ? (a) : (b))
#define max(a, b) ((a) > (b) ? (a) : (b))
#define atomic_inc(p) ((*(p))++)
#define atomic_dec(p) ((*(p))--)
#define atomic_add(p, v) ((*(p) += (v)) - (v))
#define atomic_max(p, v) (*(p) = max(*(p), v))
static inline u64 swap_if(volatile u64 *p, u64 old, u64 new_) { u64 v = *p; if (v == old) *p = new_; return v; }
#define atom_cmpxchg(p, old, new_) swap_if((volatile u64 *)(p), old, new_)
static inline uint swap_if32(volatile uint *p, uint old, uint new_) { uint v = *p; if (v == old) *p = new_; return v; }
#define atomic_cmpxchg(p, old, new_) swap_if32((volatile uint *)(p), old, new_)
#define atom_min(p, v) (*(p) = min(*(p), v))
#define atomic_min atom_min
#define atomic_or(p, v) (*(p) |= (v))
#define popcount(x) ((uint)__builtin_popcount(x))
#ifdef MODULE_TABLE // one of several files that run together; see compile.c
extern uint current;
#else
static uint current;
#endif
typedef uchar uchar16 __attribute__((ext_vector_type(16)));
#define vstore16(v, i, p) do { uchar16 v_ = (v); memcpy((p) + 16 * (i), &v_, 16); } while (0)
#define get_global_id(d) current
