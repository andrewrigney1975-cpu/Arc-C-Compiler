"""Compares the preprocessor with `clang -E` on the headers installed with Windows.

Usage: python headers.py path/to/arccc.exe [header...]
Without names it takes the C library and windows.h. Both compilers get the same
directories and macros, and Clang does without its own extensions.
"""
import os, re, subprocess, sys, tempfile
from ppfuzz import CLANG, FLAGS, tokens
LIBRARY = """assert ctype errno fenv float inttypes iso646 limits locale math setjmp signal stdarg stdbool stddef stdint stdio stdlib string
    time wchar wctype process io conio direct malloc tchar sys/types sys/stat winsock2 windows""".split()
MACROS = ["_MSC_VER=1944", "_MSC_FULL_VER=194435207", "_MSC_EXTENSIONS=1", "_INTEGRAL_MAX_BITS=64", "_WIN32=1", "_WIN64=1", "_M_X64=100", "_M_AMD64=100",
    "__x86_64__=1", "__arccc__=1"]
EXTENSIONS = ["__has_" + x for x in "builtin feature extension include include_next embed attribute cpp_attribute c_attribute warning declspec_attribute constexpr_builtin".split()] + \
    ["__is_identifier", "__is_target_arch", "__is_target_os"]

def main():
    exe = os.path.abspath(sys.argv[1]); names = sys.argv[2:] or LIBRARY
    out = subprocess.run([CLANG, "-E", "-v", "-x", "c", "nul"], capture_output=True, text=True).stderr
    found = out[out.index("#include <...>"):out.index("End of search list")].split("\n")[1:-1]
    dirs = [d.strip() for d in found if not re.search(r"lib[\\/]clang", d)] # leave out Clang's own
    shared = [x for d in dirs for x in ("-I", d)] + [x for m in MACROS for x in ("-D", m)]
    d = tempfile.mkdtemp(prefix="headers-", dir=os.path.dirname(exe)); os.environ["TMP"] = os.environ["TEMP"] = d
    bad = total = 0
    for name in names:
        path = os.path.join(d, name.replace("/", "_") + ".c"); open(path, "w").write(f"#include <{name}.h>\nint last = __LINE__;\n")
        theirs = subprocess.run([CLANG, *FLAGS, "-w", "-nostdinc", "-undef", *["-U" + x for x in EXTENSIONS], *shared, path], capture_output=True)
        ours = subprocess.run([exe, "-E", "-nostdinc", *shared, path], capture_output=True, timeout=300)
        want, got = tokens(theirs.stdout), tokens(ours.stdout); total += len(want)
        if ours.returncode or theirs.returncode: print(f"{name}: failed  {(ours.stderr or theirs.stderr)[:300].decode(errors='replace')}", flush=True)
        elif want != got: print(f"{name}: differs at token {next((i for i, (x, y) in enumerate(zip(want, got)) if x != y), min(len(want), len(got)))}  {path}", flush=True)
        else: os.remove(path); continue
        bad += 1
        if b"0x70000001" in ours.stderr: sys.exit("stopped: the GPU was reset")
    print(f"{len(names) - bad} of {len(names)} headers match, {total} tokens compared"); sys.exit(bad > 0)
main()
