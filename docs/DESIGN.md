# arccc: a C compiler that runs on the GPU

Status: draft 2, 2027-01-02. Milestones 0 to 12 are done, and 13 up to 13.9.

Statements marked **[tested]** were checked on the target machine (see [Evidence](#13-evidence)).
Statements marked **[estimate]** are reasoning, and need measuring before we rely on them.

## 1. Decisions

| # | Decision |
|---|---|
| D1 | The compiler runs on the GPU. The programs it produces are Windows x86-64 `.exe` files that run on the CPU. |
| D2 | The host program loads files, submits work, and saves output. It contains no knowledge of C. |
| D3 | The language is a C99 subset first. Data layouts must allow the full preprocessor later. |
| D4 | Priorities, in order: throughput on large inputs, C coverage, quality of generated code. |
| D5 | The host is Rust. The compiler is OpenCL C kernels, run through Level Zero. |
| D6 | The project is named `arccc`. |
| D7 | V1 diagnostics report only the first error in each file, with line and column. |
| D8 | Strictly C99 until M7. No GNU or MSVC extensions before then. |

**Not goals for v1:** optimised output (M13 adds some), C11 and later (since added), inline assembly, debug info, `.obj`/`.lib`
files, `windows.h`, and beating CPU compilers on one small file.

## 2. Target machine

Intel Arc A770 16 GB (Xe-HPG), driver 32.0.101.9261.

| Property | Value | Consequence |
|---|---|---|
| Subgroup sizes | 8, 16, 32 | Kernels state their size explicitly. Default is 16. |
| Workgroup / local memory | 1024 items / 64 KB | Lookup tables must fit in local memory. |
| Largest single allocation | just under 4 GiB | Offsets are 32-bit. Data is stored in separate columns. |
| Sequential copy | 55 G items/s | Streaming passes are nearly free. |
| Random gather / scattered atomic | 4.1 / 1.7 G items/s | Sort for locality. Avoid pointer chasing. |
| Independent subgroup forward progress | not reported | No spin-waiting between threads. |
| Native `double` | no | Constant folding of `double` needs software floating point. |

64-bit integers work, but we treat them as slow **[estimate]**. Hot kernels use `uint2`.

## 3. Execution model

### 3.1 One submission

The host builds one Level Zero command list containing every pass and submits it once.
Each pass is a pair:

1. A **sizing kernel** (one work-item) reads the counts from earlier passes and writes the next group count.
2. A **work kernel** is launched indirectly with that group count.

A barrier follows each. A chain of 400 near-empty dispatches with 400 barriers took 0.44-0.48 ms and
gave correct results **[tested]**, so fixed overhead is about 1.2 us per dispatch. Sizing kernels
can write the counts for several later passes at once when those are already known.

### 3.2 Loops

A command list cannot branch. Data-dependent loops (macro rounds, tree levels) are recorded a fixed
number of times. Once there is no work left, the sizing kernel writes a group count of zero and the
remaining rounds do nothing. Zero-sized indirect launches work, and cost about the same as other
near-empty ones **[tested]**. So 100 unused rounds waste roughly 0.25 ms.

### 3.3 Status block

Kernels cannot allocate memory or stop the pipeline. They share one status block:

| Field | Meaning |
|---|---|
| `state` | `OK`, `SOURCE_ERROR`, `NEED_MEMORY`, `NEED_ROUNDS`, `INTERNAL_ERROR`, `NEED_FILES` |
| `pass` | First pass that failed |
| `need[]` | Required element count per buffer |
| `count[]` | Actual element count per buffer |

After a failure, every later sizing kernel writes zero. For `NEED_MEMORY` or `NEED_ROUNDS`, the host
grows the named buffer or records more rounds, then resubmits. It does this from numbers alone, so D2
holds. In v1 a retry restarts from the beginning.

### 3.4 Kernel rules

- Use reduce-then-scan for prefix sums, not decoupled look-back, which relies on other threads making progress.
- **No function calls.** `common.h` inlines everything, and `build.rs` fails if a compiled kernel still contains a `call`.
  Kernels with calls hung the GPU or gave wrong results **[tested]**. So a big routine such as expression typing may
  appear only once or twice; `sizes.cl` shows how rows ask one shared loop for the types they need.
- Read the table pointers (`Ctx`) from constant memory. Do not copy them.
- Output order must be deterministic. Atomic append is allowed only if a sort follows.
- No single kernel should run longer than 100 ms. Windows resets a GPU that stops responding
  (about 2 s by default), so long sequential work must save its state and resume in a later dispatch.
- Shared primitives: scan, segmented scan, compact, radix sort, reduce-by-key, bracket match, nearest smaller value.

### 3.5 Host

The host uses `ze_loader.dll` directly. Kernels are compiled at build time by `ocloc` and embedded, so
startup avoids most of the driver's compile time (about 500 ms for a trivial OpenCL program in our test).

The host uploads: source files, a file-name table, and an **import map** (a text file listing which DLL exports
which symbol). Headers are loaded on request: the GPU stops with `NEED_FILES` and a list of names, the host looks
them up in the given directories, and the pipeline starts again. So the host still knows nothing about C. It writes back the `.exe` bytes or the diagnostic text, both
produced on the GPU.

## 4. Data layouts

### 4.1 Conventions

- Every table is a struct of arrays. A row is identified by its `u32` index.
- `0xFFFFFFFF` means "none".
- Tables are stored in source order unless stated otherwise. Order carries meaning, such as scope visibility.
- All input files are compiled together. Each file or translation unit (TU) is a range within the shared tables,
  which gives small files enough combined width to use the GPU.

### 4.2 Files and source

| Column | Type | Notes |
|---|---|---|
| `file.src_off`, `file.src_len` | u32 | Range in the source buffer |
| `file.name_off`, `file.name_len` | u32 | Range in the name buffer |
| `src.byte` | u8 | All files joined, each ending in an added newline |

### 4.3 Tokens

| Column | Type | Notes |
|---|---|---|
| `tok.kind` | u8 | Identifier, number, string, char, one per punctuator, one per keyword |
| `tok.flags` | u8 | First on line, preceded by space, wide literal, error |
| `tok.pos` | u32 | Byte offset in the source; file and line are derived from it only for diagnostics |
| `tok.len` | u16 | Longer tokens set a flag, and their length is recomputed from the source |
| `tok.val` | u32 | Name ID for identifiers; index into the literal table otherwise |

The preprocessor has a table of its own, `LEX`, with the tokens of every file as the lexer found them. The `TOK` table
starts after preprocessing and has one range per translation unit. Its `at` column gives the place in the source that a
message about the token should name.

### 4.4 Names

Identifiers are interned with an open-addressing hash table. Each slot holds one representative token, claimed by
compare-and-swap, and a probe compares the actual text, so hash collisions are harmless. A name's ID is its slot.
Racing insertions can give a name different slots on different runs, so IDs may be tested for equality but must
never affect output or its order. (Draft 1 planned a sort. The table is simpler, faster, and accepts new names
later, which token pasting needs.)

Keywords are recognised once per distinct name rather than once per token.

### 4.5 Syntax tree

There is no separate node table. Every operator, name, or constant already has a token, so the tree is stored in
columns of the token table: `parent`, `lc` and `rc` (children), `lo` and `hi` (first and last token covered), `role`,
and `ty`. The code order of nodes follows from `hi`, so no node sort is needed.

### 4.6 Declarations and types

`kernels/tables.txt` lists every table. The main ones after the tokens:

| Table | One row per |
|---|---|
| `FUNC` | Function body |
| `DS` | Group of declaration specifiers, such as `static unsigned` |
| `DCL` | Declarator: variable, function, parameter, member, typedef, or type name |
| `EXPR` | Whole expression |

A type is one 32-bit word: a pointer count in the top bits, plus either a basic type or the token that created an
array, function, or struct type. Types are not interned. Two mentions of `int[3]` are different words, so type
comparison beyond basic types is loose, and v1 accepts some mismatches that C forbids.

### 4.7 Machine code

There is no instruction table. Each token has a known piece of code, so one routine runs twice: first to measure,
then, after a scan has turned lengths into offsets, to write bytes.

### 4.8 Memory budget

Rough peak per byte of preprocessed source, assuming 5 bytes per token (Pareas's data shows the same
ratio) and about one node and three instructions per token **[estimate]**:

| Use | Bytes per source byte |
|---|---|
| Source and lexer temporaries | 12 |
| Tokens, including preprocessor columns | 4 |
| Nodes and their depth index | 5 |
| Instructions | 9 |
| Sort and scan scratch | 10 |
| **Total** | **about 40** |

The v1 limit is 64 MiB of source. In fact the tables for that need nearly all of the 16 GB, as there are far more of them than this estimate assumed.
Beyond what is free, Windows keeps some tables in the computer's own memory, and passes that use those take 10 times as long or more. So:

- The tables of code generation (`ITEM`, `IVAR`, `CAND`, `INST`, `JROW`) lie in the memory of tables that are no longer needed (`DEAD` in
  `src/compile.rs`). A kernel in `gen.cl`, `image.cl` or `diag.cl` must not use a column listed there.
- All compacts and sorts share one scratch buffer.

## 5. Lexer

### 5.1 Overview

| Pass | Work |
|---|---|
| L1 Splice | Drop each backslash-newline pair and `\r`, compact, and keep an offset map |
| L2 Classify | Map each byte to one of about 20 character classes |
| L3 Chunk | Compose the transition vectors of each 256-byte chunk |
| L4 Scan | Scan across chunks to get each chunk's entry state |
| L5 Replay | Rerun each chunk from its entry state, and mark token starts |
| L6 Munch | Split runs of punctuation into the longest valid operators |
| L7 Emit | Compact to token rows, then compute lengths and flags |
| L8 Intern | Assign name IDs and keyword kinds |

### 5.2 State machine

Fourteen states:

| State | Meaning | State | Meaning |
|---|---|---|---|
| `N` | Normal | `CHR` | Inside a char literal |
| `SLASH` | Just read `/` | `CHRE` | After a backslash in a char literal |
| `LINE` | Line comment | `ID` | Identifier |
| `BLOCK` | Block comment | `NUM` | Number |
| `BSTAR` | `*` in a block comment | `NUME` | Number, just read `e E p P` |
| `STR` | Inside a string | `DOT` | Just read `.` |
| `STRE` | After a backslash in a string | `DOT2` | Just read `..` |

`NUME` exists because `1e+3` is one token while `1f+3` is three. The dot states separate `...` from `.5`.

### 5.3 Transition vectors

Each byte acts as a function from old state to new state. With 14 states of 4 bits each, that function
fits in 56 bits, so it is stored in a `uint2`. Composing two functions is 14 small lookups:

```
compose(f, g)[s] = g[f[s]]
```

Composition is associative, so an ordinary scan finds the state at every chunk boundary without
guessing. Pareas needs a 7.5 MB merge table for the same job. Ours is one vector per character class,
a few hundred bytes, which fits in local memory.

### 5.4 Token starts

L5 knows the state before and after each byte:

- **Identifier:** the state becomes `ID` from anything else.
- **Number:** the state becomes `NUM` or `NUME` from anything else. If the previous state was `DOT` or `DOT2`, the token starts one byte earlier.
- **String or char:** the opening quote. An `L` immediately before it is merged in.
- **Punctuation:** a punctuation byte in normal context that does not open or close a comment or literal.

### 5.5 Longest operator match

`a+++++b` must split as `++ ++ +`. Each punctuation byte finds the longest operator starting there
(1 to 4 bytes). A second small scan carries "bytes still to skip" (0 to 3). Its functions pack into
8 bits and compose as above. A byte that arrives with skip 0 starts a token. The kernels store these as
4-bit fields so that the same composition passes serve both scans.

### 5.6 Validation

A Python model of this design, including chunked composition, was compared with Clang's raw token dump
on seven Windows SDK headers and a file of awkward cases. All token starts and kinds matched across about
200,000 tokens, after two adjustments **[tested]**:

- Clang reports a token that follows a line splice at the backslash. We report its first real character.
- Clang treats `::` as one token. C99 does not. It appeared only in C++ sections.

### 5.7 As built in milestone 1

- Each file is followed by a newline and a zero byte. The zero byte resets the state machine, so an open
  comment or string cannot leak into the next file.
- States are resolved in two steps: chunk functions are composed per 64 KB region, then one work-item walks the
  regions (at most 1,024) and real states are pushed back down.
- Token starts are counted per chunk, so the scan runs over chunks rather than bytes and needs far less memory.
- The state tables are generated by `lexgen.rs` at build time.
- Splicing keeps no offset map. Diagnostics recompute raw positions from a per-chunk prefix table instead.
- Every file ends in an end-of-file token, which later stages use as a stop mark.
- 62 MB of source takes about 26 ms of GPU time in total, or 2.4 GB/s, so the lexer is not worth tuning yet **[tested]**.

### 5.8 Known gaps

- Trigraphs are not supported.
- `#include <...>` names are lexed as ordinary tokens. The preprocessor reads the name from the source bytes, but names containing `//` or quotes fail.
- An unterminated `/*` is accepted.
- Unterminated literals end at the newline and are reported as errors.

## 6. Preprocessor

We found no published data-parallel C preprocessor. Ours splits the work into a short sequential walk over
directives and a parallel expansion of the text. The kernels are `pp.cl`, `walk.cl`, and `expand.cl`, and share `pp.h`.

**P1. Directives (parallel over all files).** Each file is lexed once, however often it is included. Lines that start
with `#` become `DIR` rows, and each is parsed on its own: its kind, macro name, parameters, and body. Errors are only
noted, because the line may be skipped. Every header named directly is requested here, before the walk, even if the line
turns out to be skipped, so the walk seldom has to run twice. Beyond 16 MiB of headers, only those the walk needs are loaded. A nearest-smaller-value search links each branch of an `#if` group to the next.

**P2. Walk (sequential per translation unit, parallel across them).** One work-item goes through the directives in
order and never looks at ordinary text. It evaluates `#if`, follows `#include`, and jumps over false groups. It
produces ranges of surviving tokens and a list of definition events. Each event has a time, the number of tokens
before it, and a link to the previous event for the same name. A hash table finds the latest one, so "what does this
name mean here" is one probe and usually one step. The walk saves its state and continues in the next pass.

**P3. Text (parallel).** A scan joins the ranges into one token stream per unit, `ASM`.

**P4. Expansion (parallel over uses).** Every macro name in the text is a use, and gets one work-item. It runs the same
sequential algorithm as Clang: a stack of token sources, macros disabled while they are on it, and arguments expanded
on their own first. It reads on past its own name to collect arguments, and records where it stopped. Uses that turn
out to lie inside another use are then dropped with a scan. Results are linked lists in a shared pool, copied into
`TOK` by a final pass. A long expansion saves its state and continues in a later pass.

Draft 1 planned rounds of hide sets over the whole stream. The approach above gives exactly Clang's results in cases
the C standard leaves open, and needs no rounds for ordinary nesting.

**Packing.** The walk carries out `#pragma pack`, since it sees directives in order. Each range of text records the
packing in force, and P4 copies it to every `{`. A struct uses the one at its own `{`, as in Clang.

**Details that follow Clang [tested]:**

- `__LINE__` inside an argument gives its own line; in a macro body it gives the line of the closing parenthesis.
- A macro name and its `(` may not be separated by a directive.
- Directives between the arguments of a call take effect immediately.
- `, ## __VA_ARGS__` drops the comma if the variable arguments were left out.
- `$` is allowed in names. Microsoft's headers need it.

**C23.** `__VA_OPT__`, `__has_include`, `__has_c_attribute`, `#elifdef`, `#elifndef`, and `#warning` work from `-std=c23` on. Warnings are
not printed. Arguments used only inside `__VA_OPT__` are expanded only if it has an effect, as in Clang. `__has_include` asks the host for a header like `#include` does.

**Limits:**

- Pragmas other than `once` and `pack` are ignored. `_Pragma` with `pack` is an error, because the walk never sees it.
- A `#pragma pack` that Clang would ignore with a warning is an error. `push` nests 156 deep.
- `__COUNTER__` is not defined. The `__has_...` family is, but only in C23.
- `__has_include` and `__has_c_attribute` work only in `#if` and `#elif`, and a header's name must come from one macro.
- One macro argument may have 200,000 tokens. A macro has at most 127 parameters.
- Uses nested in arguments are first expanded separately and then again as part of the outer one. That is wasted work
  for deep nesting: 300 levels are refused as too long. Matching parentheses before P4 would avoid it.
- The walk takes nearly all the time on header-heavy input: 2 to 3 us for a definition or `#ifdef`, and up to 40 us for a
  condition with several macros. Ordinary conditions are expanded without the pool (`expand_short`); others use the P4 algorithm.
- After `defined`, a name is not expanded, even inside a macro argument. Clang does expand it there.

## 7. Parser

### 7.1 Brackets and statements

A depth scan and a stable sort match `() [] {}`. Statement and declaration boundaries come from `;`, braces,
and keywords. Nesting of statements, including `else`, is found by one sequential walk per function, with all functions
in parallel. A single enormous function is therefore slow, but ordinary files are not.

### 7.2 Expressions

Within one bracket group, each nested group counts as a single operand. The tree then follows from
precedence alone:

1. Give each operator the key `(precedence, position)`. Position is negated for left-associative operators, so all keys are distinct.
2. For every operator and operand, find the nearest operator with a smaller key on each side.
3. The parent is whichever of those two has the larger key.

This is the nearest-smaller-value problem, which has known parallel solutions. Prefix operators, casts, and
`sizeof` use the highest precedence below postfix operators. The `? ... :` pair is treated as brackets around
its middle operand.

It produced the same trees as a conventional precedence-climbing parser on 50,000 random expressions
**[tested]**. That test covers valid expressions only. The method accepts some invalid ones, so a later check
must reject problems such as missing operands.

### 7.3 Typedefs

`T * x;` is a declaration or a multiplication depending on `T`, so types must be known before expressions
are parsed:

1. Find names declared by `typedef`. The keyword makes these recognisable by syntax alone.
2. Find declarations that start with a built-in type, `struct`, `union`, `enum`, or a storage keyword.
3. Look up remaining identifiers at the start of statements, after `(`, and in parameter lists.
4. Repeat if a new declaration hides a typedef name. We expect one round almost always **[estimate]** and allow four.

### 7.4 Name lookup

Each declaration is live from the end of its declarator to the end of its scope. After sorting by
`(name, namespace, position)`, a use finds the nearest earlier declaration. If that one's scope has ended, it
follows a precomputed link outward to the enclosing declaration of the same name.

## 8. Types

Each whole expression is one work-item. Array sizes in type names and the values inside a compound literal are
expressions of their own, so the outer one skips them; typing them twice was a race. The work-item visits its nodes in evaluation order and assigns types, conversions,
and constant values. Member access is resolved in the same walk. A conversion is recorded on the operand it applies
to. This replaces the level-by-level passes planned earlier, and has no depth limit.

**Sizes and constants.** Array sizes, enumerators, struct layouts, and arrays sized by their initialiser can depend on each
other. Each is one row of a table. A pass finishes every row whose inputs were finished in an earlier round, and
is recorded 24 times. Rounds with nothing left to do cost about a microsecond.

**Bit-fields in arithmetic.** The width decides, not the declared type, as in Clang **[tested]**: under 32 bits gives `int`, 32
bits gives `int` or `unsigned`, and wider fields keep their type. Results of `=`, `+=` and prefix `++` follow the same rule.

**C11 and C23 declarations.** `[[attributes]]` are cut out of the token list before parsing. Members of an anonymous struct are found by scanning the outer
one, and their offsets count from it. `ex_closers` rejects every misplaced keyword, `;`, or bracket before typing starts, because later passes rely on it.
Limits: a local variable is aligned to at most 16 bytes, and old-style parameter lists (`int f(a) int a;`) are not supported.

**`_Generic`.** Its `(` is a node, and its parts are typed in order as if they were operands. Then it becomes a pair of parentheses around the chosen
expression, and the rest is marked as producing no code. Types do not record what only `_Generic` can see, so a separate word holds `const`, `volatile`,
and `signed char` for each level of a type, up to 10 levels. `restrict` is ignored.

**`constexpr` and enums.** A `constexpr` variable with a single value is a row of the table of sizes and constants, like an enumerator, so array sizes and
`case` can use it. It is still a variable with an address. Arrays and structs only have their values checked; their elements are not constants, as in C23.
An enum's chosen type replaces `int` everywhere. An enum without one is always `int`, even if a value does not fit. Assigning to a `const` object is an error.

**`typeof` and `auto`.** Each is a placeholder type and a row of the table of sizes and constants. Once its expression is typed, a pass over the
declarations that use it puts the real type in place, so nothing after the rounds sees a placeholder. C23 gets 64 rounds instead of 24, because each
`auto` may depend on the one before it; a longer chain is reported as too complex. An `auto` declares one plain name: `auto a = 1, b = 2;` and `auto *p`
are errors, though Clang allows them. So is declaring a function with `typeof(f) g;`. `nullptr_t` is a `void *` with a mark that only `_Generic` sees.

**Structs.** Layout follows Clang's rules for Windows, including bit-fields and `#pragma pack`, because Windows C code expects it. Members are found by scanning the
struct's declarations. Tags share the symbol table with ordinary names but have a separate key.

**`_BitInt(N)`.** The types are basic types numbered from 128, two for each width up to 64. Registers and memory always hold the value extended
to the whole register part or object, so loads, comparisons, divisions and right shifts are those of ordinary integers, and only operations that can
leave the N bits are followed by a pair of shifts. Loads extend again, as another member of a union may have written the padding. 200 random programs
match Clang **[tested]**. `BITINT_MAXWIDTH` is 64, the least that C23 allows.

**Initialisers.** One work-item walks each initialiser, including omitted braces and designators, and gives every value an
offset and a type. This runs after all expressions are typed, and conversions to the target type follow it. Values may be numbers or addresses plus an offset.

That takes about 2 us per element, too long for big tables. So in lists of more than 16 elements each finds its own place:

- Commas are numbered with a scan. For lists with braces or designators inside, every element points to the one before it, and the distances are
  doubled 26 times, until each knows how far it is from the start or from the last designator.
- Numbers, pointers and strings are then placed directly. An element with its own braces is walked by its own work-item. Without inner braces a
  struct takes a fixed number of values, so every n-th element starts one.
- Big lists inside elements wait for the next round. There are four, and a list nested deeper is walked with the one around it.
- Designators that decide the size of an array are rows of the table of sizes, so they may use any constant.

A table of 30,000 structs takes 7 ms of GPU time in all, in any of these forms **[tested]**. One that mixes structs with and without braces has no
such pattern and is walked. That ends with an error after 250,000 steps, about half a second, as longer passes endanger the GPU.

Of several values for the same place in a static object the last one counts. They are sorted by address to find it. Known gap: in
`{[1] = {1, 2}, [1] = {3}}` the second list should replace the first one whole, but the 2 stays.

## 9. Code generation

### 9.0 What gets code

Only functions and static variables that `main` can reach get code, data, strings and DLL imports. Every use of such a name is an edge from the function or
variable around it. 64 rounds follow the edges, each from what earlier rounds found, so the result never depends on timing. If the last round still
finds something, everything is kept. This made the example `cube.exe` a third smaller, as `<math.h>` has many static functions **[tested]**.

### 9.1 Registers without an allocator

Pareas's register allocator walked each function sequentially and dominated its backend time. V1 avoids that step:

- Every local variable has a place in the stack frame, and the most used ones live in registers instead (below).
- Every expression temporary gets a slot number: a left child takes its parent's slot, a right child takes the next one.
- Slots 0 to 6 are `rbx rsi rdi r12 r13 r14 r15`. Higher slots are stack locations.
- `rax rcx rdx r8-r11` are scratch registers within one instruction pattern.

The seven slot registers are preserved across calls under the Windows x64 convention, so temporaries survive
calls without extra work. Floating-point temporaries that outlive a call travel through the same slots as raw bits.

Functions save only the slot registers they use.

**Floating-point constants** other than 0 are in memory next to the strings, where operators read them directly (`pooled`). They need no register, also in loops.

**Operands used in place.** `places` finds the nodes that name a place in memory at a fixed distance from a variable or from a pointer in a slot, such as
`p->a[2].x`. `fold_nodes` then marks nodes whose user can take the place, its value, or a constant directly as an x86 operand. These emit no code, but keep
their slot number, so slots need no second count. A value is then read later than in its turn, so that is allowed only if nothing between it and its user has a
side effect; `effects` counts those, and a scan makes the test one subtraction. Comparisons that decide a branch leave their result in the flags.
Operators with a known value become that constant, and their operands produce nothing.

**Structs in calls.** `var_uses` notes which variables are assigned to, and which have their address taken; the rest can change only through code that names
them. So an argument needs no copy if it is such a variable and the function, when known, leaves its parameter alone. A struct result is built directly in
the variable it initialises or is assigned to, if no argument mentions that variable, and `return f(x)` passes on the caller's own place for the result.

**Floating point.** A floating-point temporary in slots 0 to 3 is in `xmm2` to `xmm5` instead, if nothing between it and its user has a side effect. Calls
may overwrite these registers. Operands that must outlive a call, as in `x * x - dot(d, d)`, get a row in `IVAR` instead, like a temporary struct (`F_KEEP`).
So they compete for `xmm6` to `xmm15` by lifetime and number of uses, as variables do. Those that get no register stay in their slots as raw bits.

**Variables in registers.** Numbers and pointers whose address is never taken, and which are not `volatile`, may live in a register, as may the addresses of
structs passed by address. Slots take the preserved integer registers from the first on, and variables get what is left from the last on, plus `xmm6` to `xmm15`.

- *Lifetimes.* `ITEM` lists the code in order, so a lifetime is a range of its rows: from the first use to the last one. If code may run again in between,
  because a use is inside more loops than the first value, or the function has a `goto`, the range goes to the end of the block instead (`touch`).
- *Sharing.* Values whose ranges do not overlap can share a register, also across inlined calls. Each use counts 8 times as much for every loop around it. In
  rounds, a value takes the first free register once all that count more and overlap with it are decided (`cand_round`). The result is the same as
  taking them one by one in that order. Only the first 2,048 values of a function are considered.

**Structs in pieces.** Local and temporary structs that are passed by address, and have up to 8 rows of plain members, get a row for each member after the variables
of their instance. A member is then used like any other variable, and copies go member by member. If anything needs the address of the whole struct, such
as a call that is not inlined, `row_uses` marks it, and all of it stays in memory. Its place in the frame is the same either way.

**Values computed where they go.** A value that is only assigned to a variable or a member in a register, initialises one, or is an argument stored in one, is
computed in that register instead of in its slot (`target_of`, `node_homes`). The result of an inlined call goes to where the value of the call goes, through
any number of calls, and each `return` puts it there (`result_homes`). If the right operand of an operator needs that register, the result goes through a scratch register.

**Copies that share a register.** In `a = b`, both values are needed during the copy, so their ranges overlap by that much. If it is the last use of `b` and the
first of `a`, they may still share a register (`cand_copies`), and the copy needs no code. `cand_round` prefers such a register if it is free. Only the first
copy to a variable counts.

**Conditions.** `&&`, `||` and `!` that only decide where an `if`, a loop or `?:` goes make no value. Each operand jumps straight to where the whole condition
leads if it decides that (`condition_exit`). `sqrt` is a single instruction, since `math_errhandling` says that it does not set `errno`.

**Inlining.** Code is not generated from tokens directly but from `ITEM`, which has a row for each token of each *instance*: a copy of a function's code, either
its own or one inlined at a call. Everything up to then depends only on the token, and everything that differs between copies (labels, the frame, registers) is
in the tables of instances.

- *Which calls.* A function is inlined at all its calls or at none. `func_round` decides from the leaves up, in 6 rounds: a function is inlined if what it adds,
  with everything inlined in it, stays under a limit. Functions that can call themselves are never decided, so they are not inlined. The limit falls as the
  number of calls grows, so the tables never need more than half as many rows again, plus a constant.
- *Where the rows go.* The sizes are known per function, so three scans over the tokens say where each instance and item starts. Every row then finds by itself
  which token of which call it is, going down at most 6 calls with a binary search in each (`descend`). Instances come in the order of their code: the body follows
  the stored arguments, and the rest of the call's `)` follows the body. So one scan still gives all offsets.
- *Variables.* `spot_of` finds what each variable really is. A parameter that is never changed is the argument itself, if that is a variable or a struct at a
  known place. A variable that every `return` returns is the place of the result. So `add(a, b)` copies neither its arguments nor its result.
- *Frames.* Instances use the frame of the function around them, and calls that follow each other share their part of it, as well as registers. Slots go on from
  the call's own slot. Functions that are only ever inlined get no code of their own.

**Arithmetic with constants.** Products by 1, 3, 5 or 9 times a power of two are `lea` and a shift (`times`). Division by a constant multiplies by 2^n / v
rounded up and keeps the high half (`divide_by`). For 32-bit numbers n is 64, which is always exact. 64-bit ones need a factor of 65 bits,
so its top bit is an addition. Powers of two are shifts. Differences of pointers are exact, so they multiply by the inverse of the size modulo 2^64.

**Indexes.** An `int` that is extended to 64 bits somewhere, as an index is, always has the extended value in its register (`iv_ext`), so using it takes no
instruction. Steps by a constant are 64-bit additions, which is right because `int` may not overflow. Every other way of storing it extends it, so such values are
not computed in place, and share a register only with another of their kind.

**Elements as operands.** `sum += a[i]` and `a[i] < x` read the element in the instruction itself (`is_element`). It is read late, so nothing between
may have a side effect. On the left of a comparison the index must also be a variable, because the right side reuses the slot of the index.

### 9.2 Emission

These steps are for one instance. Its tokens are rows of `ITEM`.

1. A token emits its own code first: branches for `if`, `&&`, `?`, and so on. Then come the nodes that end at that token, innermost first.
2. `loop_moves` decides where each row goes (`it_at`). Code is in the order of the tokens, except that a loop's test comes after its body, and the step of a `for`
   in between, so each round takes one jump. What is inside a part moves along with it. So a row moves by a sum over the loops around it, which a scan adds up.
   A loop starts with a jump to its test, unless the test is a constant.
3. A measuring run gives each row's length, and a scan gives its offset. Jumps count as long ones at first.
4. Twice, rows with jumps (`JROW`) mark those that fit in one byte and are measured again. Shorter jumps only bring code closer together,
   so a mark never becomes wrong. Only the first 32 jumps of a row can be short.
5. The same code runs again and writes bytes. Branch targets are computed from the offsets.

### 9.3 Windows x64 rules

- The first four arguments use registers, with 32 bytes of home space and a 16-byte aligned stack.
- Variadic calls copy floating-point arguments into the matching integer registers.
- Structs of 1, 2, 4, or 8 bytes pass by value. Others pass by pointer.
- `int` and `long` are 32 bits. `long long` and pointers are 64 bits.
- Frames larger than one page must touch each page in order.
- Prologues follow one fixed shape, so unwind data (`.pdata`, `.xdata`) can be generated from a template.

## 10. Linking

All TUs are linked in memory, with no object files. External symbols are matched by sorting on name.
Unmatched functions are looked up in a table generated from `kernels/imports.txt`, and anything still missing is an error.
Each import gets a small jump in `.text`, so calling and taking the address work as for any other function.

The GPU writes the whole PE file: headers, `.text`, `.rdata`, `.data`, `.pdata`, and the import table. Global
initialisers holding addresses rely on a fixed image base, so v1 programs do not use address space randomisation.

V1 programs import from `msvcrt.dll`, which exports `printf`, `malloc`, `exit`, and `__getmainargs`
**[tested]**. Stateless C99 functions it lacks, such as `round` and `strtoll`, come from `ucrtbase.dll`. The newer `ucrtbase.dll` does not export `printf`, because the SDK headers define it inline. So `include/` holds arccc's
own C99 library headers, which are embedded in the compiler and searched last (`-nostdinc` leaves them out). Microsoft's headers preprocess
correctly, but declare things with language extensions that the parser does not accept.

## 11. Testing

- **Golden output:** compile and run each test with arccc and with the installed Clang, then compare exit code and output.
- **Stage checks:** a debug build dumps each table. Slow, simple reference models check them, starting with the lexer and expression models already written.
- **Generated programs:** random valid programs within the subset, compared with Clang.
- **Preprocessor:** `tools/ppfuzz.py` compares random macros and conditions with `clang -E`, and `tools/headers.py` does so
  for the installed Windows headers. `tools/models/pp.c` runs the whole preprocessor on the CPU, in both row orders.
- **Conditions and size:** `tools/condfuzz.py` compares which `#if` branches are taken. `tools/scale.py` compiles thousands of
  random programs as one file and compares the output.
- **Replay:** `ARCCC_DUMP=pass=file` saves every table just before a pass, and `tools/models/replay.c` runs that pass on the
  CPU, where a wrong index traps and an order dependence shows. This separates our bugs from the GPU compiler's.
- **CPU first:** `tools/cpu.py` runs every pass after the preprocessor on the CPU, in both row orders, and compares the program with
  Clang's. With `--fuzz` it also compiles damaged copies, which must end without a wrong index. A watchdog names a pass that does not end.
  New kernels must pass this before they run on the GPU.
- **Endless loops:** Windows resets the GPU after some faults, but a kernel that merely loops ran for over two minutes without one. Ending its process
  was followed by a freeze of the whole machine. So the host and the test scripts warn and wait; they never kill `arccc`.
- **Lost device:** run once with `--time`, which names the pass that did not finish. Never bisect by rerunning: a script
  that did so was running when the whole machine froze.
- **Determinism:** the same input must give identical bytes on repeated runs.
- **Speed:** record time per pass from GPU timestamps, at 1 KB, 1 MB, and 64 MB. Compare against Clang `-O0`, and TinyCC if we install it.

## 12. Milestones

| # | Deliverable | Done when |
|---|---|---|
| M0 | Rust host, pass runner, status block, scan, compact, sort | Primitives match CPU results on random data up to 64 M items |
| M1 | `int main(){return 42;}` through every stage | The `.exe` runs and returns 42 |
| M2 | Full lexer on the GPU | Matches Clang on the SDK headers; throughput recorded |
| M3 | Integer expressions, locals, `if`, loops, functions | Recursive Fibonacci matches Clang |
| M4 | Pointers, arrays, strings, `printf` | Sorting and string programs match Clang |
| M5 | Structs, unions, enums, typedefs, globals, multiple files | A multi-file program links and runs |
| M6 | Floating point, `switch`, `goto`, function pointers, variadic functions | Random-program testing runs clean overnight |
| M7 | Preprocessor | Matches `clang -E` token by token on our corpus |
| M8 | Large-scale tuning | 64 MiB compiles in one submission; results published |
| M8.1 | `#pragma pack` | Random packed structs match Clang |
| M9.1 | `-std=`, C11 and C23 literals, C23 preprocessor | Random macros match `clang -E -std=c23` |
| M9.2 | C11 and C23 declarations | Each feature matches Clang; C99 results unchanged |
| M9.3 | `_Generic` | Matches Clang, including on `const` pointers |
| M10.1 | `constexpr`, enums with a chosen type | Random programs using them match Clang |
| M10.2 | `typeof`, `auto`, `nullptr` | As M10.1 |
| M11.1 | C23 library additions | Results match independent checks; the gaps left are listed here |
| M11.2 | `#embed` | Matches Clang |
| M11.3 | `_BitInt` up to 64 bits | Random programs using it match Clang |
| M12.1 | Large tables of structs, or with designators, placed in parallel | Random tables match Clang; no pass grows with the length of a table |
| M12.2 | `<uchar.h>`, `<fenv.h>`, `<tgmath.h>`, and the rest of `<wchar.h>` and `<wctype.h>` | Matches Clang, or independent checks where its library lacks them |
| M12.3 | The missing library functions listed under M11 | As M12.2 |
| M13.1 | Operands used in place, fused comparisons, fewer saved registers | All tests pass; `tools/bench.py` shows the gain, as for the rest of M13 |
| M13.2 | Cheaper calls: fewer copies of structs, and results built in place | |
| M13.3 | Floating-point temporaries in `xmm` registers | |
| M13.4 | Local variables in registers | |
| M13.5 | Small functions inlined | |
| M13.6 | Members of small structs in registers; registers shared by lifetime; conditions without values | |
| M13.7 | Loops tested at the bottom, short jumps, arithmetic with constants, elements of arrays as operands | |
| M13.8 | Values computed where they go, copies that share a register | |
| M13.9 | Floating-point temporaries in registers across calls, constants as operands in memory, indexes that stay extended, fewer copies of operands | |

M0 to M12 are done:

- **M9.** C99 stays the default, because C23 changes the meaning of valid C99: `int f()` takes no arguments, and `bool` is a keyword.
  - From C11: `_Generic`, `_Static_assert`, `_Alignas`, `_Alignof`, `_Noreturn`, anonymous structs and unions, `u8""`, `u""` and `U""`.
  - From C23: binary constants, digit separators, `#elifdef`, `#elifndef`, `#warning`, `__VA_OPT__`, `__has_include`,
    `[[attributes]]`, `= {}`, unnamed parameters, labels before declarations and `}`, and the new keywords.
- **M10.** The type of a variable can now depend on an expression. The rounds that settle array sizes (section 8) would settle these too, so
  long chains of dependent declarations will have a limit. Structs declared twice with the same members become one type.
- **M11.** C23 requires `_BitInt` only up to the width of `long long`, which fits the registers in use. `<stdbit.h>`, `<stdckdint.h>`, and
  `printf` formats the Windows libraries lack, such as `%b`, are C code in our headers.
  - In C23 `printf` and its relatives are wrappers. Formats without `%b` or lengths such as `w32` go straight to the DLL; others are printed one conversion at a time.
  - Headers may define static functions freely, because unused ones are left out of the program (section 9).
  - `aligned_alloc` fails for more than 16 bytes, because `free` could not release the result.
  - `#embed` is an `#include` of a file that the host makes up, with the bytes as numbers. The GPU sends everything after `#embed`, with macros
    expanded, and the host understands the parameters, including `clang::offset`. Names are looked up like those of headers, also with `-I`.
  - `_BitInt` wider than 64 bits is not supported, which C23 permits.
- **M12.** What the two DLLs export is called directly. The rest is C code in our headers.
  - `_Generic` is a keyword in every mode, because `<tgmath.h>` needs it. Clang's own `<tgmath.h>` does not work with the Windows SDK, so the test gives Clang ours.
  - `<math.h>` has the `float` and `long double` versions of every function. Many call the `double` one and round its result.
  - The functions new in C23, such as `sinpi` and `rootn`, may be off in the last digits. `setpayload`, `totalorder` and similar have no versions for other types than `double`.
  - In C23 `scanf` works like `printf`: only formats with `%b`, `%i`, or lengths such as `w32` are read by our own code.
  - `vscanf` and its relatives take up to 24 arguments. `at_quick_exit` keeps a list for each source file.
  - Constant expressions are worked out with the default rounding, whatever `fesetround` says.
- **M13.7** also fixed an endless loop: a `return` that ended both a loop's body and its function, as in `while (n) return n; }`, went on with the loop.
  The random programs had no such functions. Now they do, and they divide by constants and use loop variables as indexes.
- **M13.8** was going to be what is now M13.9. A profile of the ray tracer showed that 41% of the instructions in its hottest code were copies between registers
  and 3% worked out addresses, so copies came first. 30% are still copies. Some floating-point values also go through integer registers, where an inlined call
  comes between a value and its use.
- **M13.9** was planned as reusing repeated expressions and moving fixed work out of loops. Hand-written variants of the ray tracer's loop over the spheres
  showed that the four changes in the table make it as fast as Clang's (2.8 to 2.9 ns a sphere, from 3.3 to 3.6), and only together. Moving loads from
  memory out of the loop gained little, and would need proof that no store changes them, so that is left out. Clang's own lead does not
  come from vectors or unrolling: without them, and even with `-O1`, its program is as fast. Stepping addresses along (`spheres[i]`) is also left out for now:
  only indexes stay extended. Lifetimes now end exactly where a value is last used, which first went wrong: in `a * f(x)` with `f` inlined, `a` must outlive the
  body of `f`, though both end at the same `)`. Every test passed, and only the picture of the ray tracer was wrong. The random programs now have
  chains of such calls, and find the mistake if it is put back.
- **Left out:** threads, atomics, complex numbers, and decimal floating point, which C23 makes optional.

M1 uses deliberately minimal versions of each stage. Its purpose is to prove the whole path early,
including writing a PE file from the GPU.


### Main risks

| Risk | Response |
|---|---|
| Preprocessor directive walk too slow | `windows.h` takes 0.24 s, once. Going faster needs fewer memory waits per directive |
| Hundreds of small passes dominate small inputs | Merge passes; share sizing kernels; batch files |
| Windows resets the GPU during a long submission | A 5.7 s submission of 47 ms passes survived **[tested]**. Keep each pass short |
| Sorting slows down at large sizes | 64 M items sort at about a fifth of the 1 M rate. It has not mattered so far: 64 MiB of source compiles in 0.26 s of GPU time |
| Driver bugs in large kernels | Keep kernels small; compare with the CPU models. `tools/samecode.py` compares whole executables, after `cut` wrote two wrong bytes only on the GPU. In `walk`, `v & (v - 1)` on a `ulong` was nonzero even for 0; 32 bits work |

## 13. Evidence

| Claim | Test | Result |
|---|---|---|
| GPU-sized passes work | 200 dependent stages, one submission | Correct; 0.48 ms |
| Zero-sized passes are safe | 10 live rounds, then 190 empty | Correct; 0.44 ms |
| Lexer design is right | Python model against Clang | All of about 200,000 tokens match, as qualified in 5.6 |
| Expression method is right | Against precedence climbing | 50,000 of 50,000 match |
| Long submissions survive | 126 passes, 5.7 s, one submission | No GPU reset |
| M3 code is right | Random programs against Clang | 400 of 400 return the same value |
| M4 code is right | Random programs with arrays, pointers, initialisers, `printf` | 600 of 600 print the same output |
| M5 code is right | Random programs with structs, bit-fields, enums, and structs passed and returned by value | 600 of 600 print the same output, including `sizeof` |
| M6 code is right | Random programs with floating point, `switch`, `goto`, and function pointers | 2,000 of 2,000 print the same output. A later run of 3,000 found one error, in bit-field promotion, now fixed; the generator had hidden it by casting nearly every operand |
| M7 broke nothing | 3,000 new random programs | 3,000 of 3,000 print the same output, with fused multiply-add turned off in Clang. With it on, one program differed in the last bit of a `double`; C allows both results |
| M7 matches Clang | 32 Windows headers, including `windows.h` | 718,966 of 718,966 tokens are the same |
| M7 matches Clang on odd input | Random macros, conditions, and redefinitions | All programs that Clang accepts match |
| Expansion is parallel | 23.5 MB, 200,000 functions, one macro call each | 83 ms of GPU time, 5 ms of it expansion |
| M8 compiles 64 MiB in one submission | 2,364 different random programs in one file of 66,883,509 bytes | Same output as Clang; 257 ms of GPU time, longest pass 26 ms, 0.84 s in all. Clang `-O0` took 28.5 s |
| M13 still compiles that much quickly | 2,222 such programs, 65,982,641 bytes | Same output; 391 ms of GPU time, longest pass 37 ms, 0.99 s in all. Clang `-O0` took 23.8 s |
| Too little GPU memory is slow, not fatal | 2,456 programs, 66,992,430 bytes, with 2 GiB of the GPU in use by the desktop | M13.6 took 0.9 to 1.6 s of GPU time, and M13.7 at first 3.0 s, nearly all in `gen_code`. With memory shared as in 4.8, 450 to 620 ms. At 32 MiB, M13.7 takes 233 ms and M13.6 197. M13.8 takes 466 ms and 238 ms. M13.9 at first took 2.9 to 3.7 s, as six tables of 96 MiB just missed fitting in the memory of finished ones: they had slightly more rows, and sizes were compared after rounding up. Now 495 ms and 260 ms |
| Empty passes cost time | `spheres.c`, three attempts of 933 passes each | 4 ms of GPU time in 24 to 30 ms: about 25 µs between passes, even if they have nothing to do. Attempts that only look for headers now stop after the preprocessor, and attempts use the same table memory again: 150 ms in all instead of 200 |
| M8 loads headers quickly | `windows.h`, 276,862 tokens | 251 ms of GPU time for the last attempt, after 13 attempts of 1 to 6 ms. In M7 about a dozen attempts each repeated the walk, at up to 352 ms |
| Calls in kernels are unsafe | `ex_types` with calls, on two inputs | Every lane reached the end of the kernel, yet the pass never completed, with either of two Intel compiler versions. Without calls, both inputs work. The hardware cause is not known |
| M3 is fast | 27 MB, 200,001 functions | 67 ms of GPU time after a 7 ms sizing attempt |
| Several compilers can share a process | Test suite repeated on several threads | 9 of 60 runs lost the device; 0 of 120 after allocation, freeing, and submission took turns |
| `#pragma pack` matches Clang | 1,000 random programs with packed structs, mixed zero-width bit-fields, and sizes of unions; then another 2,267 as one file of 66,986,817 bytes | Same output; the large file took 261 ms of GPU time in one submission |
| Primitives are correct | Against CPU references, 0 to 64 M items | Scan, compact, and stable sort all match |
| `printf` can be imported | Looked up DLL exports | Present in `msvcrt.dll`, absent from `ucrtbase.dll` |

Whole compiler, single runs. The input repeats one small function with a macro call, so real code will differ. "In all"
includes starting the process, and setting up the GPU takes most of it for small files:

| Source | GPU time | In all | Clang `-O0`, in all |
|---|---|---|---|
| 1 KiB | 3.7 ms | 0.09 s | 0.13 s |
| 1 MiB | 7.2 ms | 0.10 s | 0.24 s |
| 8 MiB | 30 ms | 0.19 s | 0.85 s |
| 64 MiB | 225 ms | 0.77 s | not measured |

Primitive speed, best of 8 runs including submission (`arccc bench`):

| Items | Scan | Compact | 32-bit key/value sort |
|---|---|---|---|
| 1 Ki | 0.09 ms | 0.09 ms | 0.26 ms |
| 1 Mi | 0.11 ms | 0.14 ms | 0.58 ms |
| 64 Mi | 1.92 ms | 4.81 ms | 176 ms |

The lexer and expression tests (`tools/models/`) are CPU models. They show that the algorithms are correct, not that they
are fast on the GPU.

**Prior work:** [Pareas](https://github.com/Snektron/pareas), with theses on its
[front end](https://theses.liacs.nl/pdf/2020-2021-VoetterRobin.pdf) and
[back end](https://theses.liacs.nl/pdf/2020-2021-HuijbenMarcel.pdf);
[Co-dfns](https://scholarworks.iu.edu/dspace/items/3ab772c9-92c9-4f59-bd95-40aff99e8c7a/full);
[gpurustc](https://github.com/danusha2345/gpurustc).
