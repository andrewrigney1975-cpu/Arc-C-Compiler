// The executable file around the generated code. See image.h for the layout.
#include "program.h"
#include "imports.h"
#include "image.h"

inline void put(global uchar *p, ulong v, uint bytes) {
    for (uint i = 0; i < bytes; i++) p[i] = (uchar)(v >> (8 * i));
}
inline void put_text(global uchar *p, constant const char *s) {
    for (uint i = 0; s[i]; i++) p[i] = s[i];
}

ONCE(image_layout) {
    global uint *l = c->link;
    l[L_CODE] = TEXT_RVA + STUB + THUNK * l[L_IMPORTS];
    l[L_RDATA] = TEXT_RVA + align_up(text_size(c), PAGE);
    l[L_STRS] = l[L_RDATA] + l[L_IMPSIZE];
    l[L_DATA] = l[L_RDATA] + align_up(rdata_size(c), PAGE);
    l[L_BSS] = l[L_DATA] + COUNT(c->st, S_DATA);
    l[L_END] = l[L_BSS] + align_up(COUNT(c->st, S_BSS) + 1, PAGE);
    COUNT(c->st, S_OUT) = data_file(c) + align_up(COUNT(c->st, S_DATA), FILE_ALIGN);
}

PASS(image_clear, S_OUT) {
    // One work-item per 16 bytes; the image size is a multiple of 512.
    if (i * 16 < COUNT(c->st, S_OUT)) vstore16((uchar16)0, i, c->out);
}

inline void section(global uchar *h, constant const char *name, uint size, uint raw, uint rva, uint file, uint flags) {
    put_text(h, name);
    put(h + 8, size, 4);
    put(h + 12, rva, 4);
    put(h + 16, align_up(raw, FILE_ALIGN), 4);
    put(h + 20, raw ? file : 0, 4);
    put(h + 36, flags, 4);
}

ONCE(image_headers) {
    global uchar *out = c->out;
    global uint *l = c->link;
    uint text = text_size(c), rdata = rdata_size(c), data = COUNT(c->st, S_DATA), n = l[L_IMPORTS], rva = l[L_RDATA];

    put_text(out, "MZ");
    put(out + 0x3c, 0x40, 4);
    global uchar *h = out + 0x40;
    put_text(h, "PE");
    put(h + 4, 0x8664, 2);   // x86-64
    put(h + 6, 3, 2);        // sections
    put(h + 20, 240, 2);     // optional header size
    put(h + 22, 0x23, 2);    // no relocations, executable, large address aware
    h += 24;
    put(h, 0x20b, 2);        // PE32+
    put(h + 4, align_up(text, FILE_ALIGN), 4);
    put(h + 8, align_up(rdata, FILE_ALIGN) + align_up(data, FILE_ALIGN), 4);
    put(h + 16, TEXT_RVA, 4); // entry point: the stub is first
    put(h + 20, TEXT_RVA, 4);
    put(h + 24, IMAGE_BASE, 8);
    put(h + 32, PAGE, 4);
    put(h + 36, FILE_ALIGN, 4);
    put(h + 40, 6, 2);       // OS version 6.0
    put(h + 48, 6, 2);       // subsystem version 6.0
    put(h + 56, align_up(l[L_END], PAGE), 4);
    put(h + 60, HEADERS, 4);
    put(h + 68, 3, 2);       // console
    put(h + 70, 0x8100, 2);  // NX, terminal-server aware
    put(h + 72, 0x100000, 8); // stack reserve and commit, heap reserve and commit
    put(h + 80, 0x1000, 8);
    put(h + 88, 0x100000, 8);
    put(h + 96, 0x1000, 8);
    put(h + 108, 16, 4);     // data directories
    put(h + 120, rva, 4);    // import directory
    put(h + 124, 20 * (DLL_COUNT + 1), 4);
    put(h + 208, rva + IMPORT_IAT, 4); // import address table
    put(h + 212, 8 * (n + DLL_COUNT), 4);
    section(h + 240, ".text", text, text, TEXT_RVA, HEADERS, 0x60000020);
    section(h + 280, ".rdata", rdata, rdata, rva, rdata_file(c), 0x40000040);
    section(h + 320, ".data", l[L_END] - l[L_DATA], data, l[L_DATA], data_file(c), 0xc0000040);

    // Import tables
    global uchar *r = out + rdata_file(c);
    uint names = IMPORT_NAMES(n), iat_exit = 0, iat_args = 0;
    for (uint dll = 0, k = 0, dir = 0; dll < DLL_COUNT; dll++) {
        uint first = k;
        for (uint i = 0; i < IMPORT_COUNT; i++) {
            if (import_dll[i] != dll || c->imp_slot[i] == NONE) continue;
            uint iat = rva + IMPORT_IAT + 8 * (k + dll);
            put(r + IMPORT_IAT + 8 * (k + dll), rva + names, 8);
            put(r + IMPORT_ILT(n) + 8 * (k + dll), rva + names, 8);
            for (uint j = import_at[i]; j < import_at[i + 1]; j++) r[names + 2 + j - import_at[i]] = import_names[j];
            names += import_name_size(i);
            if (i == IMPORT_EXIT) iat_exit = iat;
            if (i == IMPORT_GETMAINARGS) iat_args = iat;
            // jmp [address table entry]
            uint at = STUB + THUNK * k++;
            put(out + HEADERS + at, 0x25ff, 2);
            put(out + HEADERS + at + 2, iat - (TEXT_RVA + at + 6), 4);
        }
        if (k > first) {
            put(r + dir, rva + IMPORT_ILT(n) + 8 * (first + dll), 4);
            put(r + dir + 12, rva + names, 4);
            put(r + dir + 16, rva + IMPORT_IAT + 8 * (first + dll), 4);
            dir += 20;
        }
        for (uint j = dll_at[dll]; j < dll_at[dll + 1]; j++) r[names++] = dll_names[j];
        names++;
    }

    // Entry code: __getmainargs(&argc, &argv, &env, 0, &info); exit(main(argc, argv, env));
    global uchar *t = out + HEADERS;
    uint entry = l[L_CODE] - TEXT_RVA + c->off[c->fn_item[c->fn[c->dcl_end[l[L_MAIN]]]]];
    put(t, 0x58ec8348, 4);            // sub rsp, 88
    put(t + 4, 0x30244c8d48UL, 5);    // lea rcx, [rsp+48]
    put(t + 9, 0x3824548d48UL, 5);    // lea rdx, [rsp+56]
    put(t + 14, 0x4024448d4cUL, 5);   // lea r8, [rsp+64]
    put(t + 19, 0xc93145, 3);         // xor r9d, r9d
    put(t + 22, 0x4824448d48UL, 5);   // lea rax, [rsp+72]
    put(t + 27, 0x20244489UL << 8 | 0x48, 5); // mov [rsp+32], rax
    put(t + 32, 0x482444c7, 4);       // mov dword [rsp+72], 0
    put(t + 36, 0, 4);
    put(t + 40, 0x15ff, 2);           // call [__getmainargs]
    put(t + 42, iat_args - (TEXT_RVA + 46), 4);
    put(t + 46, 0x30244c8b, 4);       // mov ecx, [rsp+48]
    put(t + 50, 0x3824548b48UL, 5);   // mov rdx, [rsp+56]
    put(t + 55, 0x4024448b4cUL, 5);   // mov r8, [rsp+64]
    t[60] = 0xe8;                     // call main
    put(t + 61, entry - 65, 4);
    put(t + 65, 0xc189, 2);           // mov ecx, eax
    put(t + 67, 0x15ff, 2);           // call [exit]
    put(t + 69, iat_exit - (TEXT_RVA + 73), 4);
    t[73] = 0xcc;
}
