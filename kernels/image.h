// Layout of the executable, shared by code generation and the image writer.
//
// .text   entry stub, import thunks, code. Code offset 0 is link[L_CODE].
// .rdata  import tables, string literals
// .data   initialised variables, then zeroed ones that take no file space
#define IMAGE_BASE 0x140000000UL // fixed, so pointers in data need no relocations
#define HEADERS 0x400
#define FILE_ALIGN 0x200
#define PAGE 0x1000
#define TEXT_RVA 0x1000
#define STUB 80
#define THUNK 8

inline uint align_up(uint x, uint a) { return (x + a - 1) & ~(a - 1); }
inline uint text_size(constant Ctx *c) { return c->link[L_CODE] - TEXT_RVA + COUNT(c->st, S_CODE); }
inline uint rdata_size(constant Ctx *c) { return c->link[L_IMPSIZE] + COUNT(c->st, S_STRS); }
inline uint rdata_file(constant Ctx *c) { return HEADERS + align_up(text_size(c), FILE_ALIGN); }
inline uint data_file(constant Ctx *c) { return rdata_file(c) + align_up(rdata_size(c), FILE_ALIGN); }

// Import tables: directory, address table, lookup table, names. Each DLL's part
// of the two tables ends with a zero entry.
#define IMPORT_IAT (20 * (DLL_COUNT + 1) + 4)
#define IMPORT_ILT(n) (IMPORT_IAT + 8 * ((n) + DLL_COUNT))
#define IMPORT_NAMES(n) (IMPORT_ILT(n) + 8 * ((n) + DLL_COUNT))
inline uint import_name_size(uint i) { return (import_at[i + 1] - import_at[i] + 4) & ~1u; } // hint, name, zero
