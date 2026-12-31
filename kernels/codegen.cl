// Instruction selection, x86-64 encoding, and the PE image.
#include "program.h"

enum { OP_SUB_RSP, OP_CALL, OP_MOV_ECX_EAX, OP_CALL_EXIT, OP_INT3, OP_MOV_EAX_IMM, OP_RET };
constant uint op_len[] = {4, 5, 2, 6, 1, 5, 1};

#define STUB 5     // instructions in the entry stub
#define PER_FUNC 2 // instructions per function

// ---- Image layout: headers, .text, .rdata -----------------------------------
#define HEADERS 0x200
#define FILE_ALIGN 0x200
#define PAGE 0x1000
#define TEXT_RVA 0x1000

inline uint align_up(uint x, uint a) { return (x + a - 1) & ~(a - 1); }
inline uint rdata_rva(uint code) { return TEXT_RVA + align_up(code, PAGE); }
inline uint rdata_file(uint code) { return HEADERS + align_up(code, FILE_ALIGN); }

// Offsets within .rdata
#define R_DIR 0    // two import directory entries
#define R_ILT 40   // lookup table: one entry and a terminator
#define R_IAT 56   // address table: the same shape
#define R_NAME 72  // hint and function name
#define R_DLL 80   // library name
#define R_SIZE 91

// ---- Instructions -----------------------------------------------------------

// Checks linkage and sizes the instruction table. Runs as one work-item.
kernel void gen_size(global uint *st, uint pass, global uint *link) {
    if (st[ST_STATE] != STATE_OK) return;
    if (link[K_ERRORS] == 0 && link[K_MAINS] != 1) link[K_ERROR] = link[K_MAINS] ? E_MANY_MAIN : E_NO_MAIN;
    if (link[K_ERRORS] || link[K_ERROR]) {
        st[ST_STATE] = STATE_SOURCE_ERROR;
        st[ST_PASS] = pass;
        return;
    }
    COUNT(st, S_INS) = STUB + PER_FUNC * COUNT(st, S_FUNC);
}

GROUP_KERNEL gen_ins(global const uint *st, global const uint *link, global const uint *func_value,
                     global ushort *op, global uint *imm, global uint *target, global uint *len) {
    uint i = item();
    if (i >= COUNT(st, S_INS)) return;
    uint o;
    imm[i] = 0;
    target[i] = 0xffffffff;
    if (i < STUB) {
        // main's result becomes the argument of exit().
        o = OP_SUB_RSP + i;
        if (o == OP_CALL) target[i] = STUB + PER_FUNC * link[K_MAIN];
    } else {
        uint f = (i - STUB) / PER_FUNC;
        o = OP_MOV_EAX_IMM + (i - STUB) % PER_FUNC;
        if (o == OP_MOV_EAX_IMM) imm[i] = func_value[f];
    }
    op[i] = o;
    len[i] = op_len[o];
}

inline void put(global uchar *p, ulong v, uint bytes) {
    for (uint i = 0; i < bytes; i++) p[i] = (uchar)(v >> (8 * i));
}

GROUP_KERNEL encode(global const uint *st, global const ushort *op, global const uint *imm,
                    global const uint *target, global const uint *off, global uchar *out) {
    uint i = item();
    if (i >= COUNT(st, S_INS)) return;
    global uchar *p = out + HEADERS + off[i];
    uint next = off[i] + op_len[op[i]];
    switch (op[i]) {
        case OP_SUB_RSP: put(p, 0x28ec8348, 4); break; // 32 bytes home space + alignment
        case OP_CALL: p[0] = 0xe8; put(p + 1, off[target[i]] - next, 4); break;
        case OP_MOV_ECX_EAX: put(p, 0xc189, 2); break;
        case OP_CALL_EXIT:
            put(p, 0x15ff, 2);
            put(p + 2, rdata_rva(COUNT(st, S_CODE)) + R_IAT - (TEXT_RVA + next), 4);
            break;
        case OP_INT3: p[0] = 0xcc; break;
        case OP_MOV_EAX_IMM: p[0] = 0xb8; put(p + 1, imm[i], 4); break;
        case OP_RET: p[0] = 0xc3; break;
    }
}

// ---- PE file ----------------------------------------------------------------

kernel void pe_size(global uint *st) {
    if (st[ST_STATE] == STATE_OK) COUNT(st, S_OUT) = rdata_file(COUNT(st, S_CODE)) + align_up(R_SIZE, FILE_ALIGN);
}

GROUP_KERNEL pe_clear(global const uint *st, global uchar *out) {
    // One work-item per 16 bytes; the image size is a multiple of 512.
    uint i = item();
    if (i * 16 < COUNT(st, S_OUT)) vstore16((uchar16)0, i, out);
}

inline void put_text(global uchar *p, constant const char *s) {
    for (uint i = 0; s[i]; i++) p[i] = s[i];
}

inline void section(global uchar *h, constant const char *name, uint size, uint rva, uint file, uint flags) {
    put_text(h, name);
    put(h + 8, size, 4);
    put(h + 12, rva, 4);
    put(h + 16, align_up(size, FILE_ALIGN), 4);
    put(h + 20, file, 4);
    put(h + 36, flags, 4);
}

kernel void pe_headers(global const uint *st, global uchar *out) {
    if (st[ST_STATE] != STATE_OK) return;
    uint code = COUNT(st, S_CODE), rva = rdata_rva(code), file = rdata_file(code);

    put_text(out, "MZ");
    put(out + 0x3c, 0x40, 4);
    global uchar *h = out + 0x40;
    put_text(h, "PE");
    put(h + 4, 0x8664, 2);   // x86-64
    put(h + 6, 2, 2);        // sections
    put(h + 20, 240, 2);     // optional header size
    put(h + 22, 0x22, 2);    // executable, large address aware
    h += 24;
    put(h, 0x20b, 2);        // PE32+
    put(h + 4, align_up(code, FILE_ALIGN), 4);
    put(h + 8, align_up(R_SIZE, FILE_ALIGN), 4);
    put(h + 16, TEXT_RVA, 4); // entry point: the stub is first
    put(h + 20, TEXT_RVA, 4);
    put(h + 24, 0x140000000UL, 8);
    put(h + 32, PAGE, 4);
    put(h + 36, FILE_ALIGN, 4);
    put(h + 40, 6, 2);       // OS version 6.0
    put(h + 48, 6, 2);       // subsystem version 6.0
    put(h + 56, rva + align_up(R_SIZE, PAGE), 4);
    put(h + 60, HEADERS, 4);
    put(h + 68, 3, 2);       // console
    put(h + 70, 0x8160, 2);  // ASLR, NX, terminal-server aware
    put(h + 72, 0x100000, 8); // stack reserve and commit, heap reserve and commit
    put(h + 80, 0x1000, 8);
    put(h + 88, 0x100000, 8);
    put(h + 96, 0x1000, 8);
    put(h + 108, 16, 4);     // data directories
    put(h + 120, rva + R_DIR, 4); // import directory
    put(h + 124, 40, 4);
    put(h + 208, rva + R_IAT, 4); // import address table
    put(h + 212, 16, 4);
    section(h + 240, ".text", code, TEXT_RVA, HEADERS, 0x60000020);
    section(h + 280, ".rdata", R_SIZE, rva, file, 0x40000040);

    global uchar *r = out + file;
    put(r + R_DIR, rva + R_ILT, 4);
    put(r + R_DIR + 12, rva + R_DLL, 4);
    put(r + R_DIR + 16, rva + R_IAT, 4);
    put(r + R_ILT, rva + R_NAME, 8);
    put(r + R_IAT, rva + R_NAME, 8);
    put_text(r + R_NAME + 2, "exit");
    put_text(r + R_DLL, "msvcrt.dll");
}
