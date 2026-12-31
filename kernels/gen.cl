// x86-64 code generation.
//
// Code is laid out in token order. Token t emits its own code (statement
// tokens, `&&`, `?`...), then the code of every node that ends at t from the
// inside out, then the back-jumps of loops that end at t. The same functions
// run twice: first to measure, then to write.
//
// Expression temporaries form a stack of slots. The first seven live in
// registers that calls preserve, the rest in the frame.
#include "program.h"
#include "typing.h"
#include "imports.h"
#include "image.h"

enum { RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI, R8, R9 };
constant uchar slot_reg[7] = {3, 6, 7, 12, 13, 14, 15};
#define SAVED 56 // bytes of preserved registers below rbp

// True if node t is an argument of a call.
static bool is_argument(const Ctx *c, uint t) {
    uint p = c->parent[t];
    return p != NONE && c->role[t] != N_ARG && (c->role[p] == N_ARG || (c->role[p] == N_CALL && c->rc[p] == t));
}
// Struct arguments passed by address need a copy, unless the struct is itself temporary.
static bool copies_argument(const Ctx *c, uint t) {
    uint r = c->role[strip_groups(c, t)];
    return is_argument(c, t) && r != N_CALL && r != N_LITERAL && by_address(c, c->ty[t]);
}
// Size of the frame temporary that node t needs, a multiple of 8.
static uint temp_size(const Ctx *c, uint t) {
    uint r = c->role[t];
    if (r <= N_SEP || (r != N_LITERAL && !is_struct(c, c->ty[t]))) return 0;
    return r == N_LITERAL || r == N_CALL || copies_argument(c, t) ? (size_of(c, c->ty[t]) + 7) & ~7u : 0;
}

typedef struct {
    global uchar *p; // null while measuring
    uint n;          // bytes so far
    uint at;         // code offset of the first byte
    uint spill;      // frame offset of slot 7
    const Ctx *c;
} Out;

static void b1(Out *o, uint v) { if (o->p) o->p[o->n] = v; o->n++; }
static void b2(Out *o, uint v) { b1(o, v & 255); b1(o, (v >> 8) & 255); }
static void b3(Out *o, uint v) { b2(o, v); b1(o, (v >> 16) & 255); }
static void b4(Out *o, uint v) { b2(o, v); b2(o, v >> 16); }
static void b8(Out *o, ulong v) { b4(o, (uint)v); b4(o, (uint)(v >> 32)); }

// Opcode with two registers; wide selects 64 bits.
static void rr(Out *o, uint wide, uint op, uint reg, uint rm) {
    uint rex = 0x40 | wide << 3 | (reg >> 3) << 2 | rm >> 3;
    if (rex != 0x40) b1(o, rex);
    if (op > 255) b1(o, op >> 8);
    b1(o, op & 255);
    b1(o, 0xc0 | (reg & 7) << 3 | (rm & 7));
}
#define RIP 16 // as a base: disp is then a position relative to code offset 0
// Opcode with a register and [base + disp]. The base cannot be rsp or r12.
static void mem(Out *o, uint wide, uint op, uint reg, uint base, uint disp) {
    uint rex = 0x40 | wide << 3 | (reg >> 3) << 2 | (base >> 3 & 1);
    if (rex != 0x40) b1(o, rex);
    if (op > 255) b1(o, op >> 8);
    b1(o, op & 255);
    if (base == RIP) {
        b1(o, (reg & 7) << 3 | 5);
        b4(o, disp - (o->at + o->n + 4));
        return;
    }
    bool far = (base & 7) == RBP || disp;
    b1(o, (far ? 0x80 : 0) | (reg & 7) << 3 | (base & 7));
    if (far) b4(o, disp);
}

static void get(Out *o, uint reg, uint slot) {
    if (slot < 7) rr(o, 1, 0x8b, reg, slot_reg[slot]);
    else mem(o, 1, 0x8b, reg, RBP, o->spill - 8 * (slot - 7));
}
static void put(Out *o, uint slot, uint reg) {
    if (slot < 7) rr(o, 1, 0x89, reg, slot_reg[slot]);
    else mem(o, 1, 0x89, reg, RBP, o->spill - 8 * (slot - 7));
}

static void load(Out *o, uint reg, uint base, uint disp, uint type) {
    uint size = IS_PTR(type) ? 8 : basic_size(type), u = is_unsigned(type);
    uint op = size == 1 ? (u ? 0x0fb6 : 0x0fbe) : size == 2 ? (u ? 0x0fb7 : 0x0fbf) : 0x8b;
    mem(o, size == 8, op, reg, base, disp);
}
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

static void jump(Out *o, uint target) { b1(o, 0xe9); b4(o, target - (o->at + o->n + 4)); }
static void jump_if(Out *o, uint cc, uint target) { b1(o, 0x0f); b1(o, 0x80 | cc); b4(o, target - (o->at + o->n + 4)); }
#define CC_Z 4
#define CC_NZ 5

inline bool is_wide(uint t) { return IS_PTR(t) || (is_int(t) && basic_size(t) == 8); }

// ---- Labels ------------------------------------------------------------------

inline uint after_self(const Ctx *c, uint t) { return c->off[t] + c->self_len[t]; }

// Just before node t's own exit code, once its operands are done.
static uint node_exit(const Ctx *c, uint t) {
    uint p = c->hi[t], at = after_self(c, p);
    for (uint n = innermost(c, p); n != NONE; n = c->parent[n]) {
        if (n == t) break;
        at += c->exit_len[n];
    }
    return at;
}
inline bool jumps_back(const Ctx *c, uint s) {
    return c->kind[s] == K_FOR || (c->kind[s] == K_WHILE && c->aux[s] == NONE);
}
// Just after statement s.
static uint stmt_after(const Ctx *c, uint s) {
    uint p = c->st_end[s], at = after_self(c, p);
    for (uint x = c->end_in[p]; x != NONE; x = c->up[x]) {
        if (jumps_back(c, x)) at += 5;
        if (x == s) break;
    }
    return at;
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

static void test_rax(Out *o, uint type) { rr(o, is_wide(type), 0x85, RAX, RAX); }

static bool needs_code(uint from, uint to) {
    if (to == TY_NONE || to == TY_VOID || from == to) return false;
    if (to == TY_BOOL) return true;
    uint size = IS_PTR(to) ? 8 : basic_size(to), had = IS_PTR(from) ? 8 : basic_size(from);
    if (size == 4) return false;
    return size < 4 || had < 8;
}
static void convert_rax(Out *o, uint from, uint to) {
    if (!needs_code(from, to)) return;
    if (to == TY_BOOL) {
        test_rax(o, from);
        b3(o, 0xc0950f); // setne al
        b3(o, 0xc0b60f); // movzx eax, al
        return;
    }
    switch (IS_PTR(to) ? 8 : basic_size(to)) {
        case 1: b3(o, is_unsigned(to) ? 0xc0b60f : 0xc0be0f); break;
        case 2: b3(o, is_unsigned(to) ? 0xc0b70f : 0xc0bf0f); break;
        case 8:
            if (is_unsigned(from)) b2(o, 0xc089); // mov eax, eax
            else b3(o, 0xc06348);                 // movsxd rax, eax
    }
}

// rax = rax op rcx, for operands of type t.
static void binary(Out *o, uint op, uint t) {
    uint w = is_wide(t), u = is_unsigned(t), cc = 0;
    switch (op) {
        case '+': rr(o, w, 0x01, RCX, RAX); return;
        case '-': rr(o, w, 0x29, RCX, RAX); return;
        case '&': rr(o, w, 0x21, RCX, RAX); return;
        case '|': rr(o, w, 0x09, RCX, RAX); return;
        case '^': rr(o, w, 0x31, RCX, RAX); return;
        case '*': rr(o, w, 0x0faf, RAX, RCX); return;
        case '/': case '%':
            if (u) b2(o, 0xd231); // xor edx, edx
            else { if (w) b1(o, 0x48); b1(o, 0x99); } // cdq / cqo
            rr(o, w, 0xf7, u ? 6 : 7, RCX);
            if (op == '%') rr(o, 1, 0x89, RDX, RAX);
            return;
        case T_SHL: rr(o, w, 0xd3, 4, RAX); return;
        case T_SHR: rr(o, w, 0xd3, u ? 5 : 7, RAX); return;
        case T_EQ: cc = 0x94; break;
        case T_NE: cc = 0x95; break;
        case '<': cc = u ? 0x92 : 0x9c; break;
        case '>': cc = u ? 0x97 : 0x9f; break;
        case T_LE: cc = u ? 0x96 : 0x9e; break;
        case T_GE: cc = u ? 0x93 : 0x9d; break;
    }
    rr(o, w, 0x39, RCX, RAX);
    b1(o, 0x0f); b1(o, cc); b1(o, 0xc0);
    b3(o, 0xc0b60f);
}

static void scale_rcx(Out *o, uint size) {
    if (size == 1) return;
    b3(o, 0xc96948); // imul rcx, rcx, size
    b4(o, size);
}

inline void shift_imm(Out *o, uint how, uint reg, uint by) { if (by) { rr(o, 1, 0xc1, how, reg); b1(o, by); } }
#define SHL 4
#define SHR 5
#define SAR 7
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

// ---- Nodes -------------------------------------------------------------------

inline uint step_of(const Ctx *c, uint t) { return IS_PTR(t) ? size_of(c, t - PTR) : 1; }
inline bool direct_call(const Ctx *c, uint t) { // t is a function name being called
    uint p = c->parent[t], n = t;
    while (p != NONE && c->role[p] == N_GROUP) { n = p; p = c->parent[p]; }
    return p != NONE && c->role[p] == N_CALL && c->lc[p] == n && rec_kind(c, c->ty[t]) == R_FUNC;
}
// Positions relative to code offset 0.
static uint func_offset(const Ctx *c, uint dcl) {
    uint def = c->dcl_def[dcl];
    if (def != NONE) return c->off[c->dcl_end[def]];
    return -THUNK * (c->link[L_IMPORTS] - c->imp_slot[c->dcl_imp[dcl]]); // thunks end where code starts
}
static uint var_offset(const Ctx *c, uint dcl) { return c->dcl_loc[c->dcl_def[dcl]] - c->link[L_CODE]; }

static void emit_name(Out *o, uint t) {
    const Ctx *c = o->c;
    uint d = c->use[t];
    bool fixed = has_storage(c, d);
    if (c->dcl_kind[d] == D_FUNC) mem(o, 1, 0x8d, RAX, RIP, func_offset(c, d));
    else {
        uint base = fixed ? RIP : RBP, at = fixed ? var_offset(c, d) : c->dcl_loc[d];
        if (c->dcl_kind[d] == D_PARAM && by_address(c, c->dcl_type[d])) { mem(o, 1, 0x8b, RAX, base, at); return; }
        if (c->ld[t]) load(o, RAX, base, at, c->ty[t]);
        else mem(o, 1, 0x8d, RAX, base, at);
    }
}

// Frame offset of the temporary object that node t owns.
static uint temp_offset(const Ctx *c, uint t) {
    uint f = c->fn[t] - 1;
    return -(SAVED + c->fn_locals[f] + c->tmp_off[t] - c->tmp_off[c->func_tok[f]] + temp_size(c, t));
}

static void emit_call(Out *o, uint t, uint s) {
    const Ctx *c = o->c;
    uint n = c->aux[t], fn = strip_groups(c, c->lc[t]), hidden = by_address(c, c->ty[t]);
    if (hidden) mem(o, 1, 0x8d, RCX, RBP, temp_offset(c, t)); // where to put the result
    for (uint i = 0; i < n; i++) {
        uint k = i + hidden;
        if (k < 4) { get(o, k == 0 ? RCX : k == 1 ? RDX : k == 2 ? R8 : R9, s + 1 + i); continue; }
        get(o, RAX, s + 1 + i);
        b4(o, 0x24848948); // mov [rsp + disp32], rax
        b4(o, 8 * k);
    }
    if (direct_call(c, fn)) {
        b1(o, 0xe8);
        b4(o, func_offset(c, c->use[fn]) - (o->at + o->n + 4));
    } else {
        get(o, RAX, s);
        b2(o, 0xd0ff); // call rax
    }
    if (!hidden && is_struct(c, c->ty[t])) { // a small struct came back in rax
        mem(o, 1, 0x89, RAX, RBP, temp_offset(c, t));
        mem(o, 1, 0x8d, RAX, RBP, temp_offset(c, t));
    }
}

static void emit_node(Out *o, uint t) {
    const Ctx *c = o->c;
    uint r = c->role[t], k = c->kind[t], ty = c->ty[t], conv = c->conv[t];
    uint s = c->sd[c->lo[t]], l = c->lc[t], x = c->rc[t];
    uint have = value_type(c, t);
    if (is_num(c, t) && is_int(ty) && (is_atom(r) || r == N_SIZEOF) && r != N_GROUP) {
        uint reg = s < 7 ? slot_reg[s] : RAX;
        load_imm(o, reg, c->cval[t]); // already converted if the target is an integer
        if (s >= 7) put(o, s, RAX);
        return;
    }
    bool in_rax = true;
    switch (r) {
        case N_ID:
            if (direct_call(c, t)) return;
            emit_name(o, t);
            break;
        case N_STR: mem(o, 1, 0x8d, RAX, RIP, c->link[L_STRS] + c->str_off[t] - c->link[L_CODE]); break;
        case N_LITERAL: {
            uint at = temp_offset(c, t);
            if (c->ld[t]) load(o, RAX, RBP, at, ty);
            else mem(o, 1, 0x8d, RAX, RBP, at);
            break;
        }
        case N_DEREF:
            if (!c->ld[t]) { in_rax = false; break; }
            get(o, RAX, s);
            load(o, RAX, RAX, 0, ty);
            break;
        case N_INDEX: {
            bool swapped = !IS_PTR(value_type(c, l));
            get(o, RAX, s + swapped);
            get(o, RCX, s + !swapped);
            scale_rcx(o, size_of(c, ty));
            rr(o, 1, 0x01, RCX, RAX);
            if (c->ld[t]) load(o, RAX, RAX, 0, ty);
            break;
        }
        case N_DOT: case N_ARROW: {
            uint d = c->use[t + 1];
            get(o, RAX, s);
            if (c->ld[t]) load_part(o, RAX, c->dcl_off[d], ty, c->dcl_bits[d]);
            else if (c->dcl_off[d]) mem(o, 1, 0x8d, RAX, RAX, c->dcl_off[d]);
            break;
        }
        case N_NEG: get(o, RAX, s); rr(o, is_wide(ty), 0xf7, 3, RAX); break;
        case N_NOT: get(o, RAX, s); rr(o, is_wide(ty), 0xf7, 2, RAX); break;
        case N_LNOT:
            get(o, RAX, s);
            test_rax(o, value_type(c, x));
            b3(o, 0xc0940f); // sete al
            b3(o, 0xc0b60f);
            break;
        case N_PREINC: case N_PREDEC: case N_POSTINC: case N_POSTDEC: {
            uint step = step_of(c, ty), bits = bits_of(c, x == NONE ? l : x);
            if (r == N_PREDEC || r == N_POSTDEC) step = -step;
            get(o, R8, s);
            load_part(o, R8, 0, ty, bits);
            if (r == N_POSTINC || r == N_POSTDEC) put(o, s, RAX);
            b2(o, 0x0548); b4(o, step); // add rax, step
            convert_rax(o, TY_LLONG, ty);
            store_part(o, R8, 0, ty, bits);
            if (r == N_POSTINC || r == N_POSTDEC) in_rax = false;
            break;
        }
        case N_BINARY: {
            uint a = value_type(c, l), b = value_type(c, x);
            get(o, RAX, s);
            get(o, RCX, s + 1);
            if (IS_PTR(a) && IS_PTR(b) && k == '-') {
                binary(o, '-', a);
                load_imm(o, RCX, size_of(c, a - PTR));
                binary(o, '/', TY_LLONG);
            } else if (IS_PTR(ty)) {
                if (IS_PTR(b)) rr(o, 1, 0x87, RCX, RAX); // xchg: pointer into rax
                scale_rcx(o, size_of(c, ty - PTR));
                binary(o, k, ty);
            } else binary(o, k, c->conv[l] != TY_NONE ? c->conv[l] : a);
            break;
        }
        case N_ASSIGN:
            get(o, RAX, s + 1);
            if (is_struct(c, ty)) {
                get(o, RCX, s);
                copy(o, size_of(c, ty));
                in_rax = false; // the value is the left side's address
                break;
            }
            get(o, R8, s);
            store_part(o, R8, 0, ty, bits_of(c, l));
            break;
        case N_OPASSIGN: {
            uint op = base_operator(k), b = value_type(c, x);
            uint as = IS_PTR(ty) ? ty : op == T_SHL || op == T_SHR ? promote(ty) : common_type(ty, b);
            get(o, R8, s);
            load_part(o, R8, 0, ty, bits_of(c, l));
            convert_rax(o, ty, as);
            get(o, RCX, s + 1);
            if (IS_PTR(ty)) scale_rcx(o, size_of(c, ty - PTR));
            binary(o, op, as);
            convert_rax(o, as, ty);
            store_part(o, R8, 0, ty, bits_of(c, l));
            break;
        }
        case N_CALL: emit_call(o, t, s); break;
        case N_LAND: case N_LOR: // a short circuit arrives here with 0 or 1
            get(o, RAX, s);
            test_rax(o, value_type(c, x));
            b3(o, 0xc0950f);
            b3(o, 0xc0b60f);
            break;
        case N_COLON: case N_ARG: return;
        default: in_rax = false; // the operand's value is already in the slot
    }
    if (is_struct(c, ty) && is_argument(c, t)) {
        if (!in_rax) get(o, RAX, s);
        in_rax = true;
        if (!by_address(c, ty)) load(o, RAX, RAX, 0, unsigned_of_size(size_of(c, ty)));
        else if (copies_argument(c, t)) {
            uint at = temp_offset(c, t);
            mem(o, 1, 0x8d, RCX, RBP, at);
            copy(o, size_of(c, ty));
            mem(o, 1, 0x8d, RAX, RBP, at);
        }
    }
    if (!needs_code(have, conv)) conv = TY_NONE;
    if (!in_rax && conv == TY_NONE) return;
    if (!in_rax) get(o, RAX, s);
    if (conv != TY_NONE) convert_rax(o, have, conv);
    put(o, s, RAX);
}

// ---- Statement tokens and short-circuit operators -----------------------------

inline bool returns_zero(const Ctx *c, uint f) { return c->fn_dcl[f] == c->link[L_MAIN]; }

static void prologue(Out *o, uint f) {
    const Ctx *c = o->c;
    uint spills = c->fn_slots[f] > 7 ? c->fn_slots[f] - 7 : 0;
    uint size = SAVED + c->fn_locals[f] + c->fn_temps[f] + 8 * spills + 8 * max(c->fn_args[f], 4u);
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
    for (uint i = 0; i < 7; i++) mem(o, 1, 0x89, slot_reg[i], RBP, -8 * (i + 1));
    mem(o, 1, 0x89, RCX, RBP, 16);
    mem(o, 1, 0x89, RDX, RBP, 24);
    mem(o, 1, 0x89, R8, RBP, 32);
    mem(o, 1, 0x89, R9, RBP, 40);
}
static void epilogue(Out *o, uint f) {
    if (returns_zero(o->c, f)) b2(o, 0xc031); // main returns 0 by default
    for (uint i = 0; i < 7; i++) mem(o, 1, 0x8b, slot_reg[i], RBP, -8 * (i + 1));
    b2(o, 0xc3c9); // leave; ret
}

// Tests slot 0 and jumps if it is zero (or nonzero).
static void branch(Out *o, uint slot, uint type, uint cc, uint target) {
    get(o, RAX, slot);
    test_rax(o, type);
    jump_if(o, cc, target);
}

inline uint object_offset(const Ctx *c, uint own) { return own & SYM_STR ? temp_offset(c, own & ~SYM_STR) : c->dcl_loc[own]; }

// Stores the value of an initialising expression in its object.
static void emit_init(Out *o, uint root) {
    const Ctx *c = o->c;
    uint ty = c->ini_ty[root], at = object_offset(c, c->ini_own[root]) + c->ini_off[root];
    get(o, RAX, c->sd[c->lo[root]]);
    if (is_scalar(ty)) { store_part(o, RBP, at, ty, c->ini_bits[root]); return; }
    uint n = size_of(c, ty);
    if (rec_kind(c, ty) == R_ARRAY) n = min(n, size_of(c, c->ty[strip_groups(c, root)]));
    mem(o, 1, 0x8d, RCX, RBP, at);
    copy(o, n);
}

static void emit_self(Out *o, uint t) {
    const Ctx *c = o->c;
    if (c->kind[t] == '{' && c->bk[t] == B_INIT && c->kind[t - 1] == ')') { // compound literal
        uint n = c->match[t - 1];
        clear(o, temp_offset(c, n), size_of(c, c->ty[n]));
        return;
    }
    uint value = c->eroot[t];
    if (value != NONE && c->kind[t] != '=' && c->ini_ty[value] != NONE) {
        if (!c->nocode[value]) emit_init(o, value);
        return;
    }
    uint k = c->kind[t], r = c->role[t], f = c->fn[t] - 1;
    if (r == N_LAND || r == N_LOR) {
        uint s = c->sd[c->lo[t]];
        get(o, RAX, s);
        test_rax(o, value_type(c, c->lc[t]));
        b3(o, 0xc0950f); // setne al, movzx, and mov leave the flags alone
        b3(o, 0xc0b60f);
        put(o, s, RAX);
        jump_if(o, r == N_LAND ? CC_Z : CC_NZ, node_exit(c, t));
        return;
    }
    if (r == N_COND) { branch(o, c->sd[c->lo[t]], value_type(c, c->lc[t]), CC_Z, after_self(c, c->rc[t])); return; }
    if (r == N_COLON) { jump(o, node_exit(c, c->parent[t])); return; }
    if (r != N_SEP) return;
    uint root = c->eroot[t], before = root == NONE || k == '=' ? NONE : c->lo[root] - 1;
    uint type = root == NONE || k == '=' ? TY_NONE : value_type(c, root);
    if (k == ')') { // of a control statement
        uint s = c->match[t] - 1;
        if (c->kind[s] == K_FOR) jump(o, after_self(c, c->aux[s]));
        else if (c->kind[s] == K_IF) branch(o, 0, type, CC_Z, c->aux[s] == NONE ? stmt_after(c, s) : after_self(c, c->aux[s]));
        else if (c->kind[s] == K_WHILE) {
            if (c->aux[s] == NONE) branch(o, 0, type, CC_Z, stmt_after(c, s));
            else branch(o, 0, type, CC_NZ, c->off[c->aux[s]]);
        }
        return;
    }
    if (k == '=') {
        if (root == NONE) return;
        // Here eroot is the declaration. Clear objects that are filled piece by piece.
        uint ty = c->dcl_type[root];
        if (c->kind[t + 1] == '{' || rec_kind(c, ty) == R_ARRAY) clear(o, c->dcl_loc[root], size_of(c, ty));
        return;
    }
    if (k == ';' || k == ',') {
        uint e = c->enc[t];
        if (k == ';' && e != NONE && c->kind[e] == '(') {
            uint s = e - 1;
            if (c->aux2[s] == t) { // after the condition of a for
                if (root != NONE) branch(o, 0, type, CC_Z, stmt_after(c, s));
                jump(o, after_self(c, c->match[e]));
                return;
            }
        }
        uint exit = c->off[c->match[c->func_tok[f]]] + (returns_zero(c, f) ? 2 : 0);
        if (c->kind[t - 1] == K_RETURN) { jump(o, exit); return; }
        if (root == NONE) return;
        if (c->kind[before] == K_RETURN) {
            get(o, RAX, 0);
            if (is_struct(c, type)) {
                uint n = size_of(c, type);
                if (by_address(c, type)) {
                    mem(o, 1, 0x8b, RCX, RBP, 16); // the caller's hidden argument
                    copy(o, n);
                    mem(o, 1, 0x8b, RAX, RBP, 16);
                } else load(o, RAX, RAX, 0, unsigned_of_size(n));
            }
            jump(o, exit);
        }
        return;
    }
    switch (k) {
        case '{': if (c->bk[t] == B_FUNC) prologue(o, f + 1); break;
        case '}': if (c->bk[c->match[t]] == B_FUNC) epilogue(o, f); break;
        case K_ELSE: jump(o, stmt_after(c, c->aux[t])); break;
        case K_BREAK: jump(o, stmt_after(c, c->aux[t])); break;
        case K_CONTINUE: {
            uint s = c->aux[t];
            jump(o, c->kind[s] == K_FOR ? after_self(c, c->aux2[s]) : c->kind[s] == K_DO ? c->off[c->aux[s]] : c->off[s]);
        }
    }
}

// ---- Passes ------------------------------------------------------------------

static bool in_function(const Ctx *c, uint t) {
    uint f = c->fn[t] + (c->bk[t] == B_FUNC);
    return f && t <= c->match[c->func_tok[f - 1]];
}

PASS(quiet_clear, S_TOK) { c->t0[i] = 0; }
// Marks ranges that are read by the compiler but produce no code.
PASS(quiet_ranges, S_TOK) {
    uint k = c->kind[i], from = NONE, to = 0;
    if (c->role[i] == N_SIZEOF) { from = i + 1; to = c->hi[i]; }
    else if (k == '[' && (c->isdecl[i] || c->role[i] == N_SEP)) { from = i; to = c->match[i]; }
    else if (k == '(' && (c->pk[i] == P_TYPE || c->pk[i] == P_PARAMS)) { from = i + (c->role[i] != N_NONE); to = c->match[i]; } // a cast's node is its '('
    else if (k == '{' && (c->bk[i] == B_STRUCT || c->bk[i] == B_ENUM)) { from = i; to = c->match[i]; }
    else if (k == K_CASE) { from = i; for (to = i; !(c->kind[to] == ':' && c->lab[to]); to++) {} }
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
    if (r == N_LAND || r == N_LOR || r == N_COND || r == N_COLON || r == N_COMMA) d--;
    if (!c->nocode[i] && (r == N_SEP || c->kind[i] == '}') && c->eroot[i] != NONE && c->kind[i] != '=' && !c->nocode[c->eroot[i]]) d--;
    for (uint n = innermost(c, i); n != NONE && c->hi[n] == i; n = c->parent[n]) {
        uint q = c->role[n];
        if (c->nocode[n]) continue;
        if ((is_atom(q) && q != N_GROUP)) d++;
        else if (q == N_SIZEOF) d++; // its operand is quiet
        else if (q == N_INDEX || q == N_BINARY || q == N_ASSIGN || q == N_OPASSIGN) d--;
        else if (q == N_CALL) d -= c->aux[n];
    }
    c->t1[i] = d;
}

PASS(local_size, S_DCL) {
    uint k = c->dcl_kind[i], size = 0;
    if (k == D_VAR && !has_storage(c, i)) {
        size = size_of(c, c->dcl_type[i]);
        if (size == UNKNOWN || c->dcl_type[i] == TY_VOID) { fail(c, c->dcl_name[i], E_INCOMPLETE); size = 0; }
        size = (size + 7) & ~7u;
    }
    c->dcl_size[i] = size;
}
PASS(temps, S_TOK) { c->t0[i] = c->nocode[i] ? 0 : temp_size(c, i); }

PASS(frames, S_FUNC) {
    uint t = c->func_tok[i], n = COUNT(c->st, S_DCL), a = first_dcl(c, t), b = first_dcl(c, c->match[t]);
    uint lo = a < n ? c->dcl_loc[a] : 0, hi = b < n ? c->dcl_loc[b] : COUNT(c->st, S_TMP);
    c->fn_base[i] = lo;
    c->fn_locals[i] = a < b ? hi - lo : 0;
    c->fn_temps[i] = c->tmp_off[c->match[t]] - c->tmp_off[t];
    c->fn_slots[i] = 0;
    c->fn_args[i] = 0;
}
PASS(local_offsets, S_DCL) {
    if (c->dcl_size[i]) c->dcl_loc[i] = -(SAVED + c->dcl_loc[i] - c->fn_base[c->fn[c->dcl_tok[i]] - 1] + c->dcl_size[i]);
}
PASS(param_offsets, S_FUNC) {
    uint d = c->fn_dcl[i], k = by_address(c, c->ty_child[c->dcl_type[c->fn_dcl[i]] - TY_REC]);
    Params q = params_begin(c, c->dcl_type[d] - TY_REC);
    for (uint p = params_next(c, &q); p != NONE; p = params_next(c, &q)) {
        c->dcl_loc[p] = 16 + 8 * k++;
        if (c->dcl_name[p] == NONE) fail(c, c->dcl_end[p], E_NAME);
    }
    if (q.variadic) fail(c, c->func_tok[i], E_UNSUPPORTED);
}
PASS(frame_needs, S_TOK) {
    if (c->nocode[i] || c->role[i] <= N_SEP) return;
    uint f = c->fn[i] - 1;
    if (c->sd[i] + 2 > 7) atomic_max(ATOMIC(c->fn_slots[f]), c->sd[i] + 2);
    if (c->role[i] == N_CALL) atomic_max(ATOMIC(c->fn_args[f]), c->aux[i] + by_address(c, c->ty[i]));
}

// arg 0 measures each token's code into t0; arg 1 writes it.
PASS(gen_code, S_TOK) {
    if (!arg) c->t0[i] = 0;
    if (!in_function(c, i)) return;
    uint f = c->fn[i] - (c->bk[i] != B_FUNC);
    Out o = {arg ? c->out + HEADERS + c->link[L_CODE] - TEXT_RVA + c->off[i] : 0, 0, c->off[i], -(SAVED + c->fn_locals[f] + c->fn_temps[f] + 8), c};
    if (!c->nocode[i]) emit_self(&o, i);
    if (!arg) c->self_len[i] = o.n;
    for (uint n = innermost(c, i); n != NONE && c->hi[n] == i; n = c->parent[n]) {
        uint start = o.n;
        if (!c->nocode[n]) emit_node(&o, n);
        if (!arg) c->exit_len[n] = o.n - start;
    }
    uint e = c->role[i] == N_SEP ? c->end_in[i] : NONE;
    for (uint s = e; s != NONE && c->st_end[s] == i; s = c->up[s])
        if (jumps_back(c, s)) jump(&o, c->kind[s] == K_FOR ? after_self(c, c->aux2[s]) : c->off[s]);
    if (!arg) c->t0[i] = o.n;
}

// ---- Imports, strings and static data ----------------------------------------

static uint find_import(const Ctx *c, uint t) {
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
    c->dcl_imp[d] = k;
    c->imp_slot[k] = 1;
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

PASS(string_sizes, S_TOK) {
    uint n = 0;
    if (c->role[i] == N_STR) {
        Chars s = chars_begin(c, i);
        uint ch;
        while (chars_next(c, &s, &ch)) n++;
        n = s.wide ? 2 * n + 2 : (n + 2) & ~1u;
    }
    c->t0[i] = n;
}
PASS(data_sizes, S_DCL) {
    uint data = 0, bss = 0;
    if (has_storage(c, i) && c->dcl_def[i] == i) {
        uint n = size_of(c, c->dcl_type[i]);
        if (n == UNKNOWN || c->dcl_type[i] == TY_VOID) { fail(c, c->dcl_name[i], E_INCOMPLETE); n = 0; }
        n = (n + 15) & ~15u;
        *(c->kind[c->dcl_end[i]] == '=' ? &data : &bss) = n;
    }
    c->t_data[i] = data;
    c->t_bss[i] = bss;
}

static void write_value(global uchar *p, ulong v, uint n) { for (uint i = 0; i < n; i++) p[i] = (uchar)(v >> 8 * i); }

static void write_chars(const Ctx *c, uint t, global uchar *p, uint room) {
    Chars s = chars_begin(c, t);
    uint ch, w = s.wide ? 2 : 1;
    for (; room >= w && chars_next(c, &s, &ch); room -= w, p += w) write_value(p, ch, w);
}
PASS(write_strings, S_TOK) {
    if (c->role[i] == N_STR) write_chars(c, i, c->out + rdata_file(c) + c->link[L_STRS] - c->link[L_RDATA] + c->str_off[i], UINT_MAX);
}

// Places variables: dcl_loc becomes an address relative to the image.
PASS(data_places, S_DCL) {
    if (has_storage(c, i) && c->dcl_def[i] == i)
        c->dcl_loc[i] = c->kind[c->dcl_end[i]] == '=' ? c->link[L_DATA] + c->dcl_data[i] : c->link[L_BSS] + c->dcl_bss[i];
}
PASS(write_data, S_EXPR) {
    uint t = c->ex_tok[i], ty = c->ini_ty[t], own = c->ini_own[t];
    if (ty == NONE || (own & SYM_STR) || !has_storage(c, own)) return;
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
        atomic_or(ATOMIC(word[0]), (uint)first);
        if (basic_size(ty) == 8) atomic_or(ATOMIC(word[1]), (uint)(first >> 32));
        return;
    }
    write_value(p, v, IS_PTR(ty) ? 8 : basic_size(ty));
}
