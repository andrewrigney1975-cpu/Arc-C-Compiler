#include "common.h"

// ---- Sizing ----------------------------------------------------------------

// Sizes one pass over count[slot] items, provided count[check_slot] fits.
kernel void size_pass(global uint *st, uint pass, uint slot, uint per_group,
                      uint check_slot, global uint *args, uint index) {
    bool ok = check(st, pass, slot) && check(st, pass, check_slot);
    set_groups(args, index, ok ? div_up(COUNT(st, slot), per_group) : 0);
}

// ---- Exclusive prefix sum (reduce-then-scan, three levels) -----------------
// Each subgroup owns ROWS rows of SG consecutive items.
#define ROWS 16
#define BLOCK (WG * ROWS)

inline uint level_count(uint n, uint level) {
    for (uint i = 0; i < level; i++) n = div_up(n, BLOCK);
    return n;
}

kernel void scan_size(global uint *st, uint pass, uint slot, uint total_slot, global uint *args) {
    bool ok = check(st, pass, slot);
    uint n = COUNT(st, slot);
    if (n == 0) COUNT(st, total_slot) = 0;
    for (uint l = 0; l < 3; l++) set_groups(args, l, ok ? level_count(n, l + 1) : 0);
}

GROUP_KERNEL scan_reduce(global const uint *in, global uint *out, global const uint *st,
                         uint slot, uint level) {
    uint n = level_count(COUNT(st, slot), level);
    uint base = (uint)get_group_id(0) * BLOCK + get_sub_group_id() * (SG * ROWS) + get_sub_group_local_id();
    uint sum = 0;
    for (uint r = 0; r < ROWS; r++) {
        uint i = base + r * SG;
        sum += i < n ? in[i] : 0;
    }
    sum = work_group_reduce_add(sum);
    if (get_local_id(0) == 0) out[get_group_id(0)] = sum;
}

// Scans one block starting from `carry` and returns carry + block sum.
inline uint scan_block(global const uint *in, global uint *out, uint n, uint carry, local uint *sums) {
    uint lane = get_sub_group_local_id(), sg = get_sub_group_id();
    uint base = (uint)get_group_id(0) * BLOCK + sg * (SG * ROWS) + lane;
    uint x[ROWS], sum = 0;
    for (uint r = 0; r < ROWS; r++) {
        uint i = base + r * SG;
        x[r] = i < n ? in[i] : 0;
        sum += x[r];
    }
    sum = sub_group_reduce_add(sum);
    if (lane == 0) sums[sg] = sum;
    barrier(CLK_LOCAL_MEM_FENCE);
    uint s = sums[lane]; // NUM_SG == SG, so each lane reads one subgroup's sum
    uint total = carry + sub_group_reduce_add(s);
    carry += sub_group_reduce_add(lane < sg ? s : 0);
    for (uint r = 0; r < ROWS; r++) {
        uint i = base + r * SG;
        uint v = carry + sub_group_scan_exclusive_add(x[r]);
        if (i < n) out[i] = v;
        carry += sub_group_reduce_add(x[r]);
    }
    return total;
}

GROUP_KERNEL scan_top(global uint *data, global uint *st, uint slot, uint total_slot) {
    local uint sums[NUM_SG];
    uint total = scan_block(data, data, level_count(COUNT(st, slot), 2), 0, sums);
    if (get_local_id(0) == 0) COUNT(st, total_slot) = total;
}

GROUP_KERNEL scan_down(global const uint *in, global uint *out, global const uint *upper,
                       global const uint *st, uint slot, uint level) {
    local uint sums[NUM_SG];
    scan_block(in, out, level_count(COUNT(st, slot), level), upper[get_group_id(0)], sums);
}

// ---- Compact ---------------------------------------------------------------

// Keeps vals[i] where flags[i] is 1; index[] is the exclusive scan of flags[].
GROUP_KERNEL compact_scatter(global const uint *vals, global const uint *flags, global const uint *index,
                             global uint *out, global const uint *st, uint slot) {
    uint n = COUNT(st, slot);
    uint base = (uint)get_group_id(0) * BLOCK + (uint)get_local_id(0);
    for (uint r = 0; r < ROWS; r++) {
        uint i = base + r * WG;
        if (i < n && flags[i]) out[index[i]] = vals[i];
    }
}

// ---- Stable radix sort, 8 bits per pass, u32 keys with u32 values ----------
#define DIGITS 256
#define SORT_ROWS 32
#define SORT_BLOCK (WG * SORT_ROWS)

kernel void sort_size(global uint *st, uint pass, uint slot, uint hist_slot, global uint *args) {
    bool ok = check(st, pass, slot);
    uint blocks = ok ? div_up(COUNT(st, slot), SORT_BLOCK) : 0;
    COUNT(st, hist_slot) = blocks * DIGITS;
    set_groups(args, 0, blocks);
}

// Histogram table is digit-major, so its prefix sum gives scatter offsets.
GROUP_KERNEL sort_hist(global const uint *keys, global uint *hist, global const uint *st,
                       uint slot, uint shift) {
    local atomic_uint h[DIGITS]; // DIGITS == WG
    uint lid = get_local_id(0), group = get_group_id(0);
    uint n = COUNT(st, slot), blocks = div_up(n, SORT_BLOCK);
    atomic_init(&h[lid], 0);
    barrier(CLK_LOCAL_MEM_FENCE);
    for (uint r = 0; r < SORT_ROWS; r++) {
        uint i = group * SORT_BLOCK + r * WG + lid;
        if (i < n) atomic_fetch_add_explicit(&h[(keys[i] >> shift) & 255], 1, memory_order_relaxed);
    }
    barrier(CLK_LOCAL_MEM_FENCE);
    hist[lid * blocks + group] = atomic_load_explicit(&h[lid], memory_order_relaxed);
}

GROUP_KERNEL sort_scatter(global const uint *keys, global const uint *vals, global uint *keys_out,
                          global uint *vals_out, global const uint *offsets, global const uint *st,
                          uint slot, uint shift) {
    local uint cnt[NUM_SG][DIGITS];
    uint lid = get_local_id(0), group = get_group_id(0);
    uint lane = get_sub_group_local_id(), sg = get_sub_group_id();
    uint n = COUNT(st, slot), blocks = div_up(n, SORT_BLOCK);
    uint base = group * SORT_BLOCK + sg * (SG * SORT_ROWS) + lane;
    for (uint s = 0; s < NUM_SG; s++) cnt[s][lid] = 0;
    barrier(CLK_LOCAL_MEM_FENCE);

    // Rank each item among equal digits in its subgroup, in input order.
    ushort rank[SORT_ROWS];
    for (uint r = 0; r < SORT_ROWS; r++) {
        uint i = base + r * SG;
        bool live = i < n;
        uint d = live ? (keys[i] >> shift) & 255 : 0;
        uint same = sub_group_ballot(live).x;
        for (uint b = 0; b < 8; b++) {
            bool bit = (d >> b) & 1;
            uint m = sub_group_ballot(bit).x;
            same &= bit ? m : ~m;
        }
        if (live) {
            uint before = cnt[sg][d];
            rank[r] = before + popcount(same & ((1u << lane) - 1));
            sub_group_barrier(CLK_LOCAL_MEM_FENCE);
            if ((same >> lane) == 1) cnt[sg][d] = before + popcount(same);
        } else {
            sub_group_barrier(CLK_LOCAL_MEM_FENCE);
        }
        sub_group_barrier(CLK_LOCAL_MEM_FENCE);
    }
    barrier(CLK_LOCAL_MEM_FENCE);

    // Turn counts into global start positions per subgroup and digit.
    uint at = offsets[lid * blocks + group];
    for (uint s = 0; s < NUM_SG; s++) {
        uint c = cnt[s][lid];
        cnt[s][lid] = at;
        at += c;
    }
    barrier(CLK_LOCAL_MEM_FENCE);

    for (uint r = 0; r < SORT_ROWS; r++) {
        uint i = base + r * SG;
        if (i < n) {
            uint k = keys[i];
            uint to = cnt[sg][(k >> shift) & 255] + rank[r];
            keys_out[to] = k;
            vals_out[to] = vals[i];
        }
    }
}

// ---- Test support ----------------------------------------------------------

// Occupies the GPU for a controllable time; used to probe the Windows watchdog.
GROUP_KERNEL burn(global uint *out, uint iters) {
    uint x = get_global_id(0) + out[get_global_id(0) & 255];
    for (uint i = 0; i < iters; i++) x = x * 1664525u + 1013904223u + (x >> 7);
    if (x == 0) out[0] = 1;
}
