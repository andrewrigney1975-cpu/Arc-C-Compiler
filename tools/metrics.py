"""Compares arccc with Clang on one program: time to compile, size, and speed of the result.

  python tools/metrics.py ARCCC.exe [--std=c99] [--runs N] FILE.c [ARGUMENTS FOR THE PROGRAM...]
An argument OUT becomes the name of a file, whose contents are compared as well. Close other
programs first: the times are the best of N runs (3 by default), from start to end.
"""
import os, struct, subprocess, sys, time
import gpu
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); WORK = os.path.join(ROOT, "target", "metrics")
CLANG = os.environ.get("ARCCC_CLANG", r"C:\Program Files (x86)\Intel\oneAPI\compiler\latest\bin\compiler\clang.exe")
LIB = os.path.normpath(os.path.join(os.path.dirname(CLANG), "..", "..", "lib"))
DLLS = ["-fms-runtime-lib=dll", "-Wl,/nodefaultlib:libcmt,/nodefaultlib:libucrt,/nodefaultlib:libvcruntime"]

def code_size(path): # of the section with machine code
    d = open(path, "rb").read(); at = struct.unpack_from("<I", d, 60)[0] + 4
    count, header = struct.unpack_from("<H", d, at + 2)[0], struct.unpack_from("<H", d, at + 16)[0]
    return sum(struct.unpack_from("<I", d, at + 20 + header + 40 * i + 8)[0] for i in range(count) if d[at + 20 + header + 40 * i:][:5] == b".text")

def best(runs, action, output=None): # a virus scanner may check an old output before it is replaced, so that goes first
    times = []
    for _ in range(runs):
        if output and os.path.exists(output): os.remove(output)
        start = time.perf_counter(); action(); times.append(time.perf_counter() - start)
    return min(times)

def main():
    args = sys.argv[1:]; arccc = os.path.abspath(args.pop(0)); std, runs = "-std=c99", 3
    while args and args[0].startswith("--"):
        a = args.pop(0)
        if a == "--runs": runs = int(args.pop(0))
        else: std = a[1:]
    source, args = args[0], args[1:]; os.makedirs(WORK, exist_ok=True); os.environ["TMP"] = os.environ["TEMP"] = WORK
    clang = [CLANG, std, "-w", "-D_CRT_SECURE_NO_WARNINGS", "-L" + LIB]
    builds = [("arccc", [arccc, std]), ("Clang -O0", clang + ["-O0"] + DLLS), ("Clang -O2", clang + ["-O2"] + DLLS), ("Clang -O2, library inside", clang + ["-O2"])]
    print(f"{os.path.basename(source)} {' '.join(args)}\n{'':28}{'compile':>10}{'.exe':>12}{'code':>12}{'run':>11}", flush=True)
    first = None
    for k, (name, command) in enumerate(builds):
        exe, out = os.path.join(WORK, f"{k}.exe"), os.path.join(WORK, f"{k}.out")
        def compile():
            line = [*command, source, "-o", exe]; r = subprocess.run(line, capture_output=True, text=True) if k else gpu.run(line, text=True)
            if r.returncode: sys.exit(f"{name}: {r.stderr or r.stdout}")
        compile(); built = best(runs, compile, exe); result = []
        def run():
            r = subprocess.run([exe, *(out if a == "OUT" else a for a in args)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            result[:] = [r.returncode, r.stdout, open(out, "rb").read() if "OUT" in args else b""]
        ran = best(runs, run); first = first or list(result)
        print(f"{name:28}{1000 * built:>7.0f} ms{os.path.getsize(exe):>12,}{code_size(exe):>12,}{ran:>9.2f} s{'' if result == first else '   DIFFERENT OUTPUT'}", flush=True)

if __name__ == "__main__": main()
