// Exposes shared kernel code to tests/primitives.rs.
#include "common.h"
#include "softfp.h"

// out = x op y on doubles. op: + - * /, or c compare, i from int, t to int, f narrow.
GROUP_KERNEL fp_test(global const ulong *x, global const ulong *y, global const uint *ops, global ulong *out, uint n) {
    uint i = get_global_id(0);
    if (i >= n) return;
    ulong a = x[i], b = y[i], r = 0;
    switch (ops[i]) {
        case '+': r = real_add(a, b); break;
        case '-': r = real_add(a, real_neg(b)); break;
        case '*': r = real_mul(a, b); break;
        case '/': r = real_div(a, b); break;
        case 'c': r = real_compare(a, b); break;
        case 'i': r = real_from_int(a, true, false); break;
        case 't': r = real_to_int(a); break;
        case 'f': r = real_resize(a, false, true); break;
    }
    out[i] = r;
}
