// Shared by every kernel. Status layout must match src/gpu.rs.
#define ST_STATE 0
#define ST_PASS 1
#define ST_SLOTS 64
#define ST_COUNT 16
#define ST_NEED (ST_COUNT + ST_SLOTS)
#define ST_CAP (ST_NEED + ST_SLOTS)

#define STATE_OK 0
#define STATE_NEED_MEMORY 2

#define COUNT(st, slot) ((st)[ST_COUNT + (slot)])

#define SG 16
#define WG 256
#define NUM_SG (WG / SG)
// Kernels must not contain function calls: with them, some passes finished all
// their work and then hung the GPU, and others gave wrong results. Intel's
// compiler adds calls by itself unless told to inline, and build.rs checks that
// none are left. So a large function may be used in only one or two places.
#define static static __attribute__((always_inline))
#define inline static
#define GROUP_KERNEL \
    __attribute__((reqd_work_group_size(WG, 1, 1))) \
    __attribute__((intel_reqd_sub_group_size(SG))) kernel void

inline uint div_up(uint a, uint b) { return a / b + (a % b != 0); }

inline void set_groups(global uint *args, uint index, uint groups) {
    args[index * 3] = groups;
    args[index * 3 + 1] = 1;
    args[index * 3 + 2] = 1;
}

// Returns true if the pipeline is still healthy and `slot` fits its buffer.
// Runs only in single-work-item sizing kernels, so it needs no atomics.
inline bool check(global uint *st, uint pass, uint slot) {
    uint n = st[ST_COUNT + slot];
    if (st[ST_STATE] == STATE_OK && n > st[ST_CAP + slot]) {
        st[ST_STATE] = STATE_NEED_MEMORY;
        st[ST_PASS] = pass;
        st[ST_NEED + slot] = n;
    }
    return st[ST_STATE] == STATE_OK;
}
