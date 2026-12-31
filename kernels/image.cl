// The PE executable file: headers, .text, .rdata.
#include "program.h"

#define HEADERS 0x200
#define STUB 32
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

inline void put(global uchar *p, ulong v, uint bytes) {
    for (uint i = 0; i < bytes; i++) p[i] = (uchar)(v >> (8 * i));
}
inline void put_text(global uchar *p, constant const char *s) {
    for (uint i = 0; s[i]; i++) p[i] = s[i];
}

ONCE(image_size) {
    COUNT(c->st, S_CODE) += STUB;
    COUNT(c->st, S_OUT) = rdata_file(COUNT(c->st, S_CODE)) + align_up(R_SIZE, FILE_ALIGN);
}

PASS(image_clear, S_OUT) {
    // One work-item per 16 bytes; the image size is a multiple of 512.
    if (i * 16 < COUNT(c->st, S_OUT)) vstore16((uchar16)0, i, c->out);
}

inline void section(global uchar *h, constant const char *name, uint size, uint rva, uint file, uint flags) {
    put_text(h, name);
    put(h + 8, size, 4);
    put(h + 12, rva, 4);
    put(h + 16, align_up(size, FILE_ALIGN), 4);
    put(h + 20, file, 4);
    put(h + 36, flags, 4);
}

ONCE(image_headers) {
    global uchar *out = c->out;
    uint code = COUNT(c->st, S_CODE), rva = rdata_rva(code), file = rdata_file(code);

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

    // Entry code: exit(main());
    global uchar *t = out + HEADERS;
    uint entry = c->off[c->dcl_end[c->link[L_MAIN]]] + STUB;
    put(t, 0x28ec8348, 4);  // sub rsp, 40
    t[4] = 0xe8;            // call main
    put(t + 5, entry - 9, 4);
    put(t + 9, 0xc189, 2);  // mov ecx, eax
    put(t + 11, 0x15ff, 2); // call [exit]
    put(t + 13, rva + R_IAT - (TEXT_RVA + 17), 4);
    t[17] = 0xcc;
}
