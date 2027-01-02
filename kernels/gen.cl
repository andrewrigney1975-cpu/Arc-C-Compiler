// x86-64 code generation.
//
// Each function that needs code of its own, and each inlined call, is an instance: a copy of a function's code. Within one, code
// is laid out in token order, except that the test of a loop comes after its body. Token t emits its own code (statement tokens,
// `&&`, `?`...), then the code of every node that ends at t from the inside out. The ')' of an inlined call stores the arguments,
// then the whole instance follows, and then the rest of what ends at the ')'. ITEM has a row for each of these pieces, in the
// order of the code. The same functions run twice: first to measure, then to write.
//
// Expression temporaries form a stack of slots. The first seven live in
// registers that calls preserve, the rest in the frame.
#include "program.h"
#include "typing.h"
#include "imports.h"
#include "image.h"

enum { RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI, R8, R9, R10, R11 };
constant uchar slot_reg[7] = {3, 6, 7, 12, 13, 14, 15};
#define SAVED 56 // bytes of preserved registers below rbp

// True if node t is an argument of a call.
static bool is_argument(constant Ctx *c, uint t) {
    uint p = c->parent[t];
    return p != NONE && c->role[t] != N_ARG && (c->role[p] == N_ARG || (c->role[p] == N_CALL && c->rc[p] == t));
}
// Flags in `calls`, for a call and for an argument.
#define CF_PLAIN 1  // the function has a prototype and no variable arguments
#define CF_RETURN 2 // the result goes where this function's own result goes
#define CF_VAR 4    // the result goes to the local variable that it initialises or is assigned to
#define CF_SQRT 16  // a single instruction
#define CF_COPY 8   // a struct passed by address, of which the function needs its own copy
// Size of the frame temporary that node t needs, a multiple of 8.
static uint temp_size(constant Ctx *c, uint t) {
    uint r = c->role[t];
    if (r <= N_SEP || (r != N_LITERAL && !is_struct(c, c->ty[t]))) return 0;
    return r == N_LITERAL || (r == N_CALL && !(c->calls[t] & (CF_RETURN | CF_VAR))) || (c->calls[t] & CF_COPY) ? (size_of(c, c->ty[t]) + 7) & ~7u : 0;
}

typedef struct {
    global uchar *p; // null while measuring
    uint n;          // bytes so far
    uint at;         // code offset of the first byte
    uint spill;      // frame offset of slot 7
    constant Ctx *c;
    uint inst, f;    // the instance, and the function it is a copy of
    uint item, var;  // add seq[t] or a DCL row to get the row of ITEM or IVAR
    uint slot;       // the instance's first slot
    bool root;       // a function with its own frame, not an inlined call
    bool mark;       // find jumps that can be short
    uint jumps;      // jumps so far
    uint brief;      // a bit for each of the first 32 jumps: it has a one-byte distance
} Out;

static void b1(Out *o, uint v) { if (o->p) o->p[o->n] = v; o->n++; }
static void b2(Out *o, uint v) { b1(o, v & 255); b1(o, (v >> 8) & 255); }
static void b3(Out *o, uint v) { b2(o, v); b1(o, (v >> 16) & 255); }
static void b4(Out *o, uint v) { b2(o, v); b2(o, v >> 16); }
static void bn(Out *o, ulong v, uint n) { for (; n; n--, v >>= 8) b1(o, (uint)v & 255); }
static void b8(Out *o, ulong v) { b4(o, (uint)v); b4(o, (uint)(v >> 32)); }

// Opcode with two registers; wide selects 64 bits.
static void rr(Out *o, uint wide, uint op, uint reg, uint rm) {
    uint rex = 0x40 | wide << 3 | (reg >> 3) << 2 | rm >> 3;
    if (rex != 0x40) b1(o, rex);
    if (op > 255) b1(o, op >> 8);
    b1(o, op & 255);
    b1(o, 0xc0 | (reg & 7) << 3 | (rm & 7));
}
enum { PL_NONE, PL_VAR, PL_PTR, PL_TEMP, PL_SLOT }; // pl_kind: in a variable, where a pointer variable points, in the result of call pl_dcl, where a slot points
#define V_WRITTEN 1 // dcl_var: assigned to after its initialisation
#define V_ESCAPES 2 // its address is taken, so others may read or write it
#define V_REG 4     // may live in a register
#define V_INDEX 8   // somewhere an int is extended to 64 bits, as for an index
#define RIP 16 // as a base: disp is then a position relative to code offset 0
// Opcode with a register and [base + index * 2^scale + disp]. Without an index that is NONE.
static void mem_at(Out *o, uint wide, uint op, uint reg, uint base, uint index, uint scale, uint disp) {
    bool indexed = index != NONE, rip = base == RIP;
    uint rex = 0x40 | wide << 3 | (reg >> 3) << 2 | (indexed ? index >> 3 << 1 : 0) | (base >> 3 & 1);
    if (rex != 0x40 || (op == 0x88 && reg >= 4)) b1(o, rex); // without this byte 4 to 7 are ah to bh
    if (op > 255) b1(o, op >> 8);
    b1(o, op & 255);
    if (rip) {
        b1(o, (reg & 7) << 3 | 5);
        b4(o, disp - (o->at + o->n + 4));
        return;
    }
    bool near = (int)disp >= -128 && (int)disp < 128, sib = indexed || (base & 7) == RSP;
    uint mode = !disp && (base & 7) != RBP ? 0 : near ? 0x40 : 0x80;
    b1(o, mode | (reg & 7) << 3 | (sib ? 4 : base & 7));
    if (sib) b1(o, scale << 6 | (indexed ? index & 7 : 4) << 3 | (base & 7));
    if (mode == 0x40) b1(o, disp & 255);
    else if (mode) b4(o, disp);
}
static void mem(Out *o, uint wide, uint op, uint reg, uint base, uint disp) { mem_at(o, wide, op, reg, base, NONE, 0, disp); }

static void get(Out *o, uint reg, uint slot) {
    if (slot < 7) rr(o, 1, 0x8b, reg, slot_reg[slot]);
    else mem(o, 1, 0x8b, reg, RBP, o->spill - 8 * (slot - 7));
}
static void put(Out *o, uint slot, uint reg) {
    if (slot < 7) rr(o, 1, 0x89, reg, slot_reg[slot]);
    else mem(o, 1, 0x89, reg, RBP, o->spill - 8 * (slot - 7));
}

inline void shift_imm(Out *o, uint how, uint reg, uint by) { if (by) { rr(o, 1, 0xc1, how, reg); b1(o, by); } }
#define SHL 4
#define SHR 5
#define SAR 7
// Cuts a register to the N bits of a _BitInt(N), and extends it again. Registers and memory always hold such values.
static void cut(Out *o, uint reg, uint type) {
    if (!is_bitint(type) || width_of(type) == 32 || width_of(type) == 64) return;
    // One number each: written as single bytes, the first two came out wrong on the GPU, though not on the CPU.
    uint by = (64 - width_of(type)) << 24, code = 0xc0c148 | reg >> 3 | (reg & 7) << 16;
    b4(o, code | SHL << 19 | by);
    b4(o, code | (type & 1 ? SHR : SAR) << 19 | by);
}

// wide: extends a small integer to 64 bits instead of 32.
static void load_at(Out *o, uint reg, uint base, uint index, uint scale, uint disp, uint type, bool wide) {
    uint size = IS_PTR(type) ? 8 : basic_size(type), u = is_unsigned(type);
    uint op = size == 1 ? (u ? 0x0fb6 : 0x0fbe) : size == 2 ? (u ? 0x0fb7 : 0x0fbf) : size == 4 && wide && !u ? 0x63 : 0x8b;
    mem_at(o, size == 8 || (wide && !u), op, reg, base, index, scale, disp);
    if (spare_bits(type)) cut(o, reg, type); // another member of a union may have written it
}
static void load(Out *o, uint reg, uint base, uint disp, uint type) { load_at(o, reg, base, NONE, 0, disp, type, false); }
static void store(Out *o, uint reg, uint base, uint disp, uint type) {
    uint size = IS_PTR(type) ? 8 : basic_size(type);
    if (size == 2) b1(o, 0x66);
    mem(o, size == 8, size == 1 ? 0x88 : 0x89, reg, base, disp);
}
static void load_imm(Out *o, uint reg, ulong v) {
    if (v >> 32 == 0) { if (reg > 7) b1(o, 0x41); b1(o, 0xb8 + (reg & 7)); b4(o, (uint)v); }
    else if ((ulong)(long)(int)v == v) { b1(o, 0x48 | reg >> 3); b1(o, 0xc7); b1(o, 0xc0 | (reg & 7)); b4(o, (uint)v); }
    else { b1(o, 0x48 | reg >> 3); b1(o, 0xb8 + (reg & 7)); b8(o, v); }
}

// Jumps if condition code cc holds. Jumps start out long. Making one short only brings other code closer together, so one that
// fits once always will.
#define CC_ALWAYS 16
static void jump_if(Out *o, uint cc, uint target) {
    uint k = o->jumps++, size = cc == CC_ALWAYS ? 5 : 6;
    bool brief = k < 32 && (o->brief >> k & 1);
    if (o->mark && !brief && k < 32) {
        int far = target - (o->at + o->n + size);
        if (far >= 0 ? far < 128 : far + (int)size - 2 >= -128) o->brief |= 1u << k;
    }
    if (brief) { b1(o, cc == CC_ALWAYS ? 0xeb : 0x70 | cc); b1(o, (target - (o->at + o->n + 1)) & 255); return; }
    if (cc == CC_ALWAYS) b1(o, 0xe9); else { b1(o, 0x0f); b1(o, 0x80 | cc); }
    b4(o, target - (o->at + o->n + 4));
}
static void jump(Out *o, uint target) { jump_if(o, CC_ALWAYS, target); }
#define CC_Z 4
#define CC_NZ 5

inline bool is_wide(uint t) { return IS_PTR(t) || (is_int(t) && basic_size(t) == 8); }

// ---- Labels ------------------------------------------------------------------

inline uint row_of(Out *o, uint t) { return o->item + o->c->seq[t]; }
inline uint row_offset(constant Ctx *c, uint row) { return c->off[c->it_at[row]]; }
inline uint label(Out *o, uint t) { return row_offset(o->c, row_of(o, t)); }
inline uint after_self(Out *o, uint t) { uint row = row_of(o, t); return row_offset(o->c, row) + o->c->self_len[row]; }

// Just before node t's own exit code, once its operands are done.
static uint node_exit(Out *o, uint t) {
    constant Ctx *c = o->c;
    uint p = c->hi[t], at = c->site[p] ? row_offset(c, row_of(o, p) + c->fn_items[c->site[p] - 1] + 1) : after_self(o, p);
    for (uint n = innermost(c, p); n != NONE; n = c->parent[n]) {
        if (n == t) break;
        at += c->exit_len[row_of(o, n)];
    }
    return at;
}
// Loops that test before the body: their code is the body, then the step of a `for`, then the test (see `loop_moves`).
inline bool tests_first(constant Ctx *c, uint s) {
    return c->kind[s] == K_FOR || (c->kind[s] == K_WHILE && c->aux[s] == NONE);
}
// The token that ends the test of such a loop, whose own code is the jump back to the body.
inline uint test_end(constant Ctx *c, uint s) { return c->kind[s] == K_FOR ? c->aux2[s] : c->match[s + 1]; }
// Just after statement s.
static uint stmt_after(Out *o, uint s) {
    constant Ctx *c = o->c;
    uint last = c->st_end[s];
    for (uint x = c->end_in[last], p = last; x != NONE; x = c->up[x]) {
        if (tests_first(c, x)) last = test_end(c, x);
        if (x == s || c->st_end[x] != p) break;
    }
    return after_self(o, last);
}

// Copies n bytes from [rax] to [rcx], keeping slot registers and rax.
static void copy(Out *o, uint n) {
    if (n <= 64) {
        for (uint i = 0; i < n;) {
            uint left = n - i, size = left >= 8 ? 8 : left >= 4 ? 4 : left >= 2 ? 2 : 1;
            mem(o, size == 8, size == 1 ? 0x0fb6 : size == 2 ? 0x0fb7 : 0x8b, RDX, RAX, i);
            if (size == 2) b1(o, 0x66);
            mem(o, size == 8, size == 1 ? 0x88 : 0x89, RDX, RCX, i);
            i += size;
        }
        return;
    }
    rr(o, 1, 0x89, RSI, R8);
    rr(o, 1, 0x89, RDI, R9);
    rr(o, 1, 0x89, RAX, RSI);
    rr(o, 1, 0x89, RCX, RDI);
    load_imm(o, RCX, n);
    b2(o, 0xa4f3); // rep movsb
    rr(o, 1, 0x89, R8, RSI);
    rr(o, 1, 0x89, R9, RDI);
}
// Clears n bytes at [rbp + disp].
static void clear(Out *o, uint disp, uint n) {
    if (n <= 64) {
        b2(o, 0xc031); // xor eax, eax
        for (uint i = 0; i < n;) {
            uint left = n - i, size = left >= 8 ? 8 : left >= 4 ? 4 : left >= 2 ? 2 : 1;
            if (size == 2) b1(o, 0x66);
            mem(o, size == 8, size == 1 ? 0x88 : 0x89, RAX, RBP, disp + i);
            i += size;
        }
        return;
    }
    rr(o, 1, 0x89, RDI, R9);
    mem(o, 1, 0x8d, RDI, RBP, disp);
    b2(o, 0xc031);
    load_imm(o, RCX, n);
    b2(o, 0xaaf3); // rep stosb
    rr(o, 1, 0x89, R9, RDI);
}

// ---- Values in rax -----------------------------------------------------------

// Floating-point values also live in integer registers and slots, as raw bits.
// They visit xmm0 and xmm1 only for arithmetic.
#define XMM0_FROM_RAX 0xc06e0f4866UL
#define XMM1_FROM_RCX 0xc96e0f4866UL
#define RAX_FROM_XMM0 0xc07e0f4866UL
inline uint prefix(bool single) { return single ? 0xf3 : 0xf2; }

static void test_rax(Out *o, uint type) { // sets the zero flag if the value is 0
    if (is_float(type)) rr(o, type != TY_FLOAT, 0x01, RAX, RAX); // doubling drops the sign, so -0.0 is 0
    else rr(o, is_wide(type), 0x85, RAX, RAX);
}

static bool needs_code(uint from, uint to) {
    if (to == TY_NONE || to == TY_VOID || from == to) return false;
    if (to == TY_BOOL) return true;
    if (is_float(from) && is_float(to)) return (from == TY_FLOAT) != (to == TY_FLOAT);
    if (is_float(from) || is_float(to)) return true;
    if (!is_arith(to) && !IS_PTR(to)) return false;
    if (is_bitint(to)) return true;
    uint size = IS_PTR(to) ? 8 : basic_size(to), had = IS_PTR(from) ? 8 : basic_size(from);
    if (size == 4) return false;
    return size < 4 || had < 8;
}

static void int_to_float(Out *o, uint from, bool single) {
    uint p = prefix(single);
    if (is_wide(from) && is_unsigned(from)) { // halve large values, keeping the lowest bit for rounding
        bn(o, 0x0778c08548UL, 5);          // test rax, rax; js +7
        b1(o, p); bn(o, 0xc02a0f48UL, 4);  // cvtsi2sd xmm0, rax
        bn(o, 0x15eb, 2);                  // jmp +21
        bn(o, 0xe9d148c18948UL, 6);        // mov rcx, rax; shr rcx, 1
        bn(o, 0xc1094801e083UL, 6);        // and eax, 1; or rcx, rax
        b1(o, p); bn(o, 0xc12a0f48UL, 4);  // cvtsi2sd xmm0, rcx
        b1(o, p); bn(o, 0xc0580fUL, 3);    // addsd xmm0, xmm0
    } else {
        if (!is_wide(from)) bn(o, is_unsigned(from) ? 0xc089 : 0xc06348, is_unsigned(from) ? 2 : 3); // extend eax to rax
        b1(o, p); bn(o, 0xc02a0f48UL, 4);
    }
}
static void float_to_int(Out *o, bool single, uint to) {
    bn(o, XMM0_FROM_RAX, 5);
    if (single) bn(o, 0xc05a0ff3UL, 4);    // cvtss2sd xmm0, xmm0
    if (!(is_wide(to) && is_unsigned(to))) { bn(o, 0xc02c0f48f2UL, 5); return; } // cvttsd2si rax, xmm0
    load_imm(o, RCX, 0x43e0000000000000UL); // 2^63
    bn(o, XMM1_FROM_RCX, 5);
    bn(o, 0xc12e0f66UL, 4);                // ucomisd xmm0, xmm1
    bn(o, 0x0773, 2);                      // jae +7
    bn(o, 0xc02c0f48f2UL, 5);
    bn(o, 0x0eeb, 2);                      // jmp +14
    bn(o, 0xc15c0ff2UL, 4);                // subsd xmm0, xmm1
    bn(o, 0xc02c0f48f2UL, 5);
    bn(o, 0x3ff8ba0f48UL, 5);              // btc rax, 63
}

// Converts rax. Returns true if the result is in xmm0 instead, which it is if `to` is a floating-point type.
static bool convert(Out *o, uint from, uint to) {
    if (!needs_code(from, to)) return false;
    if (to == TY_BOOL) {
        test_rax(o, from);
        b3(o, 0xc0950f); // setne al
        b3(o, 0xc0b60f); // movzx eax, al
        return false;
    }
    if (is_float(from) && is_float(to)) {
        bn(o, XMM0_FROM_RAX, 5);
        b1(o, prefix(from == TY_FLOAT)); bn(o, 0xc05a0f, 3); // cvtss2sd or cvtsd2ss
        return true;
    }
    if (is_float(to)) { int_to_float(o, from, to == TY_FLOAT); return true; }
    if (is_float(from)) {
        float_to_int(o, from == TY_FLOAT, to);
        if (basic_size(to) >= 4 && !is_bitint(to)) return false;
        from = TY_LLONG;
    }
    if (is_bitint(to) && (basic_size(to) < 8 || is_wide(from))) { cut(o, RAX, to); return false; }
    switch (IS_PTR(to) ? 8 : basic_size(to)) {
        case 1: b3(o, is_unsigned(to) ? 0xc0b60f : 0xc0be0f); break;
        case 2: b3(o, is_unsigned(to) ? 0xc0b70f : 0xc0bf0f); break;
        case 8:
            if (is_unsigned(from)) b2(o, 0xc089); // mov eax, eax
            else b3(o, 0xc06348);                 // movsxd rax, eax
    }
    cut(o, RAX, to);
    return false;
}
static void convert_rax(Out *o, uint from, uint to) { if (convert(o, from, to)) bn(o, RAX_FROM_XMM0, 5); }

inline bool is_step(uint r) { return r == N_PREINC || r == N_PREDEC || r == N_POSTINC || r == N_POSTDEC; }
inline uint basic_size_of(uint t) { return IS_PTR(t) ? 8 : basic_size(t); }
// Positions relative to code offset 0.
static uint func_offset(constant Ctx *c, uint dcl) {
    uint def = c->dcl_def[dcl];
    if (def != NONE) return c->off[c->fn_item[c->fn[c->dcl_end[def]]]]; // the first row never moves
    return -THUNK * (c->link[L_IMPORTS] - c->imp_slot[c->dcl_imp[dcl]]); // thunks end where code starts
}
static uint var_offset(constant Ctx *c, uint dcl) { return c->dcl_loc[c->dcl_def[dcl]] - c->link[L_CODE]; }

// What fold_nodes finds out about each node.
#define F_GONE 1   // the user of this node reads it with arg_of
#define F_FLAGS 2  // a comparison that leaves its result in the flags
#define F_UNUSED 4 // the value is not needed
#define F_XMM 8    // a floating-point value in xmm(2 + slot) instead of the slot, which no call may come between
#define F_JUMPS 16 // part of a condition: its operands jump to where the whole condition leads
#define F_ELEM 32  // with F_GONE: an element of an array that the operator reads with element_arg
#define F_KEEP 64  // a floating-point value that has a row of IVAR, because a call may come before its use. In its slot if that gets no register
#define XMM 32     // as a register number: plus n for xmmN

// ---- Structs in pieces ---------------------------------------------------------

// A local or temporary struct that is passed by address, and has only a few plain members, has a row of IVAR for each
// member. These may be in registers, unless something needs the address of the whole struct (iv_mem). They follow the rows of
// the instance's variables: first those of the variables, then those of the temporary objects.
static uint temp_home(constant Ctx *c, uint n, uint t);
inline uint pieces(constant Ctx *c, uint ty) { return is_struct(c, ty) && by_address(c, ty) ? c->sp_n[ty - TY_REC] : 0; }
inline uint piece_member(constant Ctx *c, uint ty, uint k) { return c->sp_first[ty - TY_REC] + k; } // its DCL row
// The piece of struct type ty at an offset.
static uint piece_at(constant Ctx *c, uint ty, uint off) {
    uint n = pieces(c, ty);
    for (uint k = 0; k < n; k++) { uint d = piece_member(c, ty, k); if (c->dcl_kind[d] == D_MEMBER && c->dcl_off[d] == off) return k; }
    return NONE;
}
inline bool is_reference(constant Ctx *c, uint d) { return c->dcl_kind[d] == D_PARAM && by_address(c, c->dcl_type[d]); } // a struct passed by address
inline bool is_volatile(constant Ctx *c, uint d) { return (c->dcl_qual[d] & 2) || (!IS_PTR(c->dcl_type[d]) && (decl_flags(c, d) & DF_VOLATILE)); }
static uint var_pieces(constant Ctx *c, uint d) {
    return c->dcl_kind[d] != D_VAR || has_storage(c, d) || !c->dcl_fun[d] || (c->dcl_var[d] & V_ESCAPES) || c->dcl_align[d] == 16 || is_volatile(c, d) ? 0 : pieces(c, c->dcl_type[d]);
}
inline bool is_kept(constant Ctx *c, uint t) { return (c->fold[t] & (F_KEEP | F_GONE)) == F_KEEP; } // not parentheses around it
static uint temp_pieces(constant Ctx *c, uint t) { return is_kept(c, t) ? 1 : c->nocode[t] || c->role[t] == N_LITERAL || !temp_size(c, t) ? 0 : pieces(c, c->ty[t]); }
inline uint var_row(constant Ctx *c, uint n, uint d) { return c->in_var[n] + d - c->fn_dcl[c->in_fn[n]]; }
// The first row of the pieces of variable d, or of temporary object t, of instance n; NONE if it has none.
static uint var_object(constant Ctx *c, uint n, uint d) {
    uint f = c->in_fn[n];
    return var_pieces(c, d) ? c->in_var[n] + c->fn_dcls[f] + c->dcl_pc[d] - c->dcl_pc[c->fn_dcl[f]] : NONE;
}
static uint temp_object(constant Ctx *c, uint n, uint t) {
    uint f = c->in_fn[n];
    return temp_pieces(c, t) ? c->in_var[n] + c->fn_dcls[f] + c->fn_dpc[f] + c->tok_pc[t] - c->tok_pc[c->func_tok[f]] : NONE;
}
static uint result_var(constant Ctx *c, uint t, uint *off);
// The pieces of the struct that node t stands for, in instance n.
static uint node_object(constant Ctx *c, uint n, uint t) {
    uint b = strip_groups(c, t), k = c->pl_kind[b], off = 0;
    if (!pieces(c, c->ty[b])) return NONE;
    if (c->role[b] == N_CALL) {
        uint flags = c->calls[b];
        if (flags & CF_RETURN) return c->in_obj[n];
        if (!(flags & CF_VAR)) return temp_object(c, n, b);
        uint d = result_var(c, b, &off);
        return off ? NONE : c->iv_obj[var_row(c, n, d)];
    }
    if (c->pl_off[b] || !(k == PL_VAR || k == PL_PTR)) return NONE;
    uint d = c->pl_dcl[b];
    return has_storage(c, d) || (k == PL_PTR && !is_reference(c, d)) ? NONE : c->iv_obj[var_row(c, n, d)];
}
// The same, or NONE if the struct must be in memory.
static uint split_object(constant Ctx *c, uint n, uint t) {
    uint row = node_object(c, n, t);
    return row != NONE && c->iv_mem[row] ? NONE : row;
}
// The row of the member that node t is, if it has one.
static uint node_piece(constant Ctx *c, uint n, uint t) {
    uint k = c->pl_kind[t], d = c->pl_dcl[t], ty, row;
    if (!is_scalar(c->ty[t])) return NONE;
    if (k == PL_TEMP) { row = temp_object(c, n, d); ty = c->ty[d]; }
    else if ((k == PL_VAR && !has_storage(c, d) && is_struct(c, c->dcl_type[d])) || (k == PL_PTR && is_reference(c, d))) { row = c->iv_obj[var_row(c, n, d)]; ty = c->dcl_type[d]; }
    else return NONE;
    uint at = row == NONE ? NONE : piece_at(c, ty, c->pl_off[t]);
    return at == NONE ? NONE : row + at;
}

// ---- Operands ----------------------------------------------------------------

// Where the value of an expression is when its user needs it: in a register, a number, in memory, or the address of something
// in memory. Variables, constants and members that are used at once emit no code of their own (see `folds`).
enum { A_REG, A_IMM, A_MEM, A_ADDR, A_XMM, A_WIDE }; // A_WIDE: a 32-bit register that must be extended
typedef struct { uint kind, reg, disp, type; bool wide; ulong v; uint index, scale; bool ext; } Arg; // ext: an int whose register always holds it extended to 64 bits. reg: also the base of an address. index: 0, or 1 + a register to add, times 2^scale


inline bool is_imm(constant Ctx *c, uint t) { // not `&x` of a constexpr x
    return is_num(c, t) && is_scalar(c->ty[t]) && !(c->role[t] == N_ID && !c->ld[t] && c->dcl_kind[c->use[t]] == D_VAR);
}
// Does operand t get its value from a constant in memory, next to the strings? All floating-point ones do, except 0.
static uint pooled(constant Ctx *c, uint t) { // its size
    uint as = c->conv[t] != TY_NONE ? c->conv[t] : value_type(c, t);
    if (c->nocode[t] || c->role[t] <= N_SEP || !(c->fold[t] & F_GONE) || !is_float(as) || !is_imm(c, t) || !c->cval[t]) return 0;
    return c->parent[t] != NONE && is_imm(c, c->parent[t]) ? 0 : as == TY_FLOAT ? 4 : 8;
}
static Arg slot_arg(Out *o, uint s) {
    Arg a = {s < 7 ? A_REG : A_MEM, s < 7 ? slot_reg[s] : RBP, s < 7 ? 0 : o->spill - 8 * (s - 7), TY_ULLONG, false, 0};
    return a;
}
// Where the variable or piece of a row of IVAR is: a register, or its address.
static Arg row_arg(Out *o, uint row) {
    uint own = o->c->iv_reg[row];
    Arg a = {own >= XMM ? A_XMM : own ? A_REG : A_ADDR, own ? own & 31 : RBP, own ? 0 : o->c->iv_loc[row], o->c->iv_ty[row], false, 0, 0, 0, own && o->c->iv_ext[row]};
    return a;
}
// The same for variable d.
static Arg var_arg(Out *o, uint d) {
    constant Ctx *c = o->c;
    if (!has_storage(c, d)) return row_arg(o, c->iv_use[o->var + d]);
    Arg a = {A_ADDR, RIP, var_offset(c, d), TY_VOID, false, 0};
    return a;
}
// Where pointer variable d points, or where struct parameter d is, which is passed by address.
static Arg target_arg(Out *o, uint d, uint scratch) {
    constant Ctx *c = o->c;
    uint i = o->var + d, row = c->iv_use[i];
    Arg a = {A_ADDR, RBP, c->iv_loc[i], TY_VOID, false, 0};
    if (c->iv_frame[i] && is_reference(c, d)) return a;
    a.disp = c->iv_off[i];
    a.reg = c->iv_reg[row];
    if (!a.reg) { mem(o, 1, 0x8b, scratch, RBP, c->iv_loc[row]); a.reg = scratch; }
    return a;
}
// The address of place t, whose slot is s, or the register it is. scratch may receive a pointer that is in the frame.
static Arg place_arg(Out *o, uint t, uint s, uint scratch) {
    constant Ctx *c = o->c;
    uint k = c->pl_kind[t], piece = node_piece(c, o->inst, t);
    Arg a = {A_ADDR, s < 7 ? slot_reg[s] : scratch, 0, TY_VOID, false, 0};
    if (piece != NONE) { a = row_arg(o, piece); a.type = c->ty[t]; return a; }
    if (k == PL_TEMP) { a.reg = RBP; a.disp = temp_home(c, o->inst, c->pl_dcl[t]); }
    else if (k == PL_VAR) a = var_arg(o, c->pl_dcl[t]);
    else if (k == PL_PTR) a = target_arg(o, c->pl_dcl[t], scratch);
    else if (s >= 7) get(o, scratch, s);
    if (a.kind == A_ADDR) a.disp += c->pl_off[t];
    a.type = c->ty[t];
    return a;
}
static Arg arg_of(Out *o, uint t, uint s, uint scratch) {
    constant Ctx *c = o->c;
    if (c->fold[t] & F_XMM) { Arg x = {A_XMM, 2 + s - o->slot, 0, TY_DOUBLE, false, 0}; return x; }
    if (c->fold[t] & F_KEEP) {
        uint reg = c->iv_reg[temp_object(c, o->inst, strip_groups(c, t))];
        Arg x = {A_XMM, reg - XMM, 0, TY_DOUBLE, false, 0};
        return reg ? x : slot_arg(o, s);
    }
    if (!(c->fold[t] & F_GONE)) return slot_arg(o, s);
    Arg a = {A_IMM, 0, 0, TY_ULLONG, false, c->cval[t]};
    uint size = pooled(c, t);
    Arg constant_ = {A_MEM, RIP, c->link[L_STRS] + c->str_off[t] - c->link[L_CODE], size == 4 ? TY_FLOAT : TY_DOUBLE, false, 0};
    if (size) return constant_;
    if (is_imm(c, t)) return a;
    uint b = strip_groups(c, t), to = c->conv[t];
    bool address = c->role[b] == N_ADDR;
    if (address) b = strip_groups(c, c->rc[b]);
    a = place_arg(o, b, s, scratch);
    if (address || !c->ld[b]) return a;
    a.wide = basic_size_of(c->ty[b]) < 8 && is_wide(to);
    if (a.kind == A_ADDR) a.kind = A_MEM;
    else if (a.wide && !a.ext) a.kind = A_WIDE;
    return a;
}
// The address of the object that operand t stands for.
static Arg object_arg(Out *o, uint t, uint s, uint scratch) {
    if (o->c->fold[t] & F_GONE) return arg_of(o, t, s, scratch);
    Arg a = {A_ADDR, s < 7 ? slot_reg[s] : scratch, 0, TY_VOID, false, 0};
    if (s >= 7) get(o, scratch, s);
    return a;
}
static void xmm_from(Out *o, uint x, uint reg) { b1(o, 0x66); rr(o, 1, 0x0f6e, x, reg); }
static void xmm_to(Out *o, uint reg, uint x) { b1(o, 0x66); rr(o, 1, 0x0f7e, x, reg); }
static void xmm_copy(Out *o, uint to, uint from) { if (to != from) rr(o, 0, 0x0f28, to, from); }
inline uint index_of(Arg a) { return a.index ? a.index - 1 : NONE; }
static void mem_arg(Out *o, uint wide, uint op, uint reg, Arg a) { mem_at(o, wide, op, reg, a.reg, index_of(a), a.scale, a.disp); }
// Is operand a memory that an instruction for 32 or 64 bits can use as it is?
inline bool is_direct_mem(Arg a, uint wide) { return a.kind == A_MEM && !a.wide && basic_size_of(a.type) == (wide ? 8 : 4); }
static void extend(Out *o, uint to, uint from) { rr(o, 1, 0x63, to, from); } // movsxd
static void fetch(Out *o, uint reg, Arg a) {
    if (a.kind == A_IMM) load_imm(o, reg, a.v);
    else if (a.kind == A_XMM) xmm_to(o, reg, a.reg);
    else if (a.kind == A_WIDE) { if (is_unsigned(a.type)) rr(o, 0, 0x8b, reg, a.reg); else rr(o, 1, 0x63, reg, a.reg); }
    else if (a.kind == A_MEM) load_at(o, reg, a.reg, index_of(a), a.scale, a.disp, a.type, a.wide);
    else if (a.kind == A_REG || (!a.disp && a.reg != RIP)) { if (reg != a.reg) rr(o, 1, 0x8b, reg, a.reg); }
    else mem(o, 1, 0x8d, reg, a.reg, a.disp);
}
static void fetch_xmm(Out *o, uint x, Arg a, uint type) {
    if (a.kind == A_MEM) { b1(o, prefix(type == TY_FLOAT)); mem_arg(o, 0, 0x0f10, x, a); return; }
    if (a.kind == A_XMM) { xmm_copy(o, x, a.reg); return; }
    if (a.kind == A_IMM && !a.v) { rr(o, 0, 0x0f57, x, x); return; } // xorps
    if (a.kind == A_IMM) { load_imm(o, RAX, a.v); a.reg = RAX; }
    xmm_from(o, x, a.reg);
}
static void store_arg(Out *o, Arg to, Arg v, uint type) {
    uint size = IS_PTR(type) ? 8 : basic_size(type);
    if (to.ext && v.kind == A_IMM) v.v = (ulong)(long)(int)v.v;
    if (to.ext && v.kind == A_MEM && basic_size_of(v.type) == 4) { v.type = TY_INT; v.wide = true; fetch(o, to.reg, v); return; }
    if (to.ext && v.kind == A_REG && !v.ext) { extend(o, to.reg, v.reg); return; }
    if (to.kind == A_REG) { fetch(o, to.reg, v); if (to.ext && v.kind != A_IMM && v.kind != A_REG) extend(o, to.reg, to.reg); return; }
    if (to.kind == A_XMM) { fetch_xmm(o, to.reg, v, type); return; }
    if (v.kind == A_IMM && to.reg != RIP && (size < 8 || (ulong)(long)(int)v.v == v.v)) {
        if (size == 2) b1(o, 0x66);
        mem(o, size == 8, size == 1 ? 0xc6 : 0xc7, 0, to.reg, to.disp);
        bn(o, v.v, min(size, 4u));
        return;
    }
    if (v.kind == A_XMM) { b1(o, prefix(type == TY_FLOAT)); mem(o, 0, 0x0f11, v.reg, to.reg, to.disp); return; }
    if (v.kind != A_REG) { fetch(o, RAX, v); v.reg = RAX; }
    store(o, v.reg, to.reg, to.disp, type);
}
// Copies a struct with pieces. Each side is the row of its pieces or, for NONE, an address in a register other than rax.
static void copy_pieces(Out *o, uint ty, uint to, uint to_reg, uint from, uint from_reg) {
    constant Ctx *c = o->c;
    for (uint k = 0, n = pieces(c, ty); k < n && to != from; k++) {
        uint d = piece_member(c, ty, k), as = c->dcl_type[d];
        if (c->dcl_kind[d] != D_MEMBER) continue;
        Arg a = {A_ADDR, to_reg, c->dcl_off[d], as, false, 0}, v = {A_ADDR, from_reg, c->dcl_off[d], as, false, 0};
        if (to != NONE) a = row_arg(o, to + k);
        if (from != NONE) v = row_arg(o, from + k);
        v.type = as;
        if (v.kind == A_ADDR) v.kind = A_MEM;
        store_arg(o, a, v, as);
    }
}

enum { X_ADD, X_OR, X_AND = 4, X_SUB, X_XOR, X_CMP };
// reg = reg x a, or only the flags for X_CMP. May use rcx.
static void alu(Out *o, uint x, uint wide, uint reg, Arg a) {
    if (a.kind == A_IMM && (!wide || (ulong)(long)(int)a.v == a.v)) {
        bool small = (int)a.v >= -128 && (int)a.v < 128;
        rr(o, wide, small ? 0x83 : 0x81, x, reg);
        if (small) b1(o, a.v & 255); else b4(o, (uint)a.v);
        return;
    }
    if (is_direct_mem(a, wide)) { mem_arg(o, wide, 8 * x + 3, reg, a); return; }
    if (a.kind != A_REG) { fetch(o, RCX, a); a.reg = RCX; }
    rr(o, wide, 8 * x + 3, reg, a.reg);
}

inline bool is_compare(uint op) { return op == T_EQ || op == T_NE || op == '<' || op == '>' || op == T_LE || op == T_GE; }
// The condition code that says that a comparison holds. Floating-point == and != need two, and do not come here.
static uint condition(uint op, uint t) {
    bool u = is_unsigned(t) || is_float(t);
    switch (op) {
        case T_EQ: return 4;
        case T_NE: return 5;
        case '<': return is_float(t) ? 7 : u ? 2 : 12;
        case '>': return u ? 7 : 15;
        case T_LE: return is_float(t) ? 3 : u ? 6 : 14;
    }
    return u ? 3 : 13; // >=
}
// Sets the flags for a comparison of operands of type t.
static void compare(Out *o, uint op, uint t, Arg a, Arg b) {
    if (!is_float(t)) {
        uint w = is_wide(t);
        if (is_direct_mem(a, w)) {
            if (b.kind == A_REG) { mem_arg(o, w, 0x39, b.reg, a); return; }
            if (b.kind == A_IMM && a.reg != RIP && (!w || (ulong)(long)(int)b.v == b.v)) {
                bool small = (int)b.v >= -128 && (int)b.v < 128;
                mem_arg(o, w, small ? 0x83 : 0x81, X_CMP, a);
                if (small) b1(o, b.v & 255); else b4(o, (uint)b.v);
                return;
            }
        }
        if (a.kind != A_REG) { fetch(o, RAX, a); a.reg = RAX; }
        alu(o, X_CMP, w, a.reg, b);
        return;
    }
    // Unordered sets carry, zero and parity, so test "above" with swapped operands.
    bool swap = op == '<' || op == T_LE;
    Arg first = swap ? b : a, second = swap ? a : b;
    uint x = first.kind == A_XMM ? first.reg : 0, y = second.kind == A_XMM ? second.reg : 1;
    fetch_xmm(o, x, first, t);
    if (second.kind != A_MEM) fetch_xmm(o, y, second, t);
    if (t != TY_FLOAT) b1(o, 0x66);
    if (second.kind == A_MEM) mem_arg(o, 0, 0x0f2e, x, second); else rr(o, 0, 0x0f2e, x, y); // ucomisd
}
inline void shift(Out *o, uint wide, uint how, uint reg, uint by) { if (by) { rr(o, wide, 0xc1, how, reg); b1(o, by); } }
// to = from * v. May use rcx.
static void times(Out *o, uint wide, uint to, uint from, ulong v) {
    if (!wide) v = (uint)v;
    uint n = (uint)v, k = n ? popcount((n & -n) - 1) : 0, odd = n >> k;
    if (!v) { load_imm(o, to, 0); return; }
    if (v >> 32 == 0 && (odd == 1 || odd == 3 || odd == 5 || odd == 9)) {
        if (odd > 1) mem_at(o, wide, 0x8d, to, from, from, odd == 3 ? 1 : odd == 5 ? 2 : 3, 0); // lea
        else if (to != from) rr(o, 1, 0x8b, to, from);
        shift(o, wide, SHL, to, k);
        return;
    }
    if (!wide || (ulong)(long)(int)v == v) {
        bool small = (int)n >= -128 && (int)n < 128;
        rr(o, wide, small ? 0x6b : 0x69, to, from);
        if (small) b1(o, n & 255); else b4(o, n);
        return;
    }
    load_imm(o, RCX, v);
    if (to != from) rr(o, 1, 0x8b, to, from);
    rr(o, 1, 0x0faf, to, RCX);
}
// floor(high * 2^64 / d), for high < d.
static ulong fraction(ulong high, ulong d) {
    ulong q = 0;
    for (uint i = 0; i < 64; i++) {
        bool carry = high >> 63;
        high <<= 1;
        q <<= 1;
        if (carry || high >= d) { high -= d; q |= 1; }
    }
    return q;
}
// reg = a / v or, for rest, a % v, for a constant v other than 0. Uses rax, rcx, rdx and r11.
// Apart from powers of two, this multiplies by 2^n / v, rounded up, and keeps the high half. That is exact if n is large enough:
// 64 for 32-bit numbers. 64-bit ones need a factor of 65 bits, whose top bit is an addition.
static void divide_by(Out *o, bool rest, uint t, uint reg, Arg a, ulong v) {
    uint w = is_wide(t), u = is_unsigned(t), bits = w ? 64 : 32;
    if (!w) v = u ? (ulong)(uint)v : (ulong)(long)(int)v;
    bool negative = !u && v >> 63;
    ulong m = negative ? -v : v;
    uint top = (uint)(m >> 32), k = top ? 63 - clz(top) : 31 - clz((uint)m);
    Arg r = {A_REG, RAX, 0, TY_ULLONG, false, 0, 0, 0};
    if (m == 1 && rest) { load_imm(o, reg, 0); return; }
    fetch(o, RAX, a);
    if (m == 1UL << k) {
        Arg mask = {A_IMM, 0, 0, TY_ULLONG, false, m - 1, 0, 0};
        if (!u && k) { // negative numbers are rounded up
            if (w) b1(o, 0x48);
            b1(o, 0x99); // cdq / cqo
            shift(o, w, SHR, RDX, bits - k);
            rr(o, w, 0x01, RDX, RAX);
        }
        if (rest) {
            alu(o, X_AND, w, RAX, mask);
            if (!u) rr(o, w, 0x29, RDX, RAX);
        } else {
            shift(o, w, u ? SHR : SAR, RAX, k);
            if (negative) rr(o, w, 0xf7, 3, RAX);
        }
        fetch(o, reg, r);
        return;
    }
    if (!w) {
        if (u) rr(o, 0, 0x8b, RAX, RAX); else rr(o, 1, 0x63, RAX, RAX);
        if (rest) rr(o, 1, 0x8b, R11, RAX);
        load_imm(o, RCX, fraction(1, m) + 1);
        rr(o, 1, 0xf7, u ? 4 : 5, RCX); // mul or imul: the high half goes to rdx
        if (!u) { rr(o, 1, 0x8b, RAX, RDX); shift(o, 1, SHR, RAX, 63); rr(o, 0, 0x01, RAX, RDX); }
    } else {
        rr(o, 1, 0x8b, R11, RAX);
        load_imm(o, RAX, fraction(u ? (k == 63 ? 0 : 2UL << k) - m : 1UL << k, m) + 1);
        rr(o, 1, 0xf7, u ? 4 : 5, R11);
        rr(o, 1, 0x8b, RAX, R11);
        if (u) {
            rr(o, 1, 0x29, RDX, RAX);
            shift(o, 1, SHR, RAX, 1);
            rr(o, 1, 0x01, RAX, RDX);
            shift(o, 1, SHR, RDX, k);
        } else {
            rr(o, 1, 0x01, RAX, RDX);
            shift(o, 1, SAR, RDX, k);
            shift(o, 1, SHR, RAX, 63);
            rr(o, 1, 0x01, RAX, RDX);
        }
    }
    r.reg = RDX;
    if (rest) {
        times(o, w, RAX, RDX, m);
        rr(o, w, 0x29, RAX, R11);
        r.reg = R11;
    } else if (negative) rr(o, w, 0xf7, 3, RDX);
    fetch(o, reg, r);
}
// rax /= size, for a difference of pointers, which is a multiple of it.
static void divide_exactly(Out *o, uint size) {
    uint k = popcount((size & -size) - 1);
    ulong odd = size >> k, inverse = odd; // right in the lowest 3 bits; each step doubles that
    shift(o, 1, SAR, RAX, k);
    if (odd == 1) return;
    for (uint i = 0; i < 5; i++) inverse *= 2 - odd * inverse;
    load_imm(o, RCX, inverse);
    rr(o, 1, 0x0faf, RAX, RCX);
}
// reg = a op b, for operands of type t. reg is rax, xmm0, or the slot of a. Uses rax, rcx, rdx, xmm0 and xmm1, and r11 if b is a number.
static void binary(Out *o, uint op, uint t, uint reg, Arg a, Arg b) {
    uint w = is_wide(t), u = is_unsigned(t);
    if (is_compare(op)) {
        compare(o, op, t, a, b);
        if (is_float(t) && op == T_EQ) bn(o, 0xc820c19b0fc0940fUL, 8);      // sete al; setnp cl; and al, cl
        else if (is_float(t) && op == T_NE) bn(o, 0xc808c19a0fc0950fUL, 8); // setne al; setp cl; or al, cl
        else { b1(o, 0x0f); b1(o, 0x90 | condition(op, t)); b1(o, 0xc0); }
        rr(o, 0, 0x0fb6, reg, RAX);
        return;
    }
    if (is_float(t)) {
        uint code = op == '+' ? 0x0f58 : op == '-' ? 0x0f5c : op == '*' ? 0x0f59 : 0x0f5e;
        uint x = reg >= XMM ? reg - XMM : 0, y = b.kind == A_XMM ? b.reg : 1;
        fetch_xmm(o, x, a, t);
        if (b.kind != A_MEM) fetch_xmm(o, y, b, t);
        b1(o, prefix(t == TY_FLOAT));
        if (b.kind == A_MEM) mem_arg(o, 0, code, x, b); else rr(o, 0, code, x, y);
        if (reg < XMM) xmm_to(o, reg, x);
        return;
    }
    if (op == '/' || op == '%') {
        if (b.kind == A_IMM && (w ? b.v != 0 : (uint)b.v != 0)) { divide_by(o, op == '%', t, reg, a, b.v); return; }
        fetch(o, RAX, a);
        fetch(o, RCX, b);
        if (u) b2(o, 0xd231); // xor edx, edx
        else { if (w) b1(o, 0x48); b1(o, 0x99); } // cdq / cqo
        rr(o, w, 0xf7, u ? 6 : 7, RCX);
        a.kind = A_REG;
        a.reg = op == '%' ? RDX : RAX;
        fetch(o, reg, a);
        return;
    }
    if (a.kind == A_IMM && (op == '+' || op == '*' || op == '&' || op == '|' || op == '^')) { Arg other = a; a = b; b = other; }
    if (op == '*' && b.kind == A_IMM && a.kind == A_REG) { times(o, w, reg, a.reg, b.v); return; }
    fetch(o, reg, a);
    uint x = X_ADD;
    switch (op) {
        case '*':
            if (b.kind == A_IMM) { times(o, w, reg, reg, b.v); return; }
            if (is_direct_mem(b, w)) { mem_arg(o, w, 0x0faf, reg, b); return; }
            if (b.kind != A_REG) { fetch(o, RCX, b); b.reg = RCX; }
            rr(o, w, 0x0faf, reg, b.reg);
            return;
        case T_SHL: case T_SHR: {
            uint how = op == T_SHL ? SHL : u ? SHR : SAR;
            if (b.kind == A_IMM) { rr(o, w, 0xc1, how, reg); b1(o, (uint)b.v & (w ? 63 : 31)); return; }
            fetch(o, RCX, b);
            rr(o, w, 0xd3, how, reg);
            return;
        }
        case '-': x = X_SUB; break;
        case '&': x = X_AND; break;
        case '|': x = X_OR; break;
        case '^': x = X_XOR; break;
    }
    alu(o, x, w, reg, b);
}

// An operand that is a number of elements, in bytes. May use rcx.
static Arg scaled(Out *o, Arg a, uint size) {
    if (a.kind == A_IMM) { a.v *= size; return a; }
    if (size == 1) return a;
    if (a.kind != A_REG) { fetch(o, RCX, a); a.reg = RCX; }
    times(o, 1, RCX, a.reg, size);
    a.kind = A_REG;
    a.reg = RCX;
    return a;
}
// Element t of an array, whose slot is s, as a place in memory. The index is not a constant. May use registers base and scratch.
// Sizes other than 1, 2, 4 and 8 need scratch to be rcx.
static Arg element_arg(Out *o, uint t, uint s, uint base, uint scratch) {
    constant Ctx *c = o->c;
    uint l = c->lc[t], x = c->rc[t], size = size_of(c, c->ty[t]), scale = size & 1 ? 0 : size & 2 ? 1 : size & 4 ? 2 : 3;
    bool swapped = !IS_PTR(value_type(c, l));
    Arg a = arg_of(o, swapped ? x : l, s + swapped, base), b = arg_of(o, swapped ? l : x, s + !swapped, scratch);
    if (a.kind == A_MEM || a.kind == A_IMM || a.reg == RIP) { fetch(o, base, a); a.reg = base; a.disp = 0; }
    if (a.kind == A_REG) a.disp = 0;
    if (b.kind == A_IMM) a.disp += (uint)b.v * size;
    else {
        b = scaled(o, b, size >> scale);
        if (b.kind != A_REG) { fetch(o, scratch, b); b.reg = scratch; }
        a.index = b.reg + 1;
        a.scale = scale;
    }
    a.kind = A_ADDR;
    a.type = c->ty[t];
    a.wide = false;
    return a;
}

inline uint unsigned_of_size(uint n) { return n == 1 ? TY_UCHAR : n == 2 ? TY_USHORT : n == 4 ? TY_UINT : TY_ULLONG; }

// Loads a scalar into rax, or part of one if `bits` describes a bit-field.
static void load_part(Out *o, uint base, uint disp, uint type, uint bits) {
    if (!bits) { load(o, RAX, base, disp, type); return; }
    uint at = bits & 255, w = bits >> 8;
    load(o, RAX, base, disp, unsigned_of_size(basic_size(type)));
    shift_imm(o, SHL, RAX, 64 - at - w);
    shift_imm(o, is_unsigned(type) ? SHR : SAR, RAX, 64 - w);
}
// Stores rax. For bit-fields rax becomes the value as stored. Uses rcx, rdx, r9.
static void store_part(Out *o, uint base, uint disp, uint type, uint bits) {
    if (!bits) { store(o, RAX, base, disp, type); return; }
    uint at = bits & 255, w = bits >> 8, unit = unsigned_of_size(basic_size(type));
    ulong mask = (w == 64 ? ~0UL : (1UL << w) - 1) << at;
    load(o, R9, base, disp, unit);
    load_imm(o, RCX, ~mask);
    rr(o, 1, 0x21, RCX, R9);
    rr(o, 1, 0x89, RAX, RDX);
    shift_imm(o, SHL, RDX, 64 - w);
    shift_imm(o, SHR, RDX, 64 - w - at);
    rr(o, 1, 0x09, RDX, R9);
    store(o, R9, base, disp, unit);
    shift_imm(o, SHL, RAX, 64 - w);
    shift_imm(o, is_unsigned(type) ? SHR : SAR, RAX, 64 - w);
}

// The same for a place that may be a register.
static void load_place(Out *o, Arg p, uint type, uint bits) { if (p.kind == A_ADDR) load_part(o, p.reg, p.disp, type, bits); else fetch(o, RAX, p); }
static void store_place(Out *o, Arg p, uint type, uint bits) {
    if (p.kind == A_ADDR) store_part(o, p.reg, p.disp, type, bits);
    else if (p.kind == A_XMM) xmm_from(o, p.reg, RAX);
    else if (p.ext) extend(o, p.reg, RAX);
    else rr(o, 1, 0x8b, p.reg, RAX);
}

// ---- Nodes -------------------------------------------------------------------

inline uint step_of(constant Ctx *c, uint t) { return IS_PTR(t) ? size_of(c, t - PTR) : 1; }
inline bool direct_call(constant Ctx *c, uint t) { // t is a function name being called
    if (c->role[t] != N_ID) return false;
    uint p = c->parent[t], n = t;
    while (p != NONE && c->role[p] == N_GROUP) { n = p; p = c->parent[p]; }
    return p != NONE && c->role[p] == N_CALL && c->lc[p] == n && rec_kind(c, c->ty[t]) == R_FUNC;
}

static void emit_name(Out *o, uint t) {
    constant Ctx *c = o->c;
    if (c->kind[t] == K_VA) { // just after the last named parameter
        uint type = c->dcl_type[c->fn_dcl[c->fn[t] - 1]] - TY_REC, n = by_address(c, c->ty_child[type]);
        Params q = params_begin(c, type);
        while (params_next(c, &q) != NONE) n++;
        mem(o, 1, 0x8d, RAX, RBP, 16 + 8 * n);
        return;
    }
    uint d = c->use[t];
    if (c->dcl_kind[d] == D_FUNC) { mem(o, 1, 0x8d, RAX, RIP, func_offset(c, d)); return; }
    bool address = c->dcl_kind[d] == D_PARAM && by_address(c, c->dcl_type[d]);
    Arg a = address ? target_arg(o, d, R10) : var_arg(o, d);
    if (c->ld[t] && !address && a.kind == A_ADDR) { a.kind = A_MEM; a.type = c->ty[t]; }
    fetch(o, RAX, a);
}

// Frame offset of the temporary object that node t owns in instance n.
static uint temp_home(constant Ctx *c, uint n, uint t) {
    uint f = c->in_fn[n];
    return -(SAVED + c->in_frame[n] + c->fn_locals[f] + c->tmp_off[t] - c->tmp_off[c->func_tok[f]] + temp_size(c, t));
}
inline uint temp_offset(Out *o, uint t) { return temp_home(o->c, o->inst, t); }

// The variable that call t with CF_VAR fills. Adds the place within it to off.
static uint result_var(constant Ctx *c, uint t, uint *off) {
    uint top = t;
    while (c->parent[top] != NONE && c->role[c->parent[top]] == N_GROUP) top = c->parent[top];
    uint p = c->parent[top], to = p == NONE ? NONE : strip_groups(c, c->lc[p]);
    *off += p == NONE ? c->ini_off[top] : c->pl_off[to];
    return p == NONE ? c->ini_own[top] : c->pl_dcl[to];
}
// Where the instance's own result goes, if it is a struct returned by address.
static void result_address(Out *o, uint reg) {
    bool hidden = o->c->in_hidden[o->inst]; // the caller of the whole function decides
    mem(o, 1, hidden ? 0x8b : 0x8d, reg, RBP, hidden ? 16 : o->c->in_result[o->inst]);
}

// ---- Inlined calls -----------------------------------------------------------

// Argument k of a call, counting from 0.
static uint argument(constant Ctx *c, uint call, uint k) {
    uint a = c->rc[call];
    for (uint i = c->aux[call] - 1; i > k; i--) a = c->lc[a];
    return k ? c->rc[a] : a;
}
// Instance n's own room for variable d.
static uint var_home(constant Ctx *c, uint n, uint d) {
    uint f = c->in_fn[n], down = SAVED + c->in_frame[n];
    if (c->dcl_kind[d] == D_PARAM) return c->in_up[n] == NONE ? c->dcl_loc[d] : -(down + c->fn_locals[f] + c->fn_temps[f] + c->dcl_loc[d] - 8);
    down += c->dcl_loc[d] - c->fn_base[f] + c->dcl_size[d];
    return -(c->dcl_align[d] == 16 ? down & ~15u : down); // rbp is a multiple of 16
}
// Does instance n store its result where the caller of the whole function wants it?
static bool is_hidden(constant Ctx *c, uint n) {
    while (c->in_up[n] != NONE && (c->calls[c->in_call[n]] & CF_RETURN)) n = c->in_up[n];
    return c->in_up[n] == NONE;
}
enum { SP_ROW, SP_TEMP, SP_HIDDEN };
typedef struct { uint kind, n, d, disp; } Spot; // disp bytes into variable d of instance n or what that points to, or into its temporary object d

// Finds what variable d of instance n really is, or for NONE the place of the result. A parameter that is never changed is
// the argument itself, if that is a variable, a member of one, or a temporary object. A variable that is always returned is the result.
static Spot spot_of(constant Ctx *c, uint n, uint d) {
    uint off = 0;
    bool member = false; // looking for a member of a struct
    Spot self = {SP_ROW, n, d, 0};
    for (uint i = 0; i < 64; i++) {
        uint up = c->in_up[n], call = c->in_call[n];
        if (d == NONE) {
            if (up == NONE) { Spot s = {SP_HIDDEN, n, d, off}; return s; }
            uint flags = c->calls[call];
            if (!(flags & (CF_RETURN | CF_VAR))) { Spot s = {SP_TEMP, up, call, off}; return s; }
            if (flags & CF_VAR) d = result_var(c, call, &off);
            n = up;
            continue;
        }
        if (up == NONE) break;
        if (c->dcl_kind[d] == D_VAR && c->fn_named[c->in_fn[n]] == d && !is_hidden(c, n)) { d = NONE; continue; }
        if (c->dcl_kind[d] != D_PARAM) break;
        uint ty = c->dcl_type[d], hidden = by_address(c, c->ty[call]), a = argument(c, call, (c->dcl_loc[d] - 16) / 8 - hidden), b = strip_groups(c, a);
        uint k = c->pl_kind[b], v = c->pl_dcl[b];
        bool object = (k == PL_VAR && !has_storage(c, v)) || (k == PL_PTR && is_reference(c, v)); // b is in a local variable
        if (by_address(c, ty)) {
            bool copied = c->calls[a] & CF_COPY;
            if (copied || c->role[b] == N_CALL || c->role[b] == N_LITERAL) { Spot s = {SP_TEMP, up, copied ? a : b, off}; return s; }
            if (!object) break;
            off += c->pl_off[b];
        } else {
            if ((c->dcl_var[d] & (V_WRITTEN | V_ESCAPES | V_REG)) != V_REG || !(c->fold[a] & F_GONE) || is_imm(c, a) || !c->ld[b] || needs_code(value_type(c, a), c->conv[a])) break;
            if (c->role[b] == N_DOT && c->ty[b] == ty && !bits_of(c, b)) {
                if (k == PL_TEMP) { Spot s = {SP_TEMP, up, v, c->pl_off[b]}; return s; }
                if (!object || (c->dcl_var[v] & V_ESCAPES) || is_volatile(c, v)) break;
                member = true;
                off = c->pl_off[b];
            } else if (c->role[b] != N_ID || !object || !(c->dcl_var[v] & V_REG) || c->dcl_type[v] != ty) break;
        }
        d = v;
        n = up;
    }
    Spot s = {SP_ROW, n, d, off};
    return member && is_reference(c, d) ? self : s; // not if the struct is where a pointer points
}
// The frame offset of a spot that is not behind a pointer.
static uint spot_home(constant Ctx *c, Spot s) { return (s.kind == SP_TEMP ? temp_home(c, s.n, s.d) : var_home(c, s.n, s.d)) + s.disp; }
// The pieces of the struct at a spot, without regard to disp.
static uint spot_object(constant Ctx *c, Spot s) { return s.kind == SP_TEMP ? temp_object(c, s.n, s.d) : s.kind == SP_ROW && c->dcl_kind[s.d] == D_VAR ? var_object(c, s.n, s.d) : NONE; }

// Does nobody ask for the address of struct t, a call's result or an argument's copy? So it is for arguments of inlined calls and for f(x).y.
static bool is_direct(constant Ctx *c, uint t) {
    uint p = c->parent[t];
    if (c->role[t] == N_CALL) for (uint q = p; q != NONE; q = c->parent[q]) { if (c->role[q] == N_DOT) return true; if (c->role[q] != N_GROUP) break; }
    if (!is_argument(c, t) || (c->role[t] != N_CALL && !(c->calls[t] & CF_COPY))) return false;
    while (c->role[p] == N_ARG) p = c->parent[p];
    return c->site[c->hi[p]] != 0;
}
// Stores the arguments of inlined call t, whose slot is s, in the parameters.
static void emit_arguments(Out *o, uint t, uint s) {
    constant Ctx *c = o->c;
    uint p = c->hi[t], child = o->inst + 1 + c->seq_inst[p] - c->seq_inst[c->func_tok[o->f]], g = c->in_fn[child];
    Params q = params_begin(c, c->dcl_type[c->fn_dcl[g]] - TY_REC);
    for (uint k = 0; k < c->aux[t]; k++) {
        uint d = params_next(c, &q);
        if (d == NONE) return;
        uint row = c->in_var[child] + d - c->fn_dcl[g], own = c->iv_reg[row], a = argument(c, t, k), ty = c->dcl_type[d];
        if (!c->dcl_weight[d] || c->iv_frame[row] || c->iv_use[row] != row || c->it_home[row_of(o, a)]) continue;
        Arg v = arg_of(o, a, s + 1 + k, R10), to = {own >= XMM ? A_XMM : own ? A_REG : A_ADDR, own ? own & 31 : RBP, own ? 0 : c->iv_loc[row], ty, false, 0, 0, 0, own && c->iv_ext[row]};
        if (own || v.kind == A_XMM) { store_arg(o, to, v, is_scalar(ty) ? ty : TY_ULLONG); continue; }
        fetch(o, RAX, v);
        store(o, RAX, RBP, to.disp, TY_ULLONG);
    }
}

static void emit_call(Out *o, uint t, uint s) {
    constant Ctx *c = o->c;
    uint n = c->aux[t], fn = strip_groups(c, c->lc[t]), hidden = by_address(c, c->ty[t]);
    uint known = c->calls[t];
    bool inlined = c->site[c->hi[t]] != 0;
    if (!inlined) {
        if (hidden) { // where to put the result
            if (known & CF_RETURN) result_address(o, RCX);
            else if (known & CF_VAR) { uint at = 0, d = result_var(c, t, &at); mem(o, 1, 0x8d, RCX, RBP, c->iv_loc[o->var + d] + at); }
            else mem(o, 1, 0x8d, RCX, RBP, temp_offset(o, t));
        }
        uint arg = c->rc[t], first[4] = {NONE, NONE, NONE, NONE}; // the arguments that go into registers
        for (uint i = n; i-- > 0;) {
            uint k = i + hidden, a = i ? c->rc[arg] : arg;
            if (i) arg = c->lc[arg];
            if (k < 4) { first[k] = a; continue; }
            fetch(o, RAX, arg_of(o, a, s + 1 + i, R10));
            b4(o, 0x24848948); // mov [rsp + disp32], rax
            b4(o, 8 * k);
        }
        for (uint k = hidden; k < 4; k++) { // upwards, so that no xmm register is overwritten before it is read
            uint a = first[k], reg = k == 0 ? RCX : k == 1 ? RDX : k == 2 ? R8 : R9;
            if (a == NONE) break;
            uint ty = c->conv[a] != TY_NONE ? c->conv[a] : value_type(c, a);
            Arg v = arg_of(o, a, s + 1 + k - hidden, R10);
            if (is_float(ty)) {
                fetch_xmm(o, k, v, ty);
                if (!(known & CF_PLAIN)) xmm_to(o, reg, k); // variadic functions look in both kinds of register
            } else fetch(o, reg, v);
        }
        if (known & CF_SQRT) b4(o, 0xc0510ff2); // sqrtsd xmm0, xmm0
        else if (direct_call(c, fn)) {
            b1(o, 0xe8);
            b4(o, func_offset(c, c->use[fn]) - (o->at + o->n + 4));
        } else {
            get(o, RAX, s);
            b2(o, 0xd0ff); // call rax
        }
    }
    if (is_float(c->ty[t]) && !(c->fold[t] & (F_XMM | F_UNUSED)) && c->it_home[row_of(o, t)] < XMM) bn(o, RAX_FROM_XMM0, 5);
    if (!hidden && is_struct(c, c->ty[t])) { // a small struct came back in rax
        mem(o, 1, 0x89, RAX, RBP, temp_offset(o, t));
        mem(o, 1, 0x8d, RAX, RBP, temp_offset(o, t));
    }
    if (hidden && inlined && !(known & (CF_RETURN | CF_VAR)) && !is_direct(c, t)) mem(o, 1, 0x8d, RAX, RBP, temp_offset(o, t));
}

// Does reading operand a need register reg, which is a number as in Arg, plus XMM for xmm registers?
static bool needs_reg(Arg a, uint reg) {
    if (a.kind == A_IMM) return false;
    if (a.kind == A_XMM) return reg == XMM + a.reg;
    return a.reg == reg || (a.index && a.index - 1 == reg);
}
static void emit_node(Out *o, uint t) {
    constant Ctx *c = o->c;
    uint r = c->role[t], k = c->kind[t], ty = c->ty[t], conv = c->conv[t], flags = c->fold[t];
    if (flags & (F_GONE | F_JUMPS)) return;
    uint s = o->slot + c->sd[c->lo[t]], l = c->lc[t], x = c->rc[t];
    uint have = value_type(c, t);
    if (!needs_code(have, conv)) conv = TY_NONE;
    bool passed = is_struct(c, ty) && is_argument(c, t);
    uint home = c->it_home[row_of(o, t)], into = home ? home : s < 7 ? slot_reg[s] : RAX; // the register that the value ends in, or rax
    uint reg = conv == TY_NONE && !passed ? into : RAX; // where the value goes at once if possible
    bool in_xmm = home ? home >= XMM : (flags & F_XMM) != 0, in_xmm0 = false, in_reg = false, in_rax = true; // else the value is already in the slot
    uint xmm = home ? home - XMM : 2 + s - o->slot;
    if (is_imm(c, t)) { // already converted
        if (in_xmm) { load_imm(o, RAX, c->cval[t]); xmm_from(o, xmm, RAX); return; }
        load_imm(o, into, c->cval[t]);
        if (into == RAX) put(o, s, RAX);
        return;
    }
    if (r == N_CALL && c->site[c->hi[t]] && c->in_home[o->inst + 1 + c->seq_inst[c->hi[t]] - c->seq_inst[c->func_tok[o->f]]]) return; // every return has put it there
    bool copied = passed && (c->calls[t] & CF_COPY);
    uint from = is_struct(c, ty) && r != N_CALL ? split_object(c, o->inst, t) : NONE;
    if (from != NONE) { // no address is needed
        if (!copied) return;
        uint to = temp_object(c, o->inst, t);
        if (to != NONE && c->iv_mem[to]) to = NONE;
        if (to == NONE) mem(o, 1, 0x8d, R11, RBP, temp_offset(o, t));
        copy_pieces(o, ty, to, R11, from, 0);
        if (to == NONE && !is_direct(c, t)) { mem(o, 1, 0x8d, RAX, RBP, temp_offset(o, t)); put(o, s, RAX); }
        return;
    }
    if (in_xmm && conv == TY_NONE) reg = XMM + xmm;
    switch (r) {
        case N_STR: mem(o, 1, 0x8d, RAX, RIP, c->link[L_STRS] + c->str_off[t] - c->link[L_CODE]); break;
        case N_LITERAL: {
            uint at = temp_offset(o, t);
            if (c->ld[t]) load(o, RAX, RBP, at, ty);
            else mem(o, 1, 0x8d, RAX, RBP, at);
            break;
        }
        case N_ID:
            if (direct_call(c, t)) return;
            if (!c->pl_kind[t]) { emit_name(o, t); break; }
            // fall through
        case N_DEREF: case N_DOT: case N_ARROW: case N_INDEX: {
            uint bits = bits_of(c, t);
            Arg a;
            if (c->pl_kind[t]) a = place_arg(o, t, s, R10); else a = element_arg(o, t, s, R10, RCX);
            if (a.kind == A_REG && c->pl_kind[t]) { fetch(o, reg, a); in_reg = true; break; } // a variable in a register
            if (a.kind == A_XMM) { if (reg >= XMM) fetch_xmm(o, reg - XMM, a, ty); else fetch(o, reg, a); in_reg = true; break; }
            if (c->ld[t] && bits) { load_part(o, a.reg, a.disp, ty, bits); break; }
            if (c->ld[t] && reg >= XMM) { b1(o, prefix(ty == TY_FLOAT)); mem_arg(o, 0, 0x0f10, reg - XMM, a); }
            else if (c->ld[t]) load_at(o, reg, a.reg, index_of(a), a.scale, a.disp, ty, false);
            else if (!a.index && !a.disp && a.reg == reg) {}
            else mem_arg(o, 1, 0x8d, reg, a);
            in_reg = true;
            break;
        }
        case N_NEG:
            fetch(o, RAX, arg_of(o, x, s, R10));
            if (is_float(ty)) { if (ty == TY_FLOAT) bn(o, 0x1ff8ba0fUL, 4); else bn(o, 0x3ff8ba0f48UL, 5); break; } // btc: flip the sign
            rr(o, is_wide(ty), 0xf7, 3, RAX); cut(o, RAX, ty); break;
        case N_NOT: fetch(o, RAX, arg_of(o, x, s, R10)); rr(o, is_wide(ty), 0xf7, 2, RAX); cut(o, RAX, ty); break;
        case N_LNOT:
            fetch(o, RAX, arg_of(o, x, s, R10));
            test_rax(o, value_type(c, x));
            b3(o, 0xc0940f); // sete al
            b3(o, 0xc0b60f);
            break;
        case N_PREINC: case N_PREDEC: case N_POSTINC: case N_POSTDEC: {
            uint of = x == NONE ? l : x, step = step_of(c, ty), bits = bits_of(c, of);
            bool post = r == N_POSTINC || r == N_POSTDEC;
            if (r == N_PREDEC || r == N_POSTDEC) step = -step;
            Arg p = object_arg(o, of, s, R8);
            if (p.kind == A_REG && basic_size_of(ty) >= 4) { // count in the register itself
                Arg by = {A_IMM, 0, 0, TY_LLONG, false, (ulong)(long)(int)step};
                if (post && !(flags & F_UNUSED)) { uint to = s < 7 ? slot_reg[s] : RAX; fetch(o, to, p); if (to == RAX) put(o, s, RAX); }
                alu(o, X_ADD, is_wide(ty) || p.ext, p.reg, by);
                if (post) in_rax = false; else if (!(flags & F_UNUSED)) fetch(o, RAX, p);
                break;
            }
            if (post && !(flags & F_UNUSED) && p.kind == A_ADDR && p.reg == slot_reg[min(s, 6u)]) { rr(o, 1, 0x8b, R8, p.reg); p.reg = R8; }
            load_place(o, p, ty, bits);
            if (post && !(flags & F_UNUSED)) put(o, s, RAX);
            if (is_float(ty)) {
                Arg a = {A_REG, RAX, 0, ty, false, 0}, one = {A_REG, RCX, 0, ty, false, 0};
                load_imm(o, RCX, ty == TY_FLOAT ? 0x3f800000 : 0x3ff0000000000000UL); // 1.0
                binary(o, r == N_PREINC || r == N_POSTINC ? '+' : '-', ty, RAX, a, one);
            } else {
                Arg by = {A_IMM, 0, 0, TY_LLONG, false, (ulong)(long)(int)step};
                alu(o, X_ADD, 1, RAX, by);
                convert_rax(o, TY_LLONG, ty);
            }
            store_place(o, p, ty, bits);
            if (post) in_rax = false;
            break;
        }
        case N_BINARY: case N_OPASSIGN: {
            bool assigns = r == N_OPASSIGN, direct = false; // direct: works on a variable's own register
            uint op = assigns ? base_operator(k) : k, a_ty = value_type(c, l), b_ty = value_type(c, x);
            uint bits = assigns ? bits_of(c, l) : 0, left = field_type(ty, bits), as = c->conv[l] != TY_NONE ? c->conv[l] : a_ty, divide = 0;
            Arg p, a, b;
            if (c->fold[x] & F_ELEM) { b = element_arg(o, strip_groups(c, x), s + 1, R11, R9); b.kind = A_MEM; } else b = arg_of(o, x, s + 1, R11);
            if (assigns) {
                as = IS_PTR(ty) ? ty : op == T_SHL || op == T_SHR ? promote(left) : common_type(left, b_ty);
                p = object_arg(o, l, s, R8);
                a = p;
                if (p.kind == A_ADDR) a.kind = A_MEM;
                if (bits || spare_bits(ty) || needs_code(ty, as)) {
                    load_place(o, p, ty, bits);
                    convert_rax(o, ty, as);
                    a.kind = A_REG;
                    a.reg = RAX;
                } else a.type = ty;
                a.wide = false;
                reg = is_float(as) ? XMM : RAX;
                direct = p.kind != A_ADDR && !needs_code(ty, as) && !needs_code(as, ty) && basic_size_of(ty) >= 4 && (is_float(as) || (op != '/' && op != '%'));
                if (direct) reg = p.kind == A_XMM ? XMM + p.reg : p.reg;
            } else if (c->fold[l] & F_ELEM) { a = element_arg(o, strip_groups(c, l), s, R10, R8); a.kind = A_MEM; } else a = arg_of(o, l, s, R10);
            if (IS_PTR(ty)) {
                if (!assigns && IS_PTR(b_ty)) { Arg other = a; a = b; b = other; reg = RAX; } // number + pointer
                b = scaled(o, b, size_of(c, ty - PTR));
                as = ty;
            } else if (!assigns && IS_PTR(a_ty) && IS_PTR(b_ty) && k == '-') divide = size_of(c, a_ty - PTR);
            if (!assigns && (spare_bits(ty) || divide > 1)) reg = RAX;
            if (flags & F_FLAGS) { compare(o, op, as, a, b); return; }
            if (!assigns && needs_reg(b, reg)) reg = reg >= XMM ? XMM : RAX; // it would be overwritten too early
            if (direct && p.ext && (op == '+' || op == '-') && b.kind == A_IMM && !is_unsigned(as)) { // overflow is undefined
                b.v = (ulong)(long)(int)b.v;
                alu(o, op == '+' ? X_ADD : X_SUB, 1, reg, b);
            } else {
                binary(o, op, as, reg, a, b);
                if (direct && p.ext) extend(o, reg, reg);
            }
            if (divide > 1) divide_exactly(o, divide);
            if (!assigns && reg == XMM) { in_xmm0 = true; break; }
            if (!assigns) { cut(o, reg, ty); in_reg = true; break; }
            if (direct) { if (!(flags & F_UNUSED)) fetch(o, RAX, p); break; }
            if (reg == XMM && (flags & F_UNUSED) && !needs_code(as, ty)) {
                Arg v = {A_XMM, 0, 0, as, false, 0};
                store_arg(o, p, v, ty);
                break;
            }
            if (reg == XMM) xmm_to(o, RAX, 0);
            cut(o, RAX, as);
            convert_rax(o, as, ty);
            store_place(o, p, ty, bits);
            break;
        }
        case N_ASSIGN: {
            if (c->it_home[row_of(o, x)]) return; // already there, and nobody needs the value
            Arg v = arg_of(o, x, s + 1, R10), to = object_arg(o, l, s, R8);
            uint bits = bits_of(c, l);
            if (is_struct(c, ty)) { // the value is the left side's address
                uint target = split_object(c, o->inst, l), source = split_object(c, o->inst, x);
                if (c->calls[strip_groups(c, x)] & CF_VAR) { // already there
                    if (!(flags & F_UNUSED)) fetch(o, RAX, to);
                    break;
                }
                if (target != NONE || source != NONE) {
                    if (source == NONE) fetch(o, R10, v);
                    if (target == NONE) fetch(o, R11, to);
                    copy_pieces(o, ty, target, R11, source, R10);
                } else {
                    fetch(o, RAX, v);
                    fetch(o, RCX, to);
                    copy(o, size_of(c, ty));
                }
                if (!(flags & F_UNUSED)) { to = object_arg(o, l, s, R8); fetch(o, RAX, to); }
                break;
            }
            if (bits || spare_bits(ty) || !(flags & F_UNUSED)) { fetch(o, RAX, v); store_place(o, to, ty, bits); }
            else store_arg(o, to, v, ty);
            break;
        }
        case N_CALL:
            if ((c->calls[t] & CF_SQRT) && reg >= XMM) {
                Arg v = arg_of(o, c->rc[t], s + 1, R10);
                if (v.kind != A_XMM && v.kind != A_MEM) { fetch_xmm(o, 0, v, TY_DOUBLE); v.kind = A_XMM; v.reg = 0; }
                b1(o, 0xf2);
                if (v.kind == A_MEM) mem_arg(o, 0, 0x0f51, reg - XMM, v); else rr(o, 0, 0x0f51, reg - XMM, v.reg);
                in_reg = true;
                break;
            }
            emit_call(o, t, s);
            in_xmm0 = in_xmm && is_float(ty);
            if (by_address(c, ty) && ((c->calls[t] & (CF_RETURN | CF_VAR)) || is_direct(c, t))) return; // nobody asks for the address
            break;
        case N_LAND: case N_LOR: // a short circuit arrives here with 0 or 1
            get(o, RAX, s);
            test_rax(o, value_type(c, x));
            b3(o, 0xc0950f);
            b3(o, 0xc0b60f);
            break;
        case N_COLON: case N_ARG: return;
        case N_CAST: case N_PLUS: case N_ADDR:
            if (c->fold[x] & (F_GONE | F_XMM | F_KEEP)) {
                Arg v = arg_of(o, x, s, R10);
                if (reg >= XMM) fetch_xmm(o, reg - XMM, v, ty); else fetch(o, reg, v);
                in_reg = true;
                break;
            }
            // fall through
        default: in_rax = false; // the operand's value is already in the slot
    }
    if (flags & F_UNUSED) return;
    if (in_reg && reg != RAX) return;
    if (passed) {
        if (!in_rax) get(o, RAX, s);
        in_rax = true;
        if (!by_address(c, ty)) load(o, RAX, RAX, 0, unsigned_of_size(size_of(c, ty)));
        else if (c->calls[t] & CF_COPY) {
            uint at = temp_offset(o, t), to = temp_object(c, o->inst, t);
            if (to != NONE && !c->iv_mem[to]) { rr(o, 1, 0x8b, R10, RAX); copy_pieces(o, ty, to, 0, NONE, R10); return; }
            mem(o, 1, 0x8d, RCX, RBP, at);
            copy(o, size_of(c, ty));
            if (is_direct(c, t)) return;
            mem(o, 1, 0x8d, RAX, RBP, at);
        }
    }
    if (!in_rax && conv == TY_NONE && !in_xmm && !home) return;
    if (!in_rax && conv == TY_NONE && !in_xmm && s < 7) { rr(o, 1, 0x8b, home, slot_reg[s]); return; }
    if (!in_rax) get(o, RAX, s);
    if (conv != TY_NONE && into != RAX && !in_xmm0 && is_int(have) && !is_bitint(have) && (IS_PTR(conv) || (is_int(conv) && !is_bitint(conv) && basic_size(conv) == 8))) {
        rr(o, !is_unsigned(have), is_unsigned(have) ? 0x8b : 0x63, into, RAX); // extends 32 bits
        return;
    }
    if (in_xmm0 && conv != TY_NONE) { bn(o, RAX_FROM_XMM0, 5); in_xmm0 = false; }
    if (conv != TY_NONE) in_xmm0 = convert(o, have, conv);
    if (!in_xmm) {
        if (in_xmm0) bn(o, RAX_FROM_XMM0, 5);
        if (home) rr(o, 1, 0x8b, home, RAX); else put(o, s, RAX);
    } else if (in_xmm0) xmm_copy(o, xmm, 0);
    else xmm_from(o, xmm, RAX);
}

// ---- Statement tokens and short-circuit operators -----------------------------

inline bool returns_zero(constant Ctx *c, uint f) { return c->fn_dcl[f] == c->link[L_MAIN]; }

// Saves or restores the registers that function f uses: slots from the first on, variables from the last on.
static void preserve(Out *o, uint f, bool restore) {
    constant Ctx *c = o->c;
    uint slots = min(c->hs_slots[f], 7u), spills = c->hs_slots[f] - slots, below = SAVED + c->hs_frame[f] + 8 * spills;
    for (uint i = 0; i < 7; i++) if (i < slots || i >= 7 - c->fn_gprs[f]) mem(o, 1, restore ? 0x8b : 0x89, slot_reg[i], RBP, -8 * (i + 1));
    for (uint i = 0; i < c->fn_xmms[f]; i++) mem(o, 0, restore ? 0x0f10 : 0x0f11, 6 + i, RBP, -(below + 16 * (i + 1))); // movups
}
inline bool is_variadic(constant Ctx *c, uint type) { uint e = c->match[type]; return c->kind[e - 1] == T_ELLIPSIS; }

static void prologue(Out *o) {
    constant Ctx *c = o->c;
    uint f = o->f;
    uint spills = c->hs_slots[f] > 7 ? c->hs_slots[f] - 7 : 0;
    uint size = SAVED + c->hs_frame[f] + 8 * spills + 16 * c->fn_xmms[f] + 8 * max(c->hs_args[f], 4u);
    size = (size + 15) & ~15u;
    b1(o, 0x55);       // push rbp
    b3(o, 0xe58948);   // mov rbp, rsp
    if (size >= 4096) { // touch every page in order
        b1(o, 0xb8); b4(o, size / 4096);        // mov eax, pages
        b3(o, 0xec8148); b4(o, 4096);           // sub rsp, 4096
        b4(o, 0x24048548);                      // test [rsp], rax
        b2(o, 0xc8ff);                          // dec eax
        b2(o, 0xf175);                          // jnz back to the sub
        size %= 4096;
    }
    b3(o, 0xec8148); b4(o, size); // sub rsp, size
    preserve(o, f, false);
    // Parameters go where they live. Those of variadic functions are all in memory as well, for va_arg.
    uint type = c->dcl_type[c->fn_dcl[f]] - TY_REC, k = by_address(c, c->ty_child[type]);
    if (k) mem(o, 1, 0x89, RCX, RBP, 16);
    Params q = params_begin(c, type);
    for (;; k++) {
        uint p = params_next(c, &q), from = k == 0 ? RCX : k == 1 ? RDX : k == 2 ? R8 : R9, home = 16 + 8 * k;
        if (p == NONE && (!q.variadic || k >= 4)) break;
        uint ty = p == NONE ? TY_LLONG : c->dcl_type[p], own = p == NONE ? 0 : c->iv_reg[o->var + p];
        if (own >= XMM) {
            if (k < 4) xmm_copy(o, own - XMM, k);
            else { b1(o, prefix(ty == TY_FLOAT)); mem(o, 0, 0x0f10, own - XMM, RBP, home); }
        } else if (own) {
            if (!is_scalar(ty)) ty = TY_ULLONG; // the address of a struct
            uint size = basic_size_of(ty), u = is_unsigned(ty); // callers need not extend small integers
            if (c->iv_ext[o->var + p]) { if (k >= 4) mem(o, 1, 0x63, own, RBP, home); else extend(o, own, from); }
            else if (k >= 4) load(o, own, RBP, home, ty);
            else rr(o, size == 8, size == 1 ? (u ? 0x0fb6 : 0x0fbe) : size == 2 ? (u ? 0x0fb7 : 0x0fbf) : 0x8b, own, from);
        }
        if (k >= 4 || (own && !is_variadic(c, type))) continue;
        if (p != NONE && is_float(ty)) { b1(o, 0x66); mem(o, 0, 0x0fd6, k, RBP, home); } // movq [home], xmmK
        else mem(o, 1, 0x89, from, RBP, home);
    }
}
static void epilogue(Out *o) {
    uint f = o->f;
    if (returns_zero(o->c, f)) b2(o, 0xc031); // main returns 0 by default
    preserve(o, f, true);
    b2(o, 0xc3c9); // leave; ret
}

// Where control goes if condition t, an operand of something with F_JUMPS, turns out true (or false).
static uint condition_exit(Out *o, uint t, bool truth) {
    constant Ctx *c = o->c;
    for (;;) {
        uint p = c->parent[t], r = p == NONE ? N_NONE : c->role[p];
        if (p == NONE) break;
        if (r == N_COND) return truth ? after_self(o, p) : after_self(o, c->rc[p]);
        if (c->lc[p] == t && ((r == N_LAND && truth) || (r == N_LOR && !truth))) return after_self(o, p); // on to the right side
        if (r == N_LNOT) truth = !truth;
        t = p;
    }
    uint end = c->hi[t] + 1;
    if (c->kind[end] == ';') return truth ? label(o, c->match[c->enc[end]] + 1) : stmt_after(o, c->enc[end] - 1);
    uint s = c->match[end] - 1;
    if (c->kind[s] == K_WHILE && c->aux[s] != NONE) return truth ? label(o, c->aux[s]) : after_self(o, end);
    if (truth) return label(o, end + 1);
    return c->kind[s] == K_IF && c->aux[s] != NONE ? after_self(o, c->aux[s]) : stmt_after(o, s);
}
// Is condition t a number other than 0?
inline bool always_true(constant Ctx *c, uint t) { uint ty = value_type(c, t); return is_imm(c, t) && !is_float(ty) && (is_wide(ty) ? c->cval[t] != 0 : (uint)c->cval[t] != 0); }
// Jumps if the value of condition t, whose slot is s, is zero (or not).
static void branch(Out *o, uint t, uint s, bool if_true, uint target) {
    constant Ctx *c = o->c;
    for (;;) { // the parts before the last one have already jumped
        uint b = strip_groups(c, t);
        if (!(c->fold[b] & F_JUMPS)) break;
        if (c->role[b] == N_LNOT) if_true = !if_true;
        t = c->rc[b];
    }
    uint cc = CC_NZ;
    bool known = is_imm(c, t) && !is_float(value_type(c, t));
    if (known) {}
    else if (c->fold[t] & F_FLAGS) {
        uint b = strip_groups(c, t), l = c->lc[b];
        cc = condition(c->kind[b], c->conv[l] != TY_NONE ? c->conv[l] : value_type(c, l));
    } else {
        Arg a = arg_of(o, t, s, R10);
        uint ty = value_type(c, t);
        if (a.kind == A_REG && !is_float(ty)) rr(o, is_wide(ty), 0x85, a.reg, a.reg);
        else { fetch(o, RAX, a); test_rax(o, ty); }
    }
    uint next = c->hi[t] + 1;
    if ((c->role[next] == N_LAND || c->role[next] == N_LOR) && !(c->fold[next] & F_JUMPS)) { // the value if the other side is skipped; mov keeps the flags
        load_imm(o, s < 7 ? slot_reg[s] : RAX, if_true);
        if (s >= 7) put(o, s, RAX);
    }
    if (!known) jump_if(o, if_true ? cc : cc ^ 1, target);
    else if (always_true(c, t) == if_true) jump(o, target);
}

inline uint object_offset(Out *o, uint own) { return own & SYM_STR ? temp_offset(o, own & ~SYM_STR) : o->c->iv_loc[o->var + own]; }

// Stores the value of an initialising expression in its object.
static void emit_init(Out *o, uint root) {
    constant Ctx *c = o->c;
    uint ty = c->ini_ty[root], at = object_offset(o, c->ini_own[root]) + c->ini_off[root];
    if ((c->calls[strip_groups(c, root)] & CF_VAR) || c->it_home[row_of(o, root)]) return; // already there
    Arg v = arg_of(o, root, o->slot + c->sd[c->lo[root]], R10), to = {A_ADDR, RBP, at, ty, false, 0};
    uint own = c->ini_own[root], row = own & SYM_STR ? NONE : c->iv_obj[o->var + own], piece = row == NONE || !is_scalar(ty) ? NONE : piece_at(c, c->dcl_type[own], c->ini_off[root]);
    if (row != NONE && c->iv_mem[row]) row = NONE;
    if (piece != NONE && row != NONE) to = row_arg(o, row + piece);
    else if (!(own & SYM_STR) && is_scalar(c->dcl_type[own])) to = var_arg(o, own);
    to.type = ty;
    if (is_scalar(ty) && !c->ini_bits[root]) { store_arg(o, to, v, ty); return; }
    uint from = is_scalar(ty) ? NONE : split_object(c, o->inst, root);
    if (c->ini_off[root] || (row != NONE && !pieces(c, ty))) row = NONE;
    if (from != NONE || (row != NONE && !is_scalar(ty))) {
        if (from == NONE) fetch(o, R10, v);
        if (row == NONE) mem(o, 1, 0x8d, R11, RBP, at);
        copy_pieces(o, ty, row, R11, from, R10);
        return;
    }
    fetch(o, RAX, v);
    if (is_scalar(ty)) { store_part(o, RBP, at, ty, c->ini_bits[root]); return; }
    uint n = size_of(c, ty);
    if (rec_kind(c, ty) == R_ARRAY) n = min(n, size_of(c, c->ty[strip_groups(c, root)]));
    mem(o, 1, 0x8d, RCX, RBP, at);
    copy(o, n);
}

static void emit_self(Out *o, uint t) {
    constant Ctx *c = o->c;
    if (c->kind[t] == '{' && c->bk[t] == B_INIT && c->kind[t - 1] == ')') { // compound literal
        uint n = c->match[t - 1];
        clear(o, temp_offset(o, n), size_of(c, c->ty[n]));
        return;
    }
    uint value = c->eroot[t];
    if (value != NONE && c->kind[t] != '=' && c->ini_ty[value] != NONE) {
        if (!c->nocode[value]) emit_init(o, value);
        return;
    }
    uint k = c->kind[t], r = c->role[t];
    if ((r == N_LAND || r == N_LOR || r == N_COND) && is_imm(c, t)) return;
    if ((r == N_LAND || r == N_LOR) && (c->fold[t] & F_JUMPS)) { branch(o, c->lc[t], o->slot + c->sd[c->lo[t]], r == N_LOR, condition_exit(o, t, r == N_LOR)); return; }
    if (r == N_LAND || r == N_LOR) { branch(o, c->lc[t], o->slot + c->sd[c->lo[t]], r == N_LOR, node_exit(o, t)); return; }
    if (r == N_COND) { branch(o, c->lc[t], o->slot + c->sd[c->lo[t]], false, after_self(o, c->rc[t])); return; }
    if (r == N_COLON) { jump(o, node_exit(o, c->parent[t])); return; }
    if (r != N_SEP) return;
    uint root = c->eroot[t], before = root == NONE || k == '=' ? NONE : c->lo[root] - 1;
    uint type = root == NONE || k == '=' ? TY_NONE : value_type(c, root);
    if (k == ')') { // of a control statement
        uint s = c->match[t] - 1;
        if (c->kind[s] == K_IF) branch(o, root, o->slot, false, c->aux[s] == NONE ? stmt_after(o, s) : after_self(o, c->aux[s]));
        else if (c->kind[s] == K_WHILE) {
            branch(o, root, o->slot, true, label(o, c->aux[s] == NONE ? t + 1 : c->aux[s]));
        } else if (c->kind[s] == K_SWITCH) { // compare with each case in turn
            uint ty = promote(type), other = stmt_after(o, s);
            fetch(o, RAX, arg_of(o, root, o->slot, R10));
            for (uint l = c->aux2[s]; l != NONE; l = c->aux2[l]) {
                uint colon = c->up[l];
                if (c->kind[l] == K_DEFAULT) { other = after_self(o, colon); continue; }
                load_imm(o, RCX, wrap(c->cval[c->eroot[colon]], ty));
                rr(o, is_wide(ty), 0x39, RCX, RAX);
                jump_if(o, CC_Z, after_self(o, colon));
            }
            jump(o, other);
        }
        return;
    }
    if (k == '=') {
        if (root == NONE) return;
        // Here eroot is the declaration. Clear objects that are filled piece by piece.
        uint ty = c->dcl_type[root];
        uint row = c->iv_obj[o->var + root];
        if (c->kind[t + 1] == '{' && row != NONE && !c->iv_mem[row]) {
            Arg zero = {A_IMM, 0, 0, TY_ULLONG, false, 0};
            for (uint k = 0, n = pieces(c, ty); k < n; k++) { uint d = piece_member(c, ty, k); if (c->dcl_kind[d] == D_MEMBER) store_arg(o, row_arg(o, row + k), zero, c->dcl_type[d]); }
        } else if (c->kind[t + 1] == '{' || rec_kind(c, ty) == R_ARRAY) clear(o, c->iv_loc[o->var + root], size_of(c, ty));
        return;
    }
    if (k == ';' || k == ',') {
        uint e = c->enc[t];
        if (k == ';' && e != NONE && c->kind[e] == '(') {
            uint s = e - 1;
            if (c->aux2[s] == t) { // after the condition of a for
                uint body = label(o, c->match[e] + 1);
                if (root != NONE) branch(o, root, o->slot, true, body); else jump(o, body);
                return;
            }
        }
        uint end = c->match[c->func_tok[o->f]], exit = label(o, end) + (returns_zero(c, o->f) ? 2 : 0);
        bool last = t + 1 == end && !returns_zero(c, o->f); // the exit follows at once
        for (uint s = c->end_in[t]; s != NONE && c->st_end[s] == t; s = c->up[s]) if (tests_first(c, s)) last = false; // but here the loop's test does
        if (c->kind[t - 1] == K_RETURN) { if (!last) jump(o, exit); return; }
        if (root == NONE) return;
        if (c->kind[before] == K_RETURN) {
            if (c->calls[strip_groups(c, root)] & CF_RETURN) { if (o->root) mem(o, 1, 0x8b, RAX, RBP, 16); if (!last) jump(o, exit); return; }
            uint b = strip_groups(c, root);
            if (!o->root && !c->in_hidden[o->inst] && c->role[b] == N_ID && c->use[b] == c->fn_named[o->f]) { if (!last) jump(o, exit); return; } // already there
            Arg v = arg_of(o, root, o->slot, R10);
            uint as = c->conv[root] != TY_NONE ? c->conv[root] : type;
            uint home = c->in_home[o->inst];
            if (home) { // the register in which the caller wants it
                if (!c->it_home[row_of(o, root)]) { if (home >= XMM) fetch_xmm(o, home - XMM, v, as); else fetch(o, home, v); }
                if (!last) jump(o, exit);
                return;
            }
            uint to = c->in_obj[o->inst], from = split_object(c, o->inst, root);
            if (to != NONE && c->iv_mem[to]) to = NONE;
            if (by_address(c, type) && (to != NONE || from != NONE)) {
                if (from == NONE) fetch(o, R10, v);
                if (to == NONE) result_address(o, R11);
                copy_pieces(o, type, to, R11, from, R10);
                if (o->root) mem(o, 1, 0x8b, RAX, RBP, 16);
                if (!last) jump(o, exit);
                return;
            }
            if (is_float(as)) fetch_xmm(o, 0, v, as); else fetch(o, RAX, v);
            if (is_struct(c, type)) {
                uint n = size_of(c, type);
                if (by_address(c, type)) {
                    result_address(o, RCX);
                    copy(o, n);
                    if (o->root) mem(o, 1, 0x8b, RAX, RBP, 16);
                } else load(o, RAX, RAX, 0, unsigned_of_size(n));
            }
            if (!last) jump(o, exit);
        }
        return;
    }
    switch (k) {
        case '{': if (c->bk[t] == B_FUNC && o->root) prologue(o); break;
        case '}': if (c->bk[c->match[t]] == B_FUNC && o->root) epilogue(o); break;
        case K_ELSE: jump(o, stmt_after(o, c->aux[t])); break;
        case K_GOTO: jump(o, after_self(o, c->aux[t])); break;
        case K_BREAK: jump(o, stmt_after(o, c->aux[t])); break;
        case K_CONTINUE: {
            uint s = c->aux[t];
            jump(o, label(o, c->kind[s] == K_FOR ? c->aux2[s] + 1 : c->kind[s] == K_DO ? c->aux[s] : s + 1));
        }
    }
}

// ---- Passes ------------------------------------------------------------------

// Only what main can reach gets code and data. Calls deeper than the last round are rare enough to keep everything then.
#define LIVE_ROUNDS 64 // must match src/compile.rs
inline bool is_live(constant Ctx *c, uint d) { return c->dcl_live[d] != NONE || c->link[L_LIVE] == LIVE_ROUNDS; }

static uint function_of(constant Ctx *c, uint t) { // its DCL row, if t is in a function's body
    uint f = c->fn[t] + (c->bk[t] == B_FUNC);
    return f && t <= c->match[c->func_tok[f - 1]] ? c->fn_dcl[f - 1] : NONE;
}
static bool in_function(constant Ctx *c, uint t) { uint d = function_of(c, t); return d != NONE && is_live(c, d); }

// The function that token t is in, or the variable outside functions that it helps to initialise.
static uint owner_of(constant Ctx *c, uint t) {
    uint d = function_of(c, t);
    if (d != NONE) return d;
    while (c->enc[t] != NONE) t = c->enc[t];
    while (t && c->kind[t] != ';' && !(c->kind[t] == '=' && c->role[t] == N_SEP)) t = (is_close(c->kind[t]) ? c->match[t] : t) - 1;
    return c->kind[t] == '=' && c->role[t] == N_SEP ? c->eroot[t] : NONE;
}

PASS(live_clear, S_DCL) { c->dcl_live[i] = i == c->link[L_MAIN] ? 0 : NONE; }
PASS(ref_flag, S_TOK) {
    uint d = c->role[i] == N_ID ? c->use[i] : NONE, flag = 0;
    if (d != NONE && c->dcl_def[d] != NONE) flag = c->dcl_kind[d] == D_FUNC || has_storage(c, d);
    c->t1[i] = flag;
    c->t2[i] = i;
}
PASS(ref_ends, S_REF) {
    uint t = c->ref_tok[i];
    c->ref_from[i] = owner_of(c, t);
    c->ref_to[i] = c->dcl_def[c->use[t]];
}
// A round looks only at what earlier rounds reached, so the result does not depend on the order of the rows.
PASS(live, S_REF) {
    uint from = c->ref_from[i], to = c->ref_to[i];
    if (c->link[L_LIVE] + 1 < arg || from == NONE || !(c->dcl_live[from] < arg) || c->dcl_live[to] != NONE) return;
    c->dcl_live[to] = arg;
    c->link[L_LIVE] = arg;
}

PASS(quiet_clear, S_TOK) { c->t0[i] = 0; }
inline bool is_atom_node(constant Ctx *c, uint t) { return is_atom(c->role[t]) && c->role[t] != N_GROUP; }
// Is i an operator whose value is known, and not itself part of one? Then only the value is loaded.
inline bool is_known(constant Ctx *c, uint i) {
    return c->role[i] > N_SEP && !is_atom_node(c, i) && is_imm(c, i) && (c->parent[i] == NONE || !is_imm(c, c->parent[i]));
}
// Marks ranges that are read by the compiler but produce no code.
PASS(quiet_ranges, S_TOK) {
    uint k = c->kind[i], from = NONE, to = 0;
    if (is_known(c, i)) {
        atomic_inc(ATOMIC(c->t0[c->lo[i]]));
        atomic_dec(ATOMIC(c->t0[i]));
        atomic_inc(ATOMIC(c->t0[i + 1]));
        atomic_dec(ATOMIC(c->t0[c->hi[i] + 1]));
        return;
    }
    if (c->role[i] == N_SIZEOF) { from = i + 1; to = c->hi[i]; }
    else if (k == '[' && (c->isdecl[i] || c->role[i] == N_SEP)) { from = i; to = c->match[i]; }
    else if (k == '(' && (c->pk[i] == P_TYPE || c->pk[i] == P_PARAMS)) { from = i + (c->role[i] != N_NONE); to = c->match[i]; } // a cast's node is its '('
    else if (k == '{' && (c->bk[i] == B_STRUCT || c->bk[i] == B_ENUM)) { from = i; to = c->match[i]; }
    else if (k == K_STATIC_ASSERT || k == K_ALIGNAS || k == K_TYPEOF || k == K_TYPEOF_UNQUAL || k == K_BITINT) { from = i; to = c->match[i + 1]; }
    else if (k == K_CASE) { from = i; to = c->up[i]; }
    else if (c->role[i] == N_GROUP && c->pk[i] == P_GENERIC) { // all but the chosen expression
        from = i + 1;
        to = c->lo[c->rc[i]] - 1;
        atomic_inc(ATOMIC(c->t0[c->hi[c->rc[i]] + 1]));
        atomic_dec(ATOMIC(c->t0[c->match[i] + 1]));
    }
    if (from == NONE) return;
    atomic_inc(ATOMIC(c->t0[from]));
    atomic_dec(ATOMIC(c->t0[to + 1]));
}

PASS(quiet, S_TOK) { c->nocode[i] = c->nocode[i] + c->t0[i] != 0 || !in_function(c, i); }

// Initialisers of static variables are data, not code.
PASS(quiet_static, S_DCL) {
    uint t = c->dcl_end[i], e = t;
    if (c->dcl_kind[i] != D_VAR || c->kind[t] != '=' || !has_storage(c, i) || c->enc[c->dcl_tok[i]] == NONE) return;
    for (;; e++) {
        uint k = c->kind[e];
        if (k == ',' || k == ';') break;
        if (is_open(k)) e = c->match[e];
    }
    atomic_inc(ATOMIC(c->t0[t]));
    atomic_dec(ATOMIC(c->t0[e]));
}

// Net change of the slot stack at each token. A quiet token can still end a
// node that is not quiet, such as `sizeof x`.
PASS(slot_delta, S_TOK) {
    uint r = c->role[i];
    int d = 0;
    if (c->nocode[i]) r = N_NONE;
    if ((r == N_LAND || r == N_LOR || r == N_COND || r == N_COLON || r == N_COMMA) && !is_known(c, i)) d--;
    if (!c->nocode[i] && (r == N_SEP || c->kind[i] == '}') && c->eroot[i] != NONE && c->kind[i] != '=' && !c->nocode[c->eroot[i]]) d--;
    for (uint n = innermost(c, i); n != NONE && c->hi[n] == i; n = c->parent[n]) {
        uint q = c->role[n];
        if (c->nocode[n]) continue;
        if (is_atom_node(c, n) || is_known(c, n)) d++;
        else if (q == N_SIZEOF) d++; // its operand is quiet
        else if (q == N_INDEX || q == N_BINARY || q == N_ASSIGN || q == N_OPASSIGN) d--;
        else if (q == N_CALL) d -= c->aux[n];
    }
    c->t1[i] = d;
}

// ---- What happens to local variables, and calls ------------------------------

PASS(var_clear, S_DCL) { c->dcl_var[i] = c->dcl_weight[i] = c->dcl_fun[i] = 0; }
// Counts the loops around each token.
PASS(loop_clear, S_TOK) { c->t0[i] = 0; }
PASS(loop_marks, S_TOK) {
    uint k = c->kind[i];
    if (c->nocode[i] || (k != K_FOR && k != K_DO && !(k == K_WHILE && tests_first(c, i)))) return;
    atomic_inc(ATOMIC(c->t0[i]));
    atomic_dec(ATOMIC(c->t0[c->st_end[i] + 1]));
}
PASS(var_uses, S_TOK) {
    if (c->nocode[i] || c->role[i] != N_ID || c->kind[i] == K_VA) return;
    uint d = c->use[i], t = i, p = c->parent[t], flag = 0;
    if (c->dcl_kind[d] != D_VAR && c->dcl_kind[d] != D_PARAM) return;
    atomic_add(ATOMIC(c->dcl_weight[d]), 1u << 3 * min(c->nest[i], 4u));
    atomic_max(ATOMIC(c->dcl_fun[d]), c->fn[i]);
    uint outer = i;
    while (c->parent[outer] != NONE && c->role[c->parent[outer]] == N_GROUP) outer = c->parent[outer];
    if (c->dcl_type[d] == TY_INT && c->conv[outer] != TY_NONE && !is_float(c->conv[outer]) && is_wide(c->conv[outer])) flag = V_INDEX;
    // Up to the largest part of an expression that is still within the variable.
    while (p != NONE && (c->role[p] == N_GROUP || c->role[p] == N_DOT || (c->role[p] == N_INDEX && c->lc[p] == t && rec_kind(c, c->ty[t]) == R_ARRAY))) { t = p; p = c->parent[t]; }
    uint r = p == NONE ? N_NONE : c->role[p];
    if (rec_kind(c, c->ty[t]) == R_ARRAY || r == N_ADDR) flag |= V_ESCAPES;
    else if (is_step(r) || ((r == N_ASSIGN || r == N_OPASSIGN) && c->lc[p] == t)) flag |= V_WRITTEN;
    if (flag) atomic_or(ATOMIC(c->dcl_var[d]), flag);
}
// The local variable that node t is, or is a part of, if only code that names it can change it. Else NONE.
static uint private_var(constant Ctx *c, uint t) {
    for (;;) {
        t = strip_groups(c, t);
        uint r = c->role[t], l = c->lc[t];
        if (r == N_DOT || (r == N_INDEX && rec_kind(c, c->ty[l]) == R_ARRAY)) { t = l; continue; }
        if (r != N_ID || c->kind[t] == K_VA) return NONE;
        uint d = c->use[t];
        bool mine = c->dcl_kind[d] == D_PARAM || (c->dcl_kind[d] == D_VAR && !has_storage(c, d));
        return mine && !(c->dcl_var[d] & V_ESCAPES) ? d : NONE;
    }
}
// Which variables may live in a register? Structs passed by address do so as their address.
PASS(var_class, S_DCL) {
    uint k = c->dcl_kind[i], ty = c->dcl_type[i], e = c->dcl_end[i];
    if ((k != D_VAR && k != D_PARAM) || has_storage(c, i) || !c->dcl_fun[i]) return;
    bool address = k == D_PARAM && by_address(c, ty);
    if (!address) {
        if (!is_scalar(ty) || is_bitint(ty) || (c->dcl_var[i] & V_ESCAPES)) return;
        if (is_volatile(c, i)) return;
        if (c->kind[e] == '=' && c->kind[e + 1] == '{') return; // cleared in memory first
    }
    c->dcl_var[i] |= V_REG;
}
inline uint called_type(constant Ctx *c, uint call) { return TY_ID(value_type(c, strip_groups(c, c->lc[call]))) - TY_REC; }

// Does argument t need a copy? Not if the function leaves its parameter alone, and nothing it calls can change the original.
static bool needs_copy(constant Ctx *c, uint t) {
    uint r = c->role[strip_groups(c, t)];
    if (r == N_CALL || r == N_LITERAL) return false; // itself temporary
    if (private_var(c, t) == NONE) return true;
    uint p = c->parent[t], above = 0, n = 0;
    bool first = c->role[p] == N_ARG && c->lc[p] == t;
    for (; c->role[p] == N_ARG; p = c->parent[p]) above++;
    uint at = first || !above ? 0 : c->aux[p] - above, fn = strip_groups(c, c->lc[p]);
    if (!direct_call(c, fn)) return true;
    uint def = c->dcl_def[c->use[fn]];
    if (def == NONE) return true;
    Params q = params_begin(c, c->dcl_type[def] - TY_REC);
    for (uint d = params_next(c, &q); d != NONE; d = params_next(c, &q), n++)
        if (n == at) return c->dcl_var[d] & (V_WRITTEN | V_ESCAPES);
    return true;
}
PASS(call_facts, S_TOK) {
    c->calls[i] = 0;
    uint ty = c->ty[i], r = c->role[i], flags = 0;
    if (c->nocode[i] || r <= N_SEP) return;
    if (by_address(c, ty) && is_argument(c, i) && needs_copy(c, i)) flags = CF_COPY;
    if (r != N_CALL) { c->calls[i] = flags; return; }
    Params q = params_begin(c, called_type(c, i));
    while (params_next(c, &q) != NONE) {}
    if (!q.variadic && !q.unprototyped) flags |= CF_PLAIN;
    uint fn = strip_groups(c, c->lc[i]), callee = direct_call(c, fn) ? c->use[fn] : NONE;
    if (callee != NONE && c->dcl_def[callee] == NONE && c->dcl_imp[callee] == IMPORT_SQRT && ty == TY_DOUBLE && c->aux[i] == 1 && (flags & CF_PLAIN)) flags |= CF_SQRT;
    uint t = i, d = NONE;
    while (c->parent[t] != NONE && c->role[c->parent[t]] == N_GROUP) t = c->parent[t];
    uint p = c->parent[t], k = c->kind[c->hi[t] + 1];
    if (by_address(c, ty)) {
        if (p != NONE) { if (c->role[p] == N_ASSIGN && c->rc[p] == t && c->pl_kind[strip_groups(c, c->lc[p])] == PL_VAR) d = private_var(c, c->lc[p]); }
        else if (c->ini_ty[t] != NONE) {
            uint own = c->ini_own[t];
            if (!(own & SYM_STR) && !has_storage(c, own) && !(c->dcl_var[own] & V_ESCAPES)) d = own;
        } else if (k == ';' && c->lo[t] && c->kind[c->lo[t] - 1] == K_RETURN) flags |= CF_RETURN;
        // The function may fill its result before it has read all arguments.
        if (d != NONE && c->hi[i] - c->lo[i] < 500) {
            uint j = c->lo[i];
            while (j <= c->hi[i] && !(c->role[j] == N_ID && c->use[j] == d)) j++;
            if (j > c->hi[i]) flags |= CF_VAR;
        }
    }
    c->calls[i] = flags;
}

PASS(local_size, S_DCL) {
    uint k = c->dcl_kind[i], size = 0;
    if (k == D_VAR && !has_storage(c, i)) {
        size = size_of(c, c->dcl_type[i]);
        if (size == UNKNOWN || c->dcl_type[i] == TY_VOID) { fail(c, c->dcl_name[i], E_INCOMPLETE); size = 0; }
        size = (size + 7) & ~7u;
        if (c->dcl_align[i] == 16) size += 8; // room to move it
    }
    c->dcl_size[i] = size;
}
PASS(temps, S_TOK) { c->t0[i] = c->nocode[i] ? 0 : temp_size(c, i); }

// Which structs are kept in pieces? sp_first and sp_n belong to the '{' of the type.
#define MOST_PIECES 8
PASS(piece_types, S_TOK) {
    c->sp_n[i] = 0;
    if (c->kind[i] != '{' || c->bk[i] != B_STRUCT || c->ty_kind[i] != R_STRUCT) return;
    uint first = next_member(c, i, first_dcl(c, i)), last = first;
    for (uint d = first; d != NONE; d = next_member(c, i, d + 1)) {
        if (d - first >= MOST_PIECES || c->dcl_name[d] == NONE || !is_scalar(c->dcl_type[d]) || is_bitint(c->dcl_type[d]) || c->dcl_bits[d] || is_volatile(c, d)) return;
        last = d;
    }
    if (first == NONE) return;
    c->sp_first[i] = first;
    c->sp_n[i] = last - first + 1;
}
PASS(var_piece_count, S_DCL) { c->t_bss[i] = var_pieces(c, i); }
ONCE(piece_total) { c->link[L_PIECES] = COUNT(c->st, S_TMP); }
PASS(temp_piece_count, S_TOK) { c->t0[i] = temp_pieces(c, i); }

PASS(frames, S_FUNC) {
    uint t = c->func_tok[i], n = COUNT(c->st, S_DCL), a = first_dcl(c, t), b = first_dcl(c, c->match[t]);
    uint lo = a < n ? c->dcl_loc[a] : 0, hi = b < n ? c->dcl_loc[b] : COUNT(c->st, S_TMP);
    c->fn_base[i] = lo;
    c->fn_locals[i] = a < b ? hi - lo : 0;
    c->fn_temps[i] = c->tmp_off[c->match[t]] - c->tmp_off[t];
    uint first = c->fn_dcl[i];
    c->fn_dcls[i] = b - first;
    c->fn_dpc[i] = (b < n ? c->dcl_pc[b] : c->link[L_PIECES]) - c->dcl_pc[first];
    c->fn_vars[i] = c->fn_dcls[i] + c->fn_dpc[i] + c->tok_pc[c->match[t] + 1] - c->tok_pc[t];
    c->fn_slots[i] = c->fn_args[i] = c->fn_named[i] = 0;
    c->fn_first[i] = NONE;
    c->fn_goto[i] = 0;
}
// fn_named becomes the variable that every return of function i returns, for structs returned by address, else NONE.
PASS(named_results, S_TOK) {
    if (c->kind[i] == K_GOTO && !c->nocode[i]) atomic_or(ATOMIC(c->fn_goto[c->fn[i] - 1]), 1u);
    uint root = c->role[i] == N_SEP && c->kind[i] == ';' ? c->eroot[i] : NONE;
    if (root == NONE || c->nocode[i] || !c->lo[root] || c->kind[c->lo[root] - 1] != K_RETURN || !by_address(c, value_type(c, root))) return;
    uint b = strip_groups(c, root), d = c->role[b] == N_ID && c->kind[b] != K_VA ? c->use[b] : NONE, f = c->fn[i] - 1;
    if (d == NONE || c->dcl_kind[d] != D_VAR || has_storage(c, d) || c->dcl_align[d] == 16) d = NONE - 1;
    atomic_min(ATOMIC(c->fn_first[f]), d);
    atomic_max(ATOMIC(c->fn_named[f]), d);
}
PASS(param_offsets, S_FUNC) {
    if (c->fn_named[i] != c->fn_first[i] || c->fn_named[i] == NONE - 1) c->fn_named[i] = NONE;
    uint d = c->fn_dcl[i], k = by_address(c, c->ty_child[c->dcl_type[c->fn_dcl[i]] - TY_REC]);
    Params q = params_begin(c, c->dcl_type[d] - TY_REC);
    for (uint p = params_next(c, &q); p != NONE; p = params_next(c, &q)) {
        c->dcl_loc[p] = 16 + 8 * k++;
        if (c->dcl_name[p] == NONE && c->link[L_STD] != STD_C23) fail(c, c->dcl_end[p], E_NAME);
    }
}
// Finds the place in memory that node i names, if that takes no code but adding a number: a variable, or what a slot points to.
PASS(places, S_TOK) {
    c->pl_kind[i] = PL_NONE;
    if (c->nocode[i] || c->role[i] <= N_SEP) return;
    uint off = 0;
    for (uint t = i;;) {
        uint r = c->role[t], l = c->lc[t], x = c->rc[t], d = r == N_ID ? c->use[t] : NONE;
        if (r == N_ID && c->kind[t] != K_VA && (c->dcl_kind[d] == D_VAR || (c->dcl_kind[d] == D_PARAM && !by_address(c, c->dcl_type[d])))) {
            c->pl_kind[i] = PL_VAR;
            c->pl_dcl[i] = d;
            break;
        }
        uint ptr = r == N_ARROW ? strip_groups(c, l) : r == N_DEREF ? strip_groups(c, x) : r == N_INDEX && IS_PTR(c->ty[l]) && is_imm(c, x) ? strip_groups(c, l) : NONE;
        if (r == N_ID && c->kind[t] != K_VA && c->dcl_kind[d] == D_PARAM) ptr = t; // a struct passed by address
        if (ptr != NONE && c->role[ptr] == N_ID && c->kind[ptr] != K_VA && (c->dcl_var[c->use[ptr]] & V_REG) && (ptr == t || IS_PTR(c->dcl_type[c->use[ptr]]))) {
            c->pl_kind[i] = PL_PTR;
            c->pl_dcl[i] = c->use[ptr];
            off += r == N_ARROW ? c->dcl_off[c->use[t + 1]] : r == N_INDEX ? (uint)c->cval[x] * size_of(c, c->ty[t]) : 0;
            break;
        }
        if (r == N_DOT || r == N_ARROW) off += c->dcl_off[c->use[t + 1]];
        if (r == N_DOT) { t = strip_groups(c, l); continue; }
        if (r == N_INDEX && rec_kind(c, c->ty[l]) == R_ARRAY && is_imm(c, x)) {
            off += (uint)c->cval[x] * size_of(c, c->ty[t]);
            t = strip_groups(c, l);
            continue;
        }
        if (r == N_CALL && t != i && by_address(c, c->ty[t])) { c->pl_kind[i] = PL_TEMP; c->pl_dcl[i] = t; break; }
        if (r == N_ARROW || r == N_DEREF || t != i) c->pl_kind[i] = PL_SLOT;
        break;
    }
    c->pl_off[i] = off;
}
// Counts what changes variables.
PASS(effects, S_TOK) {
    uint r = c->role[i];
    c->t0[i] = !c->nocode[i] && ((r == N_CALL && !(c->calls[i] & CF_SQRT)) || r == N_ASSIGN || r == N_OPASSIGN || r == N_PREINC || r == N_PREDEC || r == N_POSTINC || r == N_POSTDEC);
}

// Is expression t, an entire one, what an if or a loop decides on?
static bool is_decision(constant Ctx *c, uint t) {
    uint q = c->hi[t] + 1, k = c->kind[q], e = c->enc[q];
    if (k == ';') return e != NONE && c->kind[e] == '(' && c->aux2[e - 1] == q; // the condition of a for
    return k == ')' && c->role[q] == N_SEP && (c->kind[c->match[q] - 1] == K_IF || c->kind[c->match[q] - 1] == K_WHILE);
}
// Does node t only decide where control goes, maybe as a part of a condition?
static bool is_condition(constant Ctx *c, uint t) {
    for (;;) {
        uint p = c->parent[t];
        if (p == NONE) return is_decision(c, t);
        uint r = c->role[p];
        if (is_imm(c, p)) return false;
        if (r == N_COND) return c->lc[p] == t;
        if (r != N_GROUP && r != N_LAND && r != N_LOR && r != N_LNOT) return false;
        t = p;
    }
}
inline bool jumps(constant Ctx *c, uint t) { uint r = c->role[t]; return (r == N_LAND || r == N_LOR || r == N_LNOT) && !is_imm(c, t) && is_condition(c, t); }

// Does the user of node t, which is t's outermost pair of parentheses, get it through arg_of? If t is read late,
// nothing in between may change a variable.
static bool is_taken(constant Ctx *c, uint t, bool number, bool late) {
    uint p = c->parent[t];
    if (p == NONE) return true;
    uint r = c->role[p], end = c->hi[p];
    switch (r) {
        case N_DOT: return !number;
        case N_ARROW: case N_DEREF: return !number && c->pl_kind[p] == PL_PTR;
        case N_LAND: case N_LOR: return c->lc[p] == t || jumps(c, p);
        case N_COND: return c->lc[p] == t;
        case N_CALL: if (c->rc[p] != t) return false; break;
        case N_ARG:
            while (c->role[p] == N_ARG) p = c->parent[p];
            end = c->hi[p];
            break;
        case N_NEG: case N_NOT: case N_LNOT: case N_CAST: case N_PLUS: case N_ADDR: case N_INDEX: case N_BINARY: case N_ASSIGN: case N_OPASSIGN: break;
        default: if (!is_step(r)) return false;
    }
    return !late || c->eff[end + 1] == c->eff[c->hi[t] + 1]; // it is read later than in its turn
}
// Can the user of node t, which is t's outermost pair of parentheses, work with the value or place itself?
static bool folds(constant Ctx *c, uint t) {
    uint b = strip_groups(c, t), q = c->role[b] == N_ADDR ? strip_groups(c, c->rc[b]) : b, have = value_type(c, t), to = c->conv[t];
    bool number = is_imm(c, t), reads = !number && q == b && c->ld[b];
    if (!number) {
        for (uint g = t; g != b; g = c->rc[g]) if (needs_code(value_type(c, c->rc[g]), c->conv[c->rc[g]])) return false;
        if (!c->pl_kind[q] || (q != b && c->ld[q]) || (q == b && is_struct(c, c->ty[b]) && is_argument(c, t) && ((c->calls[t] & CF_COPY) || !by_address(c, c->ty[b])))) return false;
        if (reads && (bits_of(c, b) || spare_bits(c->ty[b]))) return false;
        if (needs_code(have, to) && !(reads && is_int(have) && !is_bitint(have) && !is_bitint(to) && is_wide(to))) return false;
    }
    // Nothing but code that names it can change a variable whose address is not taken, and C forbids that in between.
    bool mine = c->pl_kind[q] == PL_TEMP;
    if (reads && (c->pl_kind[q] == PL_VAR || c->pl_kind[q] == PL_PTR)) { uint d = private_var(c, q); mine = d != NONE && !is_volatile(c, d); }
    return is_taken(c, t, number, reads && !mine);
}
// Can the operator that uses node t, which is t's outermost pair of parentheses, read it as an element of an array? On the left
// only a comparison can, and only if the slot of the index, which the right side uses, is not needed.
static bool is_element(constant Ctx *c, uint t) {
    uint b = strip_groups(c, t), p = c->parent[t], ty = c->ty[b];
    if (p == NONE || c->role[b] != N_INDEX || !c->ld[b] || c->pl_kind[b] || !is_scalar(ty) || is_bitint(ty) || basic_size_of(ty) < 4 || !IS_PTR(value_type(c, c->lc[b]))) return false;
    for (uint g = t;; g = c->rc[g]) { if (needs_code(value_type(c, g), c->conv[g])) return false; if (g == b) break; }
    uint r = c->role[p], op = r == N_OPASSIGN ? base_operator(c->kind[p]) : c->kind[p], x = c->rc[b];
    if ((r != N_BINARY && r != N_OPASSIGN) || c->eff[c->hi[p] + 1] != c->eff[c->hi[t] + 1]) return false;
    bool compares = is_compare(op);
    if (c->lc[p] == t) return compares && c->role[x] == N_ID && c->kind[x] != K_VA && (c->dcl_var[c->use[x]] & V_REG);
    return compares || (!IS_PTR(ty) && !IS_PTR(c->ty[p]) && (op == '+' || op == '-' || op == '*' || (is_float(ty) ? op == '/' : op == '&' || op == '|' || op == '^')));
}
inline bool returns(constant Ctx *c, uint t) { return c->lo[t] && c->kind[c->lo[t] - 1] == K_RETURN; } // is t, an entire expression, a return value?
// Is the value of expression t, which is no part of another or of a comma operator, not needed?
static bool is_unused(constant Ctx *c, uint t) {
    for (uint p = c->parent[t]; p != NONE; t = p, p = c->parent[t]) {
        if (c->role[p] == N_COMMA && c->lc[p] == t) return true;
        if (c->role[p] != N_COMMA && c->role[p] != N_GROUP) return false;
    }
    uint q = c->hi[t] + 1, k = c->kind[q], e = c->enc[q];
    if (c->ini_ty[t] != NONE || returns(c, t)) return false;
    if (k == ';') return !(e != NONE && c->kind[e] == '(' && c->aux2[e - 1] == q); // not the condition of a for
    return (k == ',' && c->role[q] == N_SEP) || (k == ')' && c->role[q] == N_SEP && c->kind[c->match[q] - 1] == K_FOR);
}
PASS(fold_nodes, S_TOK) {
    c->fold[i] = 0;
    uint r = c->role[i], t = i;
    if (c->nocode[i] || r <= N_SEP || (r == N_ID && direct_call(c, i))) return;
    while (c->parent[t] != NONE && c->role[c->parent[t]] == N_GROUP) t = c->parent[t];
    if (folds(c, t)) { c->fold[i] = F_GONE; return; }
    if (is_element(c, t)) { c->fold[i] = F_GONE | F_ELEM; return; }
    if (jumps(c, i)) { c->fold[i] = F_JUMPS; return; }
    if (i == t && (r == N_CALL || r == N_ASSIGN || r == N_OPASSIGN || r == N_COMMA || is_step(r)) && is_unused(c, t)) { c->fold[i] = F_UNUSED; return; }
    uint b = strip_groups(c, t), p = c->parent[t], have = value_type(c, t), user = p == NONE ? N_NONE : c->role[p];
    if (is_float(c->conv[t] != TY_NONE ? c->conv[t] : have) && (i == b || i == t || c->role[i] == N_GROUP) && (t == b || !needs_code(have, c->conv[t]))
        && !((user == N_ASSIGN || user == N_OPASSIGN) && c->lc[p] == t) && !is_step(user) && user != N_ADDR && is_taken(c, t, false, false) && !(p == NONE && c->kind[c->hi[t] + 1] == ';' && c->ini_ty[t] == NONE && !returns(c, t))) {
        bool inner = false; // a conversion inside the parentheses
        for (uint g = t; g != b; g = c->rc[g]) inner |= needs_code(value_type(c, c->rc[g]), c->conv[c->rc[g]]);
        uint how = c->sd[c->lo[t]] < 4 && is_taken(c, t, false, true) ? F_XMM : user == N_BINARY || user == N_OPASSIGN || user == N_NEG || user == N_CAST ? F_KEEP : 0;
        if (!inner && how) { c->fold[i] = i == b ? how : how | F_GONE; return; }
    }
    if (c->role[b] == N_BINARY && is_compare(c->kind[b]) && c->conv[t] == TY_NONE) {
        bool tested = is_condition(c, t) || (p != NONE && c->lc[p] == t && (c->role[p] == N_COND || c->role[p] == N_LAND || c->role[p] == N_LOR));
        uint l = c->lc[b], as = c->conv[l] != TY_NONE ? c->conv[l] : value_type(c, l);
        if (tested && !(is_float(as) && (c->kind[b] == T_EQ || c->kind[b] == T_NE))) c->fold[i] = i == b ? F_FLAGS : F_FLAGS | F_GONE;
    }
}

PASS(frame_needs, S_TOK) {
    if (c->nocode[i] || c->role[i] <= N_SEP) return;
    uint f = c->fn[i] - 1;
    if (!(c->fold[i] & (F_GONE | F_XMM)) && !direct_call(c, i)) atomic_max(ATOMIC(c->fn_slots[f]), c->sd[c->lo[i]] + 1);
    if (c->role[i] == N_CALL) atomic_max(ATOMIC(c->fn_args[f]), c->aux[i] + by_address(c, c->ty[i]));
}

// ---- Inlining ----------------------------------------------------------------

// A function is inlined everywhere or nowhere, so that every copy of a token does the same. Its cost is what one more
// instance adds to the tables, with everything inlined in it. Round by round, functions whose calls are all decided are
// decided themselves. Those that can call themselves never are.
#define INLINE_ROUNDS 6 // must match src/compile.rs
#define MOST_COST 600
#define MOST_PARAMS 16
enum { FS_OPEN, FS_INLINE, FS_CALL }; // fn_state

inline uint callee_of(constant Ctx *c, uint call) { return c->fn[c->dcl_end[c->dcl_def[c->use[strip_groups(c, c->lc[call])]]]]; } // its FUNC row
PASS(site_flag, S_TOK) {
    bool is = false;
    if (c->role[i] == N_CALL && !c->nocode[i] && (c->calls[i] & CF_PLAIN)) {
        uint fn = strip_groups(c, c->lc[i]), d = direct_call(c, fn) ? c->dcl_def[c->use[fn]] : NONE;
        is = d != NONE && d != c->link[L_MAIN] && c->aux[i] == c->fn_params[c->fn[c->dcl_end[d]]];
    }
    c->t1[i] = is;
    c->t2[i] = i;
}
PASS(inline_clear, S_FUNC) {
    uint d = c->fn_dcl[i], n = 0, t = c->func_tok[i];
    Params q = params_begin(c, c->dcl_type[d] - TY_REC);
    while (params_next(c, &q) != NONE) n++;
    c->fn_params[i] = n;
    c->fn_state[i] = !is_live(c, d) || d == c->link[L_MAIN] || q.variadic || q.unprototyped || n > MOST_PARAMS ? FS_CALL : FS_OPEN;
    c->fn_wait[i] = 0;
    c->fn_need[i] = d == c->link[L_MAIN] || c->link[L_LIVE] == LIVE_ROUNDS;
    c->fn_insts[i] = 1;
    c->fn_items[i] = c->match[t] - t + 1;
    c->fn_allvars[i] = c->fn_vars[i];
    c->add_insts[i] = c->add_items[i] = c->add_vars[i] = 0;
}
PASS(site_round, S_SITE) {
    uint t = c->si_tok[i], f = c->fn[t] - 1, g = callee_of(c, t);
    if (c->fn_state[f] != FS_OPEN) return;
    if (c->fn_state[g] == FS_OPEN) atomic_or(ATOMIC(c->fn_wait[f]), 1u);
    if (c->fn_state[g] != FS_INLINE) return;
    atomic_add(ATOMIC(c->add_insts[f]), c->fn_insts[g]);
    atomic_add(ATOMIC(c->add_items[f]), c->fn_items[g] + 1);
    atomic_add(ATOMIC(c->add_vars[f]), c->fn_allvars[g]);
}
PASS(func_round, S_FUNC) {
    if (c->fn_state[i] != FS_OPEN) return;
    uint n = c->fn_insts[i] + c->add_insts[i], t = c->fn_items[i] + c->add_items[i], v = c->fn_allvars[i] + c->add_vars[i];
    bool waits = c->fn_wait[i];
    c->fn_wait[i] = c->add_insts[i] = c->add_items[i] = c->add_vars[i] = 0;
    if (waits) return;
    // Together the instances never need more than this beyond the functions themselves. The guesses in src/compile.rs fit it.
    uint room = COUNT(c->st, S_TOK) / 2 + 32768, most = min((uint)MOST_COST, room / max(COUNT(c->st, S_SITE), 1u));
    if (8 * (ulong)n + t + v > most) { c->fn_state[i] = FS_CALL; return; }
    c->fn_insts[i] = n;
    c->fn_items[i] = t;
    c->fn_allvars[i] = v;
    c->fn_state[i] = FS_INLINE;
}
// site is the FUNC row of the function inlined at a ')', plus 1. The scans of t0 to t2 then say how many rows of ITEM,
// INST and IVAR come before each token within its function.
PASS(site_clear, S_TOK) {
    c->site[i] = c->t1[i] = c->t2[i] = 0;
    c->t0[i] = in_function(c, i);
}
PASS(site_mark, S_SITE) {
    uint t = c->si_tok[i], p = c->hi[t], g = callee_of(c, t);
    if (c->fn_state[g] != FS_INLINE) return;
    c->site[p] = g + 1;
    c->t0[p] = 2 + c->fn_items[g]; // the ')' has two rows
    c->t1[p] = c->fn_insts[g];
    c->t2[p] = c->fn_allvars[g];
}
// Functions that are only ever inlined need no code of their own.
PASS(ref_need, S_REF) {
    uint t = c->ref_tok[i], from = c->ref_from[i], to = c->ref_to[i], p = c->parent[t];
    if (c->dcl_kind[to] != D_FUNC || from == NONE || !is_live(c, from)) return;
    while (p != NONE && c->role[p] == N_GROUP) p = c->parent[p];
    if (direct_call(c, t) && c->site[c->hi[p]]) return;
    atomic_or(ATOMIC(c->fn_need[c->fn[c->dcl_end[to]]]), 1u);
}
PASS(roots, S_FUNC) {
    uint s = c->func_tok[i], e = c->match[s] + 1;
    bool need = c->fn_need[i] && is_live(c, c->fn_dcl[i]);
    c->add_insts[i] = need ? 1 + c->seq_inst[e] - c->seq_inst[s] : 0;
    c->add_items[i] = need ? c->seq[e] - c->seq[s] : 0;
    c->add_vars[i] = need ? c->fn_vars[i] + c->seq_var[e] - c->seq_var[s] : 0;
    c->hs_slots[i] = c->hs_args[i] = c->hs_frame[i] = c->fn_gprs[i] = c->fn_xmms[i] = 0;
}

// The last row from lo to hi whose value is at most v. Values do not fall.
static uint last_at_most(global const uint *a, uint lo, uint hi, uint v) {
    while (lo < hi) { uint mid = lo + (hi - lo + 1) / 2; if (a[mid] <= v) lo = mid; else hi = mid - 1; }
    return lo;
}
typedef struct { uint host, f, n, up, call, item, var, slot, frame, nest, t; bool after; } Where;
// Finds row i of INST, or of ITEM, by going down from the function that contains it into calls. Instances are numbered
// in the order in which their code starts.
static Where descend(constant Ctx *c, uint i, bool items) {
    uint f = file_of(items ? c->fn_item : c->fn_inst, COUNT(c->st, S_FUNC), i);
    Where w = {f, f, c->fn_inst[f], NONE, NONE, c->fn_item[f], c->fn_var[f], 0, 0, 0, NONE, false};
    global const uint *seq = items ? c->seq : c->seq_inst;
    uint left = i - (items ? w.item : w.n);
    for (uint k = 0; k <= INLINE_ROUNDS; k++) {
        uint s = c->func_tok[w.f];
        if (!items && !left--) break;
        uint t = last_at_most(seq, s, c->match[s], seq[s] + left), g = c->site[t] - 1;
        left -= seq[t] - seq[s];
        if (items) {
            w.t = t;
            w.after = left != 0;
            if (!left || !c->site[t] || left > c->fn_items[g]) break;
            left--;
        }
        uint call = innermost(c, t);
        w.item += c->seq[t] - c->seq[s] + 1;
        w.var += c->fn_vars[w.f] + c->seq_var[t] - c->seq_var[s];
        w.slot += c->sd[c->lo[call]];
        w.nest += c->nest[call];
        w.frame += c->fn_locals[w.f] + c->fn_temps[w.f] + (w.up == NONE ? 0 : 8 * c->fn_params[w.f] + 8); // parameters have room in the frame too
        w.up = w.n;
        w.n += 1 + c->seq_inst[t] - c->seq_inst[s];
        w.call = call;
        w.f = g;
    }
    return w;
}
PASS(instances, S_INST) {
    Where w = descend(c, i, false);
    c->in_host[i] = w.host;
    c->in_fn[i] = w.f;
    c->in_up[i] = w.up;
    c->in_call[i] = w.call;
    c->in_item[i] = w.item;
    c->in_var[i] = w.var;
    c->in_slot[i] = w.slot;
    c->in_frame[i] = w.frame;
    c->in_nest[i] = w.nest;
    uint f = w.host;
    atomic_max(ATOMIC(c->hs_slots[f]), w.slot + c->fn_slots[w.f]);
    atomic_max(ATOMIC(c->hs_args[f]), c->fn_args[w.f]);
    atomic_max(ATOMIC(c->hs_frame[f]), w.frame + c->fn_locals[w.f] + c->fn_temps[w.f] + (w.up == NONE ? 0 : 8 * c->fn_params[w.f] + 8));
}
#define IT_AFTER 0x80000000u // in it_tok: what follows the inlined instance
PASS(items, S_ITEM) {
    Where w = descend(c, i, true);
    c->it_tok[i] = w.t | (w.after ? IT_AFTER : 0);
    c->it_inst[i] = w.n;
    c->it_tmp[i] = c->it_brief[i] = 0;
}
// The rows of ITEM are in the order of the tokens, but the code is not: loops have their test at the bottom, so that each round
// takes one jump. So the test and the step of a `for` swap places with the body. What is inside moves along, so the distance that
// a row moves is a sum over the loops around it, and a scan adds it up. it_at is then the row's place in the code.
PASS(loop_moves, S_ITEM) {
    uint s = c->it_tok[i];
    if ((s & IT_AFTER) || c->nocode[s] || (c->kind[s] != K_FOR && c->kind[s] != K_WHILE) || !tests_first(c, s)) return;
    uint base = i - c->seq[s], close = c->match[s + 1], from = base + c->seq[(c->kind[s] == K_FOR ? c->aux[s] : s) + 1];
    uint step = base + c->seq[test_end(c, s) + 1], body = base + c->seq[close + 1], end = base + c->seq[c->st_end[s] + 1];
    uint tests = step - from, steps = body - step, rest = end - body;
    atomic_add(ATOMIC(c->it_tmp[from]), rest + steps);
    atomic_add(ATOMIC(c->it_tmp[step]), 0u - tests - steps);
    atomic_add(ATOMIC(c->it_tmp[body]), 0u - steps - rest);
    atomic_add(ATOMIC(c->it_tmp[end]), tests + steps);
}
PASS(item_places, S_ITEM) { c->it_at[i] += i + c->it_tmp[i]; }

// ---- Where the variables of each instance live -------------------------------

inline uint row_var(constant Ctx *c, uint n, uint i) { return c->fn_dcl[c->in_fn[n]] + i - c->in_var[n]; } // the DCL row of row i of IVAR
PASS(results, S_INST) {
    Spot s = spot_of(c, i, NONE);
    c->in_hidden[i] = s.kind == SP_HIDDEN;
    c->in_result[i] = s.kind == SP_HIDDEN ? 0 : spot_home(c, s);
    c->in_obj[i] = s.disp || !pieces(c, c->ty_child[c->dcl_type[c->fn_dcl[c->in_fn[i]]] - TY_REC]) ? NONE : spot_object(c, s);
}
// What piece row i belongs to: a variable, or else a temporary object, and which piece of it.
typedef struct { uint n, d, k; bool temp; } Owner;
static Owner owner_of_piece(constant Ctx *c, uint i) {
    uint n = c->iv_inst[i], f = c->in_fn[n], k = i - c->in_var[n] - c->fn_dcls[f], first = c->fn_dcl[f], s = c->func_tok[f];
    bool temp = k >= c->fn_dpc[f];
    if (temp) k -= c->fn_dpc[f];
    uint d = temp ? last_at_most(c->tok_pc, s, c->match[s], c->tok_pc[s] + k) : last_at_most(c->dcl_pc, first, first + c->fn_dcls[f] - 1, c->dcl_pc[first] + k);
    Owner o = {n, d, k - (temp ? c->tok_pc[d] - c->tok_pc[s] : c->dcl_pc[d] - c->dcl_pc[first]), temp};
    return o;
}
// The loops around the code that gives variable d, or temporary object d, of instance n its first value. NONE if it must keep
// its place to the end of its block, because that code is part of the loop itself or control may go back anywhere.
static uint decl_nest(constant Ctx *c, uint n, uint d, bool temp) {
    if (c->fn_goto[c->in_fn[n]]) return NONE;
    if (!temp && c->dcl_kind[d] == D_PARAM) return c->in_nest[n];
    uint t = temp ? d : c->dcl_tok[d];
    return !temp && c->kind[c->enc[t]] != '{' ? NONE : c->in_nest[n] + c->nest[t];
}
PASS(var_spots, S_IVAR) {
    uint n = file_of(c->in_var, COUNT(c->st, S_INST), i);
    c->iv_inst[i] = n;
    c->iv_use[i] = c->iv_self[i] = i;
    c->iv_loc[i] = c->iv_off[i] = c->iv_weight[i] = c->iv_flag[i] = 0;
    c->iv_ty[i] = TY_NONE;
    c->iv_last[i] = c->iv_nest[i] = 0;
    c->iv_first[i] = NONE;
    c->iv_obj[i] = NONE;
    c->iv_reg[i] = c->iv_frame[i] = c->iv_mem[i] = c->iv_ext[i] = 0;
    if (i - c->in_var[n] >= c->fn_dcls[c->in_fn[n]]) {
        Owner w = owner_of_piece(c, i);
        c->iv_owner[i] = w.temp ? c->ty[w.d] : c->dcl_type[w.d];
        if (w.temp && is_kept(c, w.d)) {
            c->iv_obj[i] = i;
            c->iv_ty[i] = TY_DOUBLE;
            c->iv_nest[i] = decl_nest(c, n, w.d, true);
            return;
        }
        uint m = piece_member(c, w.temp ? c->ty[w.d] : c->dcl_type[w.d], w.k);
        c->iv_obj[i] = i - w.k;
        c->iv_nest[i] = decl_nest(c, n, w.d, w.temp);
        if (c->dcl_kind[m] != D_MEMBER) return;
        c->iv_ty[i] = c->dcl_type[m];
        c->iv_loc[i] = (w.temp ? temp_home(c, n, w.d) : var_home(c, n, w.d)) + c->dcl_off[m];
        return;
    }
    uint d = row_var(c, n, i), k = c->dcl_kind[d], ty = c->dcl_type[d];
    if ((k != D_VAR && k != D_PARAM) || has_storage(c, d) || (k == D_PARAM && !c->dcl_weight[d] && c->in_up[n] != NONE)) return;
    c->iv_ty[i] = is_reference(c, d) ? TY_ULLONG : ty;
    c->iv_nest[i] = decl_nest(c, n, d, false);
    c->iv_ext[i] = (c->dcl_var[d] & V_INDEX) != 0;
    Spot s = spot_of(c, n, d);
    if (is_struct(c, ty) && !s.disp) c->iv_obj[i] = spot_object(c, s);
    if (s.kind == SP_ROW && s.n == n && s.d == d) { c->iv_loc[i] = var_home(c, n, d); return; }
    bool whole = s.kind == SP_ROW && (is_scalar(c->dcl_type[s.d]) || is_reference(c, s.d)); // a number, or a pointer
    if (whole) {
        c->iv_use[i] = var_row(c, s.n, s.d);
        c->iv_off[i] = s.disp;
        return;
    }
    if (is_scalar(ty)) { // a member
        uint row = spot_object(c, s), at = row == NONE ? NONE : piece_at(c, s.kind == SP_TEMP ? c->ty[s.d] : c->dcl_type[s.d], s.disp);
        if (at != NONE) { c->iv_use[i] = row + at; return; }
    }
    c->iv_frame[i] = 1;
    c->iv_loc[i] = spot_home(c, s);
}

// ---- Registers ---------------------------------------------------------------

// Every use counts 8 times as much for each loop around it.
inline uint use_weight(uint nest) { return 1u << 3 * min(nest, 6u); }
PASS(var_weights, S_IVAR) { // storing arguments
    uint n = c->iv_inst[i], d = row_var(c, n, i);
    if (i - c->in_var[n] >= c->fn_dcls[c->in_fn[n]] || c->dcl_kind[d] != D_PARAM || c->in_up[n] == NONE || !(c->dcl_var[d] & V_REG) || c->iv_frame[i] || c->iv_use[i] != i) return;
    atomic_add(ATOMIC(c->iv_weight[i]), use_weight(c->in_nest[n]));
}
// Can the user of struct t, which is t's outermost pair of parentheses, do with its pieces?
static bool takes_pieces(constant Ctx *c, uint t) {
    uint p = c->parent[t];
    if (p == NONE) return true;
    uint r = c->role[p];
    if (r == N_DOT) return true;
    if (r == N_ASSIGN) return c->rc[p] == t || (c->fold[p] & F_UNUSED);
    if (!is_argument(c, t)) return false;
    while (c->role[p] == N_ARG) p = c->parent[p];
    return (c->calls[t] & CF_COPY) || c->site[c->hi[p]];
}
// Does node p compute a value from its operands at once, in its own row, without leaving any of them for later?
inline bool computes(constant Ctx *c, uint p) { uint r = c->role[p]; return (r == N_BINARY || r == N_NEG || r == N_CAST) && !(c->fold[p] & (F_GONE | F_FLAGS | F_JUMPS)) && !is_imm(c, p); }
// The row of ITEM in which the user of node t is done with it.
static uint use_end(constant Ctx *c, uint n, uint t) {
    uint base = c->in_item[n] - c->seq[c->func_tok[c->in_fn[n]]];
    for (;;) {
        uint p = c->parent[t];
        if (p == NONE) return base + c->seq[c->hi[t] + 1];
        if (is_argument(c, t)) { // calls take their arguments before they start
            while (c->role[p] == N_ARG) p = c->parent[p];
            return base + c->seq[c->hi[p]];
        }
        if (computes(c, p)) return base + c->seq[c->hi[p] + 1] - 1; // after the body of a call that ends there too
        t = p;
    }
}
// Code inside more loops than the first value may run again later, so it makes the value live to the end of its block.
static void touch(constant Ctx *c, uint row, uint n, uint t, uint start, uint end) {
    bool again = c->fn_goto[c->in_fn[n]] || c->iv_nest[row] != c->in_nest[n] + c->nest[t];
    atomic_min(ATOMIC(c->iv_first[row]), start);
    atomic_max(ATOMIC(c->iv_last[row]), again ? NONE : end);
}
static void touch_all(constant Ctx *c, uint row, uint n, uint t, uint start, uint end) {
    for (uint k = 0, m = row == NONE ? 0 : pieces(c, c->iv_owner[row]); k < m; k++) touch(c, row + k, n, t, start, end);
}
PASS(row_uses, S_ITEM) {
    uint t = c->it_tok[i], n = c->it_inst[i];
    if (!(t & IT_AFTER) && !c->nocode[t] && c->eroot[t] != NONE) { // initialisers
        uint root = c->eroot[t], own = c->kind[t] == '=' ? root : c->ini_ty[root] != NONE && !(c->ini_own[root] & SYM_STR) ? c->ini_own[root] : NONE;
        if (own != NONE && c->dcl_kind[own] == D_VAR && !has_storage(c, own)) {
            uint row = var_row(c, n, own);
            touch(c, c->iv_use[row], n, t, i, i);
            if (c->kind[t] != '=' || c->kind[t + 1] == '{') touch_all(c, c->iv_obj[row], n, t, i, i); // else nothing is stored yet
        } else if (c->lo[root] && returns(c, root)) touch_all(c, c->in_obj[n], n, t, i, i); // the result
    }
    if ((t & IT_AFTER) || c->nocode[t] || c->role[t] <= N_SEP || c->kind[t] == K_VA) return;
    uint weight = use_weight(c->in_nest[n] + c->nest[t]), r = c->role[t], d = r == N_ID ? c->use[t] : NONE;
    if (r == N_ID && (c->dcl_kind[d] == D_VAR || c->dcl_kind[d] == D_PARAM) && (c->dcl_var[d] & V_REG)) {
        uint row = var_row(c, n, d);
        if (!c->iv_frame[row]) { atomic_add(ATOMIC(c->iv_weight[c->iv_use[row]]), weight); touch(c, c->iv_use[row], n, t, i, use_end(c, n, t)); }
    }
    if (is_kept(c, t)) { // stored and read once
        uint row = temp_object(c, n, t), at = c->in_item[n] + c->seq[c->hi[t]] - c->seq[c->func_tok[c->in_fn[n]]];
        atomic_add(ATOMIC(c->iv_weight[row]), 2 * weight);
        touch(c, row, n, t, at, use_end(c, n, t));
    }
    if (is_scalar(c->ty[t])) {
        uint piece = r == N_DOT ? node_piece(c, n, t) : NONE;
        if (piece != NONE) { atomic_add(ATOMIC(c->iv_weight[piece]), weight); touch(c, piece, n, t, i, use_end(c, n, t)); }
        return;
    }
    if (c->calls[t] & CF_COPY && !is_direct(c, t)) { // a function with its own frame gets the copy's address
        uint copy = temp_object(c, n, t);
        if (copy != NONE) atomic_or(ATOMIC(c->iv_flag[copy]), 1u);
    }
    if (c->calls[t] & CF_COPY) touch_all(c, temp_object(c, n, t), n, t, i, use_end(c, n, t));
    if (r == N_GROUP) return;
    uint row = node_object(c, n, t), x = t;
    while (c->parent[x] != NONE && c->role[c->parent[x]] == N_GROUP) x = c->parent[x];
    if (row != NONE && (!takes_pieces(c, x) || (r == N_CALL && !c->site[c->hi[t]]))) { atomic_or(ATOMIC(c->iv_flag[row]), 1u); return; }
    if (r != N_CALL && c->parent[x] != NONE && c->role[c->parent[x]] == N_DOT && node_piece(c, n, c->parent[x]) != NONE) return; // that node marks the one member
    uint end = use_end(c, n, t);
    touch_all(c, row, n, t, r == N_CALL ? end : i, end); // the called function stores its result itself
    uint p = c->parent[x];
    if (p != NONE && (c->role[p] == N_DOT || (is_argument(c, x) && !(c->calls[x] & CF_COPY)))) return; // not copied
    for (uint k = 0, m = pieces(c, c->ty[t]), to = p != NONE && is_argument(c, x) ? temp_object(c, n, x) : NONE; k < m; k++) {
        if (row != NONE) atomic_add(ATOMIC(c->iv_weight[row + k]), weight);
        if (to != NONE) atomic_add(ATOMIC(c->iv_weight[to + k]), weight);
    }
}
// Where the value of node t of instance n goes at once: to a variable or a member of a struct in pieces, by an assignment, an
// initialiser, or as an argument of an inlined call, or to the row of a temporary that is kept. The result of an inlined call goes where that of the call goes, and if that is
// no variable, to the register of the call's slot. row is the row of IVAR, or NONE; reg is its register, or the slot's, or 0.
// n and t become the node whose value is stored.
typedef struct { uint row, reg, n, t; } Target;
static Target target_of(constant Ctx *c, uint n, uint t) {
    bool result = false;
    Target g = {NONE, 0, n, t};
    for (uint k = 0; k <= INLINE_ROUNDS; k++) {
        uint p = c->parent[t], own = c->ini_ty[t] != NONE ? c->ini_own[t] : SYM_STR;
        g.n = n;
        g.t = t;
        if (p == NONE && c->ini_ty[t] == NONE) {
            if (!returns(c, t) || c->in_up[n] == NONE) return g;
            t = c->in_call[n];
            n = c->in_up[n];
            if (!is_scalar(c->ty[t]) || (c->fold[t] & (F_UNUSED | F_GONE)) || needs_code(value_type(c, t), c->conv[t])) return g;
            result = true;
            continue;
        }
        if (is_kept(c, t)) { g.row = temp_object(c, n, t); g.reg = c->iv_reg[g.row]; return g; }
        if (p == NONE) {
            if (!(own & SYM_STR) && !c->ini_bits[t] && is_scalar(c->ini_ty[t]) && !has_storage(c, own)) {
                uint v = var_row(c, n, own), first = c->iv_obj[v];
                if (is_scalar(c->dcl_type[own])) { if ((c->dcl_var[own] & V_REG) && !c->iv_frame[v]) g.row = c->iv_use[v]; }
                else if (first != NONE) { uint at = piece_at(c, c->dcl_type[own], c->ini_off[t]); if (at != NONE) g.row = first + at; }
            }
        } else if (c->role[p] == N_ASSIGN && c->rc[p] == t && (c->fold[p] & F_UNUSED)) {
            uint l = strip_groups(c, c->lc[p]), d = c->role[l] == N_ID && c->kind[l] != K_VA ? c->use[l] : NONE;
            if (!bits_of(c, l)) g.row = d == NONE ? node_piece(c, n, l) : NONE;
            if (d != NONE && (c->dcl_kind[d] == D_VAR || c->dcl_kind[d] == D_PARAM) && is_scalar(c->ty[l]) && (c->dcl_var[d] & V_REG)) { uint v = var_row(c, n, d); if (!c->iv_frame[v]) g.row = c->iv_use[v]; }
        } else if (is_argument(c, t)) {
            uint after = c->role[p] == N_ARG && c->rc[p] == t, call = p, above = 0;
            for (; c->role[call] == N_ARG; call = c->parent[call]) above++;
            uint end = c->hi[call], child = n + 1 + c->seq_inst[end] - c->seq_inst[c->func_tok[c->in_fn[n]]];
            if (c->site[end]) {
                uint at = after ? c->aux[call] - above : 0, d;
                Params q = params_begin(c, c->dcl_type[c->fn_dcl[c->in_fn[child]]] - TY_REC);
                do d = params_next(c, &q); while (d != NONE && at--);
                uint v = d == NONE ? NONE : var_row(c, child, d);
                if (v != NONE && c->dcl_weight[d] && (c->dcl_var[d] & V_REG) && !c->iv_frame[v] && c->iv_use[v] == v) g.row = v;
            }
        }
        if (g.row != NONE) g.reg = c->iv_ext[g.row] ? 0 : c->iv_reg[g.row]; // storing it must extend it
        if (!g.reg && result) {
            uint s = c->in_slot[n] + c->sd[c->lo[t]];
            g.reg = c->fold[t] & F_XMM ? XMM + 2 + c->sd[c->lo[t]] : is_float(c->ty[t]) || s >= 7 ? 0 : slot_reg[s];
        }
        return g;
    }
    return g;
}
// The row of the variable or piece that node t of instance n just reads, or NONE.
static uint read_row(constant Ctx *c, uint n, uint t) {
    uint r = c->role[t];
    if ((r != N_ID && r != N_DOT) || c->kind[t] == K_VA || !(c->fold[t] & F_GONE) || !c->ld[t] || !is_scalar(c->ty[t]) || is_imm(c, t) || needs_code(value_type(c, t), c->conv[t])) return NONE;
    if (r == N_DOT) return node_piece(c, n, t);
    uint d = c->use[t];
    if ((c->dcl_kind[d] != D_VAR && c->dcl_kind[d] != D_PARAM) || !(c->dcl_var[d] & V_REG)) return NONE;
    uint v = var_row(c, n, d);
    return c->iv_frame[v] ? NONE : c->iv_use[v];
}
// Where a copy of the variable that node t reads goes: to the target of t, or if t is the left operand of an operator, to that of the
// operator, which starts with such a copy.
static Target copy_target(constant Ctx *c, uint n, uint t) {
    uint p = c->parent[t];
    return target_of(c, n, p != NONE && c->role[p] == N_BINARY && c->lc[p] == t && computes(c, p) ? p : t);
}
#define GPRS 7
#define XMMS 10 // xmm6 to xmm15
PASS(mem_flags, S_IVAR) { c->iv_mem[i] = c->iv_flag[i] != 0; }
PASS(cand_flag, S_IVAR) {
    uint n = c->iv_inst[i], obj = c->iv_obj[i];
    bool piece = i - c->in_var[n] >= c->fn_dcls[c->in_fn[n]], can = piece ? c->iv_ty[i] != TY_NONE && !c->iv_mem[obj] : (c->dcl_var[row_var(c, n, i)] & V_REG) && c->iv_use[i] == i && !c->iv_frame[i];
    c->iv_flag[i] = can && c->iv_weight[i] >= 3; // saving the register costs two instructions
}
// iv_self, which is free by now, becomes the first row of ITEM that copies another variable to this one.
PASS(copy_clear, S_IVAR) { c->iv_self[i] = NONE; }
PASS(copy_marks, S_ITEM) {
    uint t = c->it_tok[i], n = c->it_inst[i];
    if ((t & IT_AFTER) || c->nocode[t]) return;
    uint from = read_row(c, n, t);
    if (from == NONE) return;
    uint to = copy_target(c, n, t).row;
    if (to != NONE && to != from && c->iv_ext[to] <= c->iv_ext[from]) atomic_min(ATOMIC(c->iv_self[to]), i);
}
// Where is a value needed? From its first use, or from storing it as an argument, to its last use. If code may run again, from its
// declaration to the end of the function, of the block, or of the whole expression and the token after it.
PASS(cand_lives, S_CAND) {
    uint row = c->cd_row[i], n = c->iv_inst[row], f = c->in_fn[n], s = c->func_tok[f], e = c->match[s], base = c->in_item[n] - c->seq[s];
    bool piece = row - c->in_var[n] >= c->fn_dcls[f], temp = false;
    uint d = row_var(c, n, row), lo = s, hi = e;
    if (piece) { Owner w = owner_of_piece(c, row); d = w.d; temp = w.temp; }
    if (temp) {
        lo = c->hi[d];
        while (c->parent[d] != NONE) d = c->parent[d];
        hi = c->hi[d] + 1;
    } else if (c->dcl_kind[d] == D_VAR) {
        uint b = c->enc[c->dcl_tok[d]];
        if (c->kind[b] == '{') { lo = c->dcl_tok[d]; hi = c->match[b]; }
        else if (c->kind[b] == '(' && c->kind[b - 1] == K_FOR) { lo = c->dcl_tok[d]; hi = c->st_end[b - 1]; }
    }
    c->cd_host[i] = c->in_host[n];
    c->cd_lo[i] = base + c->seq[lo] - (lo == s && c->in_up[n] != NONE); // arguments are stored before the function starts
    if (c->iv_last[row] != NONE && (temp || c->dcl_kind[d] == D_VAR)) c->cd_lo[i] = c->iv_first[row];
    if (!piece && c->dcl_kind[d] == D_PARAM && c->in_up[n] != NONE) { // an argument may be computed where it goes
        uint up = c->in_up[n], call = c->in_call[n], a = argument(c, call, (c->dcl_loc[d] - 16) / 8 - by_address(c, c->ty[call]));
        if (!(c->fold[a] & F_GONE)) c->cd_lo[i] = c->in_item[up] + c->seq[c->hi[a]] - c->seq[c->func_tok[c->in_fn[up]]];
    }
    c->cd_hi[i] = c->iv_last[row] == NONE ? base + c->seq[hi] : max(c->cd_lo[i], c->iv_last[row]);
    c->cd_state[i] = 0;
    c->cd_from[i] = c->cd_to[i] = NONE;
    c->iv_flag[row] = i; // from here on
}
// A variable may share the register of the one it is a copy of, although both are needed during the copy, if that is the last use
// of the one and the first of the other. cd_from is then the row of the original, and cd_to that of a copy.
PASS(cand_copies, S_CAND) {
    uint row = c->cd_row[i], at = c->iv_self[row];
    if (at == NONE) return;
    uint t = c->it_tok[at], n = c->it_inst[at], from = read_row(c, n, t), j = c->iv_flag[from];
    if (j >= COUNT(c->st, S_CAND) || c->cd_row[j] != from || c->cd_host[j] != c->cd_host[i] || is_float(c->iv_ty[from]) != is_float(c->iv_ty[row])) return;
    Target g = copy_target(c, n, t);
    uint p = c->parent[g.t], first = p != NONE && c->role[p] == N_ASSIGN ? c->lo[p] : p == NONE ? c->lo[g.t] - 1 : c->lo[g.t];
    if (c->cd_lo[i] < c->in_item[g.n] + c->seq[first] - c->seq[c->func_tok[c->in_fn[g.n]]] || c->cd_hi[j] > use_end(c, n, t)) return;
    c->cd_from[i] = j;
    atomic_min(ATOMIC(c->cd_to[j]), i);
}
PASS(cand_range, S_CAND) {
    uint n = COUNT(c->st, S_CAND), host = c->cd_host[i], a = 0, b = i;
    while (a < b) { uint mid = (a + b) / 2; if (c->cd_host[mid] < host) a = mid + 1; else b = mid; }
    c->cd_first[i] = a;
    a = i; b = n;
    while (a < b) { uint mid = (a + b) / 2; if (c->cd_host[mid] <= host) a = mid + 1; else b = mid; }
    c->cd_end[i] = a;
}
// Registers go to the values used most, and values that are never needed at once may share one. Each waits until all others that
// come first and overlap with it are decided, so the result does not depend on the order of the rows. cd_state has the round in
// which it was decided, times 256, and 1 for memory or 2 plus the number of the register. Only the first values of a function
// are considered, so that huge functions stay fast.
#define MOST_CANDS 2048
PASS(cand_round, S_CAND) {
    if (c->cd_state[i]) return;
    uint first = c->cd_first[i], end = min(c->cd_end[i], first + MOST_CANDS), row = c->cd_row[i], weight = c->iv_weight[row], lo = c->cd_lo[i], hi = c->cd_hi[i], used = 0;
    bool x = is_float(c->iv_ty[row]), waits = false;
    uint wanted = 0, all = x ? XMMS : GPRS - min(c->hs_slots[c->cd_host[i]], (uint)GPRS), full = (1u << all) - 1;
    for (uint j = first; j < end && used != full; j++) {
        if (c->cd_lo[j] > hi || c->cd_hi[j] < lo || j == i) continue;
        uint other = c->cd_row[j], w = c->iv_weight[other], state = c->cd_state[j];
        if (w < weight || (w == weight && j > i) || is_float(c->iv_ty[other]) != x) continue;
        bool shares = c->cd_from[i] == j || c->cd_from[j] == i;
        if (!state || state >> 8 >= arg) waits = true;
        else if ((state & 255) > 1) *(shares ? &wanted : &used) |= 1u << ((state & 255) - 2);
    }
    if (i >= end || used == full) c->cd_state[i] = arg << 8 | 1;
    else if (!waits) {
        uint free = wanted & ~used ? wanted & ~used : ~used; // the lowest one
        c->cd_state[i] = arg << 8 | (2 + popcount((free & -free) - 1));
    }
}
PASS(cand_done, S_CAND) {
    uint state = c->cd_state[i] & 255, row = c->cd_row[i], f = c->cd_host[i];
    if (state < 2) return;
    bool x = is_float(c->iv_ty[row]);
    c->iv_reg[row] = x ? XMM + 4 + state : slot_reg[8 - state];
    atomic_max(x ? ATOMIC(c->fn_xmms[f]) : ATOMIC(c->fn_gprs[f]), state - 1);
}

// it_home is the register in which node t computes its value, if that is where the value goes anyway; else 0. in_home is that of an
// instance's result.
PASS(node_homes, S_ITEM) {
    uint t = c->it_tok[i], n = c->it_inst[i], home = 0;
    if (!(t & IT_AFTER) && !c->nocode[t] && c->role[t] > N_SEP && !(c->fold[t] & (F_GONE | F_FLAGS | F_JUMPS | F_UNUSED))) {
        uint r = c->role[t], as = c->conv[t] != TY_NONE ? c->conv[t] : value_type(c, t);
        if (r != N_GROUP && r != N_COLON && r != N_ARG && is_scalar(as)) {
            home = target_of(c, n, t).reg;
            if (home && is_float(as) != (home >= XMM)) home = 0;
        }
    }
    c->it_home[i] = home;
}
PASS(result_homes, S_INST) {
    uint up = c->in_up[i], call = c->in_call[i];
    c->in_home[i] = 0;
    if (up == NONE || !is_scalar(c->ty[call]) || (c->fold[call] & (F_UNUSED | F_GONE)) || needs_code(value_type(c, call), c->conv[call])) return;
    Target g = target_of(c, up, call);
    uint s = c->in_slot[up] + c->sd[c->lo[call]];
    bool x = is_float(c->ty[call]);
    if (!g.reg) g.reg = c->fold[call] & F_XMM ? XMM + 2 + c->sd[c->lo[call]] : x || s >= 7 ? 0 : slot_reg[s];
    c->in_home[i] = g.reg && x == (g.reg >= XMM) ? g.reg : 0;
}

// arg 0 measures each row's code into it_len, which is in the order of the code; arg 1 writes it. In between, for rows with jumps
// only, arg 2 finds those that can be short, and arg 3 measures again.
PASS(gen_code, arg > 1 ? S_JROW : S_ITEM) {
    if (arg > 1) i = c->jr_row[i];
    uint n = c->it_inst[i], f = c->in_fn[n], t = c->it_tok[i] & ~IT_AFTER, at = c->it_at[i];
    bool after = c->it_tok[i] & IT_AFTER, measure = arg == 0 || arg == 3;
    Out o = {arg == 1 ? c->out + HEADERS + c->link[L_CODE] - TEXT_RVA + c->off[at] : 0, 0, c->off[at], -(SAVED + c->hs_frame[c->in_host[n]] + 8), c,
        n, f, c->in_item[n] - c->seq[c->func_tok[f]], c->in_var[n] - c->fn_dcl[f], c->in_slot[n], c->in_up[n] == NONE, arg == 2, 0, c->it_brief[i]};
    if (!after) {
        if (!c->nocode[t]) emit_self(&o, t);
        // Loops start with their test, unless that is known to succeed.
        uint s = c->kind[t] == K_WHILE ? t : c->kind[t] == ';' && c->enc[t] != NONE && c->kind[c->enc[t]] == '(' ? c->enc[t] - 1 : NONE;
        if (s != NONE && tests_first(c, s) && (c->kind[s] == K_WHILE || c->aux[s] == t)) {
            uint root = c->eroot[test_end(c, s)];
            if (root != NONE && !always_true(c, root)) jump(&o, label(&o, t + 1));
        }
        if (measure) c->self_len[i] = o.n;
    }
    if (c->site[t] && !after) { uint call = innermost(c, t); emit_arguments(&o, call, o.slot + c->sd[c->lo[call]]); }
    else {
        for (uint x = innermost(c, t); x != NONE && c->hi[x] == t; x = c->parent[x]) {
            uint start = o.n;
            if (!c->nocode[x]) emit_node(&o, x);
            if (measure) c->exit_len[row_of(&o, x)] = o.n - start;
        }
    }
    if (arg == 2) c->it_brief[i] = o.brief;
    if (measure) c->it_len[at] = o.n;
    if (arg == 0) { c->it_tmp[i] = i; c->it_flag[i] = o.jumps != 0; }
}

// ---- Imports, strings and static data ----------------------------------------

static uint find_import(constant Ctx *c, uint t) {
    uint a = 0, b = IMPORT_COUNT, len = c->len[t];
    while (a < b) {
        uint mid = (a + b) / 2, at = import_at[mid], n = import_at[mid + 1] - at, i = 0;
        while (i < min(n, len) && (uchar)import_names[at + i] == c->src[c->pos[t] + i]) i++;
        if (i == n && i == len) return mid;
        bool less = i == n ? i < len : i < len && (uchar)import_names[at + i] < c->src[c->pos[t] + i];
        if (less) a = mid + 1; else b = mid;
    }
    return NONE;
}

ONCE(import_clear) {
    for (uint i = 0; i < IMPORT_COUNT; i++) c->imp_slot[i] = i == IMPORT_EXIT || i == IMPORT_GETMAINARGS ? 1 : NONE;
}
PASS(import_uses, S_TOK) {
    if (c->role[i] != N_ID) return;
    uint d = c->use[i];
    if (d == NONE || c->dcl_def[d] != NONE || (c->dcl_kind[d] != D_FUNC && c->dcl_kind[d] != D_VAR)) return;
    uint k = c->dcl_kind[d] == D_FUNC ? find_import(c, i) : NONE;
    if (k == NONE) { fail(c, i, E_UNDEFINED); return; }
    uint owner = owner_of(c, i);
    c->dcl_imp[d] = k;
    if (owner != NONE && is_live(c, owner)) c->imp_slot[k] = 1;
}
// Numbers the imports in use, grouped by DLL.
ONCE(import_layout) {
    uint n = 0, names = 0;
    for (uint dll = 0; dll < DLL_COUNT; dll++)
        for (uint i = 0; i < IMPORT_COUNT; i++) {
            if (import_dll[i] != dll || c->imp_slot[i] == NONE) continue;
            c->imp_slot[i] = n++;
            names += import_name_size(i);
        }
    c->link[L_IMPORTS] = n;
    c->link[L_IMPSIZE] = (IMPORT_NAMES(n) + names + DLL_NAMES_SIZE + 15) & ~15u;
}

inline bool live_string(constant Ctx *c, uint t) {
    if (c->role[t] != N_STR) return false;
    uint owner = owner_of(c, t);
    return owner != NONE && is_live(c, owner);
}
PASS(string_sizes, S_TOK) {
    uint n = 0;
    if (live_string(c, i)) {
        Chars s = chars_begin(c, i);
        uint ch;
        while (chars_next(c, &s, &ch)) n++;
        n = (s.size * (n + 1) + 3) & ~3u;
    } else n = pooled(c, i);
    c->t0[i] = n;
}
PASS(data_sizes, S_DCL) {
    uint data = 0, bss = 0;
    if (has_storage(c, i) && c->dcl_def[i] == i) {
        uint n = size_of(c, c->dcl_type[i]);
        if (n == UNKNOWN || c->dcl_type[i] == TY_VOID) { fail(c, c->dcl_name[i], E_INCOMPLETE); n = 0; }
        if (!is_live(c, i)) n = 0;
        n = (n + 15) & ~15u;
        if (n && c->dcl_align[i] > 16) n += c->dcl_align[i]; // room to move it
        *(c->kind[c->dcl_end[i]] == '=' ? &data : &bss) = n;
    }
    c->t_data[i] = data;
    c->t_bss[i] = bss;
}

static void write_value(global uchar *p, ulong v, uint n) { for (uint i = 0; i < n; i++) p[i] = (uchar)(v >> 8 * i); }

static void write_chars(constant Ctx *c, uint t, global uchar *p, uint room) {
    Chars s = chars_begin(c, t);
    uint ch, w = s.size;
    for (; room >= w && chars_next(c, &s, &ch); room -= w, p += w) write_value(p, ch, w);
}
PASS(write_strings, S_TOK) { // and floating-point constants
    global uchar *to = c->out + rdata_file(c) + c->link[L_STRS] - c->link[L_RDATA] + c->str_off[i];
    if (live_string(c, i)) write_chars(c, i, to, UINT_MAX); else write_value(to, c->cval[i], pooled(c, i));
}

// Places variables: dcl_loc becomes an address relative to the image.
PASS(data_places, S_DCL) {
    if (!has_storage(c, i) || c->dcl_def[i] != i) return;
    uint at = c->kind[c->dcl_end[i]] == '=' ? c->link[L_DATA] + c->dcl_data[i] : c->link[L_BSS] + c->dcl_bss[i], align = max(c->dcl_align[i], 1u);
    c->dcl_loc[i] = (at + align - 1) & ~(align - 1);
}
// Of several values for one place only the last counts: {[1] = 5, [1] = 6}. That takes a designator, so only objects with any
// are looked at. t_bss is 1 for those.
PASS(dup_clear, S_DCL) { c->t_bss[i] = 0; }
PASS(dup_objects, S_TOK) {
    if ((c->kind[i] != '[' && c->kind[i] != '.') || c->role[i] != N_SEP || !i || (c->kind[i - 1] != '{' && c->kind[i - 1] != ',' && c->kind[i - 1] != ']')) return;
    uint t = c->enc[i];
    if (t == NONE || c->kind[t] != '{' || c->bk[t] != B_INIT) return;
    while (t && c->enc[t] != NONE && (c->kind[t - 1] != '=' || c->eroot[t - 1] == NONE || c->role[t - 1] != N_SEP) && c->kind[c->enc[t]] == '{' && c->bk[c->enc[t]] == B_INIT) t = c->enc[t];
    if (t && c->kind[t - 1] == '=' && c->role[t - 1] == N_SEP && c->eroot[t - 1] != NONE) c->t_bss[c->eroot[t - 1]] = 1;
}
PASS(dup_flag, S_EXPR) {
    uint t = c->ex_tok[i], own = c->ini_own[t];
    c->ex_row[i] = i;
    c->ex_dup[i] = c->ini_ty[t] != NONE && !(own & SYM_STR) && has_storage(c, own) && is_live(c, own) && c->t_bss[own];
}
PASS(dup_key, S_DUP) { uint t = c->ex_tok[c->dup_ex[i]]; c->dup_key[i] = c->dcl_loc[c->ini_own[t]] + c->ini_off[t]; }
typedef struct { ulong from, to; uint t; } Place; // in bits
inline Place place_of(constant Ctx *c, uint i) {
    uint t = c->ex_tok[c->dup_ex[i]], bits = c->ini_bits[t];
    Place p = {8 * (ulong)c->dup_key[i] + (bits & 255), 0, t};
    p.to = p.from + (bits ? bits >> 8 : 8 * size_of(c, c->ini_ty[t]));
    return p;
}
// Rows are sorted by address, and in source order for each. Members of unions may overlap without starting together.
PASS(dup_drop, S_DUP) {
    Place p = place_of(c, i);
    bool drop = false;
    for (uint j = i + 1; !drop && j < COUNT(c->st, S_DUP) && 8 * (ulong)c->dup_key[j] < p.to; j++) {
        Place q = place_of(c, j);
        drop = q.t > p.t && q.from < p.to && p.from < q.to;
    }
    for (uint j = i, n = 0; !drop && j-- > 0 && n < 64 && c->dup_key[i] - c->dup_key[j] < 16; n++) {
        Place q = place_of(c, j);
        drop = q.t > p.t && q.from < p.to && p.from < q.to;
    }
    if (drop) c->ini_own[p.t] = SYM_STR; // write_data skips it
}
PASS(write_data, S_EXPR) {
    uint t = c->ex_tok[i], ty = c->ini_ty[t], own = c->ini_own[t];
    if (ty == NONE || (own & SYM_STR) || !has_storage(c, own) || !is_live(c, own)) return;
    global uchar *p = c->out + data_file(c) + c->dcl_loc[own] - c->link[L_DATA] + c->ini_off[t];
    if (rec_kind(c, ty) == R_ARRAY) { write_chars(c, strip_groups(c, t), p, size_of(c, ty)); return; }
    ulong v = c->cval[t];
    if (c->cst[t] == C_ADDR) {
        uint s = c->csym[t];
        uint at = s & SYM_STR ? c->link[L_STRS] + c->str_off[s & ~SYM_STR]
                : c->dcl_kind[s] == D_FUNC ? c->link[L_CODE] + func_offset(c, s) : c->dcl_loc[c->dcl_def[s]];
        v += IMAGE_BASE + at;
    }
    uint bits = c->ini_bits[t], w = bits >> 8;
    if (bits) { // neighbours share these bytes
        v = (v & (w == 64 ? ~0UL : (1UL << w) - 1)) << (bits & 255);
        uint low = c->ini_off[t] & 3;
        global uint *word = (global uint *)(p - low);
        ulong first = v << 8 * low;
        uint last = low ? (uint)(v >> (64 - 8 * low)) : 0; // in packed structs a unit may start anywhere
        atomic_or(ATOMIC(word[0]), (uint)first);
        if (first >> 32) atomic_or(ATOMIC(word[1]), (uint)(first >> 32));
        if (last) atomic_or(ATOMIC(word[2]), last);
        return;
    }
    write_value(p, v, IS_PTR(ty) ? 8 : basic_size(ty));
}
