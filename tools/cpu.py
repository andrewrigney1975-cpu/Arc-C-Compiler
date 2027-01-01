"""Compiles C programs with the kernels running on the CPU, and compares with Clang.

Run this on every new or changed kernel BEFORE it runs on the GPU: an endless loop
there cannot be stopped, and has frozen the whole computer. The GPU is still used for
the lexer and preprocessor, so ARCCC.exe must be built from the same kernels.

  python tools/cpu.py ARCCC.exe [--c99|--c11] [--fuzz N] FILE.c...
--fuzz also compiles N damaged copies of each program, which must end without a stray index.
"""
import concurrent.futures, glob, os, re, shutil, subprocess, sys
import gpu
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(ROOT, "target", "cpu"); MODELS = os.path.join(ROOT, "tools", "models")
CLANG = os.environ.get("ARCCC_CLANG", r"C:\Program Files (x86)\Intel\oneAPI\compiler\latest\bin\compiler\clang.exe")
LIB = os.path.join(os.path.dirname(CLANG), "..", "..", "lib")
MODULES = "syntax expr number sizes types gen image diag pp".split()

def newest(paths): return max(map(os.path.getmtime, paths))

def build(exe):
    """Builds the kernels as a program for the CPU, unless it is up to date."""
    out = os.path.join(WORK, "compile.exe"); kernels = glob.glob(os.path.join(ROOT, "kernels", "*"))
    if newest(kernels) > os.path.getmtime(exe): sys.exit(f"{exe} is older than kernels/: run cargo build --release, which does not use the GPU")
    if os.path.exists(out) and newest(kernels + glob.glob(MODELS + "/*") + [__file__]) < os.path.getmtime(out): return out
    generated = [d for d in glob.glob(os.path.join(os.path.dirname(exe), "build", "arccc-*", "out", "kernels")) if os.path.exists(os.path.join(d, "imports.h"))]
    if not generated: sys.exit("run cargo build first: its generated headers are needed")
    src = os.path.join(WORK, "kernels"); shutil.rmtree(src, ignore_errors=True); os.makedirs(src)
    newest_dir = max(generated, key=os.path.getmtime)
    for p in [os.path.join(newest_dir, h) for h in ("lex_tables.h", "imports.h")] + [k for k in kernels if k.endswith((".h", ".cl"))]:
        text = open(p, encoding="utf-8").read()
        open(os.path.join(src, os.path.basename(p)), "w", encoding="utf-8").write(re.sub(r"\b(0x[0-9a-fA-F]+|\d+)(UL|ul)\b", r"\1ULL", text)) # Windows has 32-bit longs
    fields, columns, slots = "", [], []
    for w in (l.split() for l in open(os.path.join(ROOT, "kernels", "tables.txt")) if l.strip() and l[0] != "#"):
        if w[0] == "slots": slots = w[1:]; continue
        for name in w[2:]: fields += f"    global {w[1]} *{name};\n"; columns.append(name)
    open(os.path.join(src, "tables.h"), "w").write("".join(f"#define S_{s} {i}\n" for i, s in enumerate(slots)) + "typedef struct {\n    global uint *st;\n" + fields + "} Ctx;\n")
    open(os.path.join(src, "column_list.h"), "w").write("".join(f'"{n}",\n' for n in columns))
    names, objects = ["tree_build"], []
    flags = ["-g", "-O0", "-w", "-D_CRT_SECURE_NO_WARNINGS", "-I" + src, "-I" + MODELS]
    for m in MODULES:
        names += re.findall(r"^(?:PASS|ONCE)\((\w+)", open(os.path.join(src, m + ".cl"), encoding="utf-8").read(), re.M)
        wrap, obj = os.path.join(WORK, m + ".c"), os.path.join(WORK, m + ".obj")
        open(wrap, "w").write(f'#define MODULE_TABLE\n#include "shim.h"\n#include "{m}.cl"\n')
        subprocess.run([CLANG, *flags, "-c", wrap, "-o", obj], check=True); objects.append(obj)
    open(os.path.join(src, "kernel_list.h"), "w").write("".join(f"K({n})\n" for n in names))
    # Constant tables in shared headers are in several objects, with equal contents.
    subprocess.run([CLANG, *flags, os.path.join(MODELS, "compile.c"), *objects, "-o", out, "-L" + LIB, "-Wl,/dynamicbase:no", "-Wl,/force:multiple", "-Wl,/ignore:4006", "-Wl,/ignore:4088"], check=True, stdout=subprocess.DEVNULL)
    return out

def run(args, timeout=600):
    r = subprocess.run(args, capture_output=True, timeout=timeout)
    return r.returncode, r.stdout.replace(b"\r\n", b"\n")

def damaged(cpu, dump, count, name, failed):
    """Compiles damaged copies in parallel, and lists each place in the kernels that went wrong once."""
    places, ended = {}, 0
    def part(seeds):
        found, done, at = [], 0, seeds.start
        while at < seeds.stop:
            code, text = run([cpu, dump, "fuzz", str(at), str(seeds.stop - at)], 3600); text = text.decode(errors="replace")
            if code == 0: done += seeds.stop - at; break
            m = re.search(r"seed (\d+)", text)
            if not m: found.append((text.strip(), at)); break
            seed = int(m[1]); done += seed - at; at = seed + 1
            code_at = re.search(r"code ([0-9A-F]+)", text); place = text.split(", item")[0].strip()
            if code_at:
                lines = subprocess.run([os.path.join(os.path.dirname(CLANG), "llvm-symbolizer.exe"), "--obj=" + cpu, "0x" + code_at[1]], capture_output=True, text=True).stdout.split("\n")
                place += " stray index at " + " < ".join(f"{fn} {os.path.basename(at_).rsplit(':', 1)[0]}" for fn, at_ in zip(lines[::2], lines[1::2]) if fn)
            found.append((place, seed))
        return found, done
    jobs = max(1, (os.cpu_count() or 2) // 2); step = -(-count // jobs)
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        for found, done in pool.map(part, [range(i, min(i + step, count + 1)) for i in range(1, count + 1, step)]):
            ended += done
            for place, seed in found: places.setdefault(re.sub(r"pass \d+: ", "", place), []).append(seed)
    print(f"{name}: {ended} of {count} damaged programs ended well", flush=True)
    for place, seeds in sorted(places.items(), key=lambda x: -len(x[1])): failed(f"{len(seeds)} x seed {seeds[0]}: {place}")

def main():
    args = sys.argv[1:]; exe = os.path.abspath(args.pop(0)); std = "-std=c23"; first = "attr_clear"; fuzz = 0; files = []
    while args:
        a = args.pop(0)
        if a in ("--c99", "--c11"): std, first = "-std=" + a[2:], "br_flag"
        elif a == "--fuzz": fuzz = int(args.pop(0))
        else: files.append(a)
    os.makedirs(WORK, exist_ok=True); os.environ["TMP"] = os.environ["TEMP"] = WORK
    cpu = build(exe); bad = 0
    dump, ours, back, theirs = (os.path.join(WORK, n) for n in ("t.bin", "ours.exe", "backwards.exe", "theirs.exe"))
    for f in files:
        sources = sorted(glob.glob(f + "/*.c")) if os.path.isdir(f) else [f]
        def failed(why): nonlocal bad; bad += 1; print(f"{f}: {why}", flush=True)
        for p in (dump, ours, back): os.path.exists(p) and os.remove(p)
        r = gpu.run([exe, std, *sources, "-o", os.path.join(WORK, "unused")], text=True, env={**os.environ, "ARCCC_DUMP": f"{first}={dump}"})
        if "0x70000001" in r.stderr: sys.exit(f"{f}: the GPU was reset; stopped")
        if r.returncode: failed(r.stderr.strip()); continue
        r = run([cpu, dump, ours])
        if r[0]: failed(f"code {r[0]}: {r[1].decode(errors='replace').strip()}"); continue
        if run([cpu, dump, back, "backwards"])[0] or open(ours, "rb").read() != open(back, "rb").read(): failed("the result depends on the order of the rows"); continue
        if fuzz: damaged(cpu, dump, fuzz, f, failed)
        if subprocess.run([CLANG, std, "-O0", "-w", "-D_CRT_SECURE_NO_WARNINGS", "-L" + LIB, "-llegacy_stdio_definitions", *sources, "-o", theirs]).returncode: failed("Clang rejects it"); continue
        got, want = run([ours], 20), run([theirs], 20)
        if got != want:
            diff = next(((x, y) for x, y in zip(got[1].split(b"\n"), want[1].split(b"\n")) if x != y), (got[0], want[0]))
            failed(f"got {diff[0]}, want {diff[1]}")
    print(f"{len(files)} programs on the CPU, {bad} problems"); sys.exit(bad > 0)
if __name__ == "__main__": main()
