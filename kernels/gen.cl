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

#define HEADERS 0x200
#define STUB 32 // entry code before the first function

enum { RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI, R8, R9 };
constant uchar slot_reg[7] = {3, 6, 7, 12, 13, 14, 15};
#define SAVED 56 // bytes of preserved registers below rbp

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
// Opcode with a register and [rbp + disp], or [base] when base is not rbp.
static void mem(Out *o, uint wide, uint op, uint reg, uint base, uint disp) {
    uint rex = 0x40 | wide << 3 | (reg >> 3) << 2 | base >> 3;
    if (rex != 0x40) b1(o, rex);
    if (op > 255) b1(o, op >> 8);
    b1(o, op & 255);
    b1(o, (base == RBP ? 0x80 : 0) | (reg & 7) << 3 | (base & 7));
    if (base == RBP) b4(o, disp);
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

// ---- Nodes -------------------------------------------------------------------

inline uint step_of(const Ctx *c, uint t) { return IS_PTR(t) ? size_of(c, t - PTR) : 1; }
inline bool direct_call(const Ctx *c, uint t) { // t is a function name being called
    uint p = c->parent[t], n = t;
    while (p != NONE && c->role[p] == N_GROUP) { n = p; p = c->parent[p]; }
    return p != NONE && c->role[p] == N_CALL && c->lc[p] == n && rec_kind(c, c->ty[t]) == R_FUNC;
}
inline uint func_offset(const Ctx *c, uint dcl) { return c->off[c->dcl_end[c->dcl_def[dcl]]]; }

static void emit_name(Out *o, uint t) {
    const Ctx *c = o->c;
    uint d = c->use[t];
    if (c->dcl_kind[d] == D_FUNC) {
        b3(o, 0x058d48); // lea rax, [rip + disp]
        b4(o, func_offset(c, d) - (o->at + o->n + 4));
    } else if (c->ld[t]) load(o, RAX, RBP, c->dcl_off[d], c->ty[t]);
    else mem(o, 1, 0x8d, RAX, RBP, c->dcl_off[d]);
}

static void emit_call(Out *o, uint t, uint s) {
    const Ctx *c = o->c;
    uint n = c->aux[t], fn = strip_groups(c, c->lc[t]);
    for (uint i = 4; i < n; i++) {
        get(o, RAX, s + 1 + i);
        b4(o, 0x24848948); // mov [rsp + disp32], rax
        b4(o, 8 * i);
    }
    for (uint i = 0; i < min(n, 4u); i++) get(o, i == 0 ? RCX : i == 1 ? RDX : i == 2 ? R8 : R9, s + 1 + i);
    if (direct_call(c, fn)) {
        b1(o, 0xe8);
        b4(o, func_offset(c, c->use[fn]) - (o->at + o->n + 4));
    } else {
        get(o, RAX, s);
        b2(o, 0xd0ff); // call rax
    }
}

static void emit_node(Out *o, uint t) {
    const Ctx *c = o->c;
    uint r = c->role[t], k = c->kind[t], ty = c->ty[t], conv = c->conv[t];
    uint s = c->sd[c->lo[t]], l = c->lc[t], x = c->rc[t];
    uint have = value_type(c, t);
    if (c->cst[t] && is_int(ty) && (is_atom(r) || r == N_SIZEOF) && r != N_GROUP) {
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
        case N_NEG: get(o, RAX, s); rr(o, is_wide(ty), 0xf7, 3, RAX); break;
        case N_NOT: get(o, RAX, s); rr(o, is_wide(ty), 0xf7, 2, RAX); break;
        case N_LNOT:
            get(o, RAX, s);
            test_rax(o, value_type(c, x));
            b3(o, 0xc0940f); // sete al
            b3(o, 0xc0b60f);
            break;
        case N_PREINC: case N_PREDEC: case N_POSTINC: case N_POSTDEC: {
            uint step = step_of(c, ty);
            if (r == N_PREDEC || r == N_POSTDEC) step = -step;
            get(o, R8, s);
            load(o, RAX, R8, 0, ty);
            if (r == N_POSTINC || r == N_POSTDEC) rr(o, 1, 0x89, RAX, RCX);
            b2(o, 0x0548); b4(o, step); // add rax, step
            convert_rax(o, TY_LLONG, ty);
            store(o, RAX, R8, 0, ty);
            if (r == N_POSTINC || r == N_POSTDEC) rr(o, 1, 0x89, RCX, RAX);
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
            get(o, RCX, s);
            get(o, RAX, s + 1);
            store(o, RAX, RCX, 0, ty);
            break;
        case N_OPASSIGN: {
            uint op = base_operator(k), b = value_type(c, x);
            uint as = IS_PTR(ty) ? ty : op == T_SHL || op == T_SHR ? promote(ty) : common_type(ty, b);
            get(o, R8, s);
            load(o, RAX, R8, 0, ty);
            convert_rax(o, ty, as);
            get(o, RCX, s + 1);
            if (IS_PTR(ty)) scale_rcx(o, size_of(c, ty - PTR));
            binary(o, op, as);
            convert_rax(o, as, ty);
            store(o, RAX, R8, 0, ty);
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
    uint size = SAVED + c->fn_locals[f] + 8 * spills + 8 * max(c->fn_args[f], 4u);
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

static void emit_self(Out *o, uint t) {
    const Ctx *c = o->c;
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
    uint root = c->eroot[t], before = root == NONE ? NONE : c->lo[root] - 1;
    uint type = root == NONE ? TY_NONE : value_type(c, root);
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
            jump(o, exit);
        } else if (c->kind[before] == '=' && c->role[before] == N_SEP) {
            uint d = c->eroot[before];
            get(o, RAX, 0);
            store(o, RAX, RBP, c->dcl_off[d], c->dcl_type[d]);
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
    else if (k == '[' && c->isdecl[i]) { from = i; to = c->match[i]; }
    else if (k == '(' && (c->pk[i] == P_TYPE || c->pk[i] == P_PARAMS)) { from = i + (c->role[i] != N_NONE); to = c->match[i]; } // a cast's node is its '('
    else if (k == '{' && (c->bk[i] == B_STRUCT || c->bk[i] == B_ENUM)) { from = i; to = c->match[i]; }
    else if (k == K_CASE) { from = i; for (to = i; !(c->kind[to] == ':' && c->lab[to]); to++) {} }
    if (from == NONE) return;
    atomic_inc(ATOMIC(c->t0[from]));
    atomic_dec(ATOMIC(c->t0[to + 1]));
}

PASS(quiet, S_TOK) { c->nocode[i] = c->nocode[i] + c->t0[i] != 0 || !in_function(c, i); }

// Net change of the slot stack at each token. A quiet token can still end a
// node that is not quiet, such as `sizeof x`.
PASS(slot_delta, S_TOK) {
    uint r = c->role[i];
    int d = 0;
    if (c->nocode[i]) r = N_NONE;
    if (r == N_LAND || r == N_LOR || r == N_COND || r == N_COLON || r == N_COMMA) d--;
    if (r == N_SEP && c->eroot[i] != NONE && c->kind[i] != '=') d--;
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
        if (size == UNKNOWN || c->dcl_type[i] == TY_VOID) { fail(c, c->dcl_name[i], E_TYPE); size = 0; }
        size = (size + 7) & ~7u;
    }
    c->dcl_size[i] = size;
}

static uint first_dcl(const Ctx *c, uint t) { // first row at or after token t
    uint a = 0, b = COUNT(c->st, S_DCL);
    while (a < b) { uint mid = (a + b) / 2; if (c->dcl_tok[mid] < t) a = mid + 1; else b = mid; }
    return a;
}

PASS(frames, S_FUNC) {
    uint t = c->func_tok[i], n = COUNT(c->st, S_DCL), a = first_dcl(c, t), b = first_dcl(c, c->match[t]);
    uint lo = a < n ? c->dcl_off[a] : 0, hi = b < n ? c->dcl_off[b] : COUNT(c->st, S_TMP);
    c->fn_base[i] = lo;
    c->fn_locals[i] = a < b ? hi - lo : 0;
    c->fn_slots[i] = 0;
    c->fn_args[i] = 0;
}
PASS(local_offsets, S_DCL) {
    if (c->dcl_size[i]) c->dcl_off[i] = -(SAVED + c->dcl_off[i] - c->fn_base[c->fn[c->dcl_tok[i]] - 1] + c->dcl_size[i]);
}
PASS(param_offsets, S_FUNC) {
    uint d = c->fn_dcl[i], k = 0;
    Params q = params_begin(c, c->dcl_type[d] - TY_REC);
    for (uint p = params_next(c, &q); p != NONE; p = params_next(c, &q)) {
        c->dcl_off[p] = 16 + 8 * k++;
        if (c->dcl_name[p] == NONE) fail(c, c->dcl_end[p], E_NAME);
    }
    if (q.variadic) fail(c, c->func_tok[i], E_UNSUPPORTED);
}
PASS(frame_needs, S_TOK) {
    if (c->nocode[i] || c->role[i] <= N_SEP) return;
    uint f = c->fn[i] - 1;
    if (c->sd[i] + 2 > 7) atomic_max(ATOMIC(c->fn_slots[f]), c->sd[i] + 2);
    if (c->role[i] == N_CALL && c->aux[i] > 4) atomic_max(ATOMIC(c->fn_args[f]), c->aux[i]);
    if (c->role[i] == N_ID && c->dcl_kind[c->use[i]] == D_FUNC && c->dcl_def[c->use[i]] == NONE) fail(c, i, E_UNDEFINED);
}

// arg 0 measures each token's code into t0; arg 1 writes it.
PASS(gen_code, S_TOK) {
    if (!arg) c->t0[i] = 0;
    if (!in_function(c, i)) return;
    uint f = c->fn[i] - (c->bk[i] != B_FUNC);
    Out o = {arg ? c->out + HEADERS + STUB + c->off[i] : 0, 0, c->off[i], -(SAVED + c->fn_locals[f] + 8), c};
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
