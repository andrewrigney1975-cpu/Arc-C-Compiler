# arccc

A C compiler that runs on the GPU: C99, and most of C11 and C23. Every stage, from reading characters to writing the `.exe`, is an OpenCL C
kernel running on an Intel Arc A770. The programs it produces are ordinary Windows x86-64 executables that run on
the CPU.

The host program, written in Rust, only loads files, submits work, and saves the result. It knows nothing about C.

This is an experiment in how far a whole compiler can be made data-parallel. It is not a replacement for Clang or
MSVC.

## Example

```c
#include <stdio.h>
#define SQUARE(x) ((x) * (x))

int main(void) {
    for (int i = 1; i <= 3; i++) printf("%d squared is %d\n", i, SQUARE(i));
    return 0;
}
```

```
> arccc hello.c -o hello.exe
> hello.exe
1 squared is 1
2 squared is 4
3 squared is 9
```

The result is a 2,560-byte executable. No assembler or linker is involved.

[examples/cube.c](examples/cube.c) is a longer one: a spinning 3D cube drawn with text, which Clang compiles too.

[examples/spheres.c](examples/spheres.c) is a ray tracer with soft shadows, reflections, refraction,
depth of field and chromatic aberration. Built with arccc and with Clang, it writes
exactly the same image:

![A pyramid of spheres, from matt at the bottom to a mirror at the top, and clearer towards the right](docs/spheres.png)

## Status

C99 is the default. `-std=c11` adds the language features of C11, including `_Generic`. `-std=c23` adds those of C23: its literals,
preprocessor, declarations, `constexpr`, typed enums, `typeof`, `auto`, `nullptr`, `#embed`, `_BitInt` up to 64 bits, and most of its library.
Work continues on very large tables and on the gaps in the library, as [milestone 12](docs/DESIGN.md#12-milestones). What works:

- The full preprocessor
- Integers and floating point, pointers, arrays, structs, unions, bit-fields, enums, and function pointers
- `#pragma pack`, with `push`, `pop`, and labels
- All control flow, including `switch` and `goto`
- Variadic functions, initialisers, and compound literals
- Programs made of several files, compiled and linked in one step
- arccc's own library headers, built into the compiler. The functions come from `msvcrt.dll` and `ucrtbase.dll`

What does not:

- Optimisation of the generated code, and debug information
- Object files and libraries. All sources are compiled together
- Microsoft or GNU extensions. Microsoft's own headers preprocess correctly but do not compile
- `<complex.h>`, `<fenv.h>`, `<tgmath.h>`, and `<uchar.h>`. Threads and atomics
- Reporting more than the first error in each source file

## Results

All measured on an Arc A770 16 GB. "Matches" means compared with Clang.

| Test | Result |
|---|---|
| Random C programs, compiled and run | 3,000 of 3,000 print the same output |
| Preprocessor on 32 Windows headers, including `windows.h` | 718,966 of 718,966 tokens match |
| 66.9 MB of source: 2,364 random programs in one file | Same output; 257 ms of GPU time, 0.84 s in all (Clang `-O0`: 28.5 s) |

GPU time leaves out starting up and copying data. Small files gain little: starting up takes most of the time, about
0.1 s. arccc accepts up to 64 MiB of source and headers at once.

`tools/metrics.py` compares compile time, size, and speed of the result for any program. For
`examples/spheres.c`, at 640 x 360 pixels and 9 points per pixel:

| Compiler | Compile | `.exe` | Machine code | Run |
|---|---|---|---|---|
| arccc | 144 ms | 53,760 bytes | 50,249 bytes | 62.7 s |
| Clang `-O0` | 203 ms | 45,056 bytes | 29,272 bytes | 25.8 s |
| Clang `-O2` | 301 ms | 34,304 bytes | 18,632 bytes | 5.0 s |

Clang links to the DLLs of the C library here, as arccc does. arccc does not optimise, and includes unused functions
of the headers, so its programs are larger and slower. Its strength is compiling large sources.

## Requirements

- Windows 11 on x86-64
- An Intel Arc A770. Other GPUs are untested, and the kernels are built for this one (`dg2-g10`)
- A current Intel graphics driver, which includes the Level Zero loader
- To build: a recent stable Rust with the MSVC toolchain, and `ocloc` from Intel oneAPI. Developed with Rust 1.99 and oneAPI 2025.1
- To run the tests: also Python 3 and the Clang that comes with Intel's oneAPI C++ compiler

## Building

```
cargo build --release
```

This writes `target\release\arccc.exe`. The build looks for `ocloc` in the default oneAPI folder. Set `ARCCC_OCLOC`
to use another one.

## Usage

```
arccc FILE.c... [-o OUT.exe] [-I DIR]... [-D NAME[=VALUE]]... [-nostdinc]
                [-std=c99|c11|c17|c23] [--time]
arccc -E FILE.c... [-o OUT]    print the preprocessed tokens
arccc --tokens FILE.c...       print the token table
arccc bench                    time the GPU primitives
```

`--time` prints the GPU time of every pass.

## How it works

There are no trees in memory and no recursion. Tokens, declarations, and macro definitions are rows in flat tables,
and the compiler is a fixed list of several hundred short passes over them.

1. **Lexer:** each byte is a function from one state to the next. Composing those functions in parallel gives the state everywhere.
2. **Preprocessor:** one work-item per source file walks the directives. Each macro use is then expanded by its own work-item.
3. **Parser:** operator priorities become numbers, and each token finds its parent with a nearest-smaller-value search.
4. **Code generation:** each token's code is measured, a prefix sum turns lengths into addresses, and all code is written at once.

[docs/DESIGN.md](docs/DESIGN.md) describes the design, its limits, and the evidence behind it.

## Testing

```
sh tools/check.sh
```

This runs the unit tests, then compares random programs, random macros, and the installed Windows headers with
Clang. Set `ARCCC_CLANG` to choose the Clang.

**Take care when changing kernels.** A kernel that never ends can freeze the whole computer, above all when its process
is killed. Run changed kernels on the CPU first:

```
python tools/cpu.py target/release/arccc.exe --fuzz 500 tests/c23/*.c
```

If `arccc` warns that the GPU is stuck, leave it running, save your work, and restart Windows.
See the testing section of the design document.

## Licence

[MIT](LICENSE)
