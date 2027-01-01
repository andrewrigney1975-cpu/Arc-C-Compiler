"""Records how fast compiled programs run, to follow the effect of optimisations.

  python tools/bench.py ARCCC.exe "WHAT CHANGED" [--runs N]   measures arccc and adds to bench/history.csv
  python tools/bench.py ARCCC.exe --clang [--runs N]          does the same with Clang -O0 and -O2, for comparison
  python tools/bench.py --show                                prints the history

The programs in bench/ must stay as they are, or results can no longer be compared. Run times are the
processor time of the program itself, the best of N runs (3 by default). Every output is compared with Clang's.
"""
import csv, ctypes, datetime, os, subprocess, sys
import gpu
from metrics import ROOT, CLANG, LIB, DLLS, best, code_size
BENCH, WORK = os.path.join(ROOT, "bench"), os.path.join(ROOT, "target", "bench"); LOG = os.path.join(BENCH, "history.csv")
PROGRAMS = [("spheres", ["320", "2", "OUT"]), ("integers", [])]
FIELDS = ["date", "commit", "compiler", "program", "compile_ms", "exe_bytes", "code_bytes", "run_s", "note"]

def run(exe, args, out): # its processor time and everything it wrote
    if os.path.exists(out): os.remove(out)
    p = subprocess.Popen([exe, *(out if a == "OUT" else a for a in args)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    text = p.communicate()[0]; t = (ctypes.c_ulonglong * 4)()
    at = lambda i: ctypes.byref(t, 8 * i)
    if not ctypes.windll.kernel32.GetProcessTimes(ctypes.c_void_p(int(p._handle)), at(0), at(1), at(2), at(3)): raise ctypes.WinError()
    return (t[2] + t[3]) / 1e7, (p.returncode, text, open(out, "rb").read() if "OUT" in args else b"")

def show():
    rows = list(csv.DictReader(open(LOG, encoding="utf-8")))
    for program, _ in PROGRAMS:
        mine = [r for r in rows if r["program"] == program]; fast = [float(r["run_s"]) for r in mine if r["compiler"] == "Clang -O2"]
        print(f"{program}\n  {'date':12}{'commit':10}{'compiler':11}{'compile':>10}{'code':>10}{'run':>10}{'to -O2':>9}  note")
        for r in mine: print(f"  {r['date']:12}{r['commit']:10}{r['compiler']:11}{r['compile_ms']:>7} ms{int(r['code_bytes']):>10,}{float(r['run_s']):>8.2f} s{float(r['run_s']) / fast[-1] if fast else 0:>8.1f}x  {r['note']}")

def main():
    args = sys.argv[1:]
    if args == ["--show"]: return show()
    runs = 3
    if "--runs" in args: i = args.index("--runs"); runs = int(args[i + 1]); del args[i:i + 2]
    arccc, note = os.path.abspath(args[0]), args[1]; os.makedirs(WORK, exist_ok=True); os.environ["TMP"] = os.environ["TEMP"] = WORK
    git = lambda *a: subprocess.run(["git", "-C", ROOT, *a], capture_output=True, text=True).stdout.strip()
    commit = git("rev-parse", "--short", "HEAD") + ("+" if git("status", "--porcelain", "kernels", "src", "include") else "") # +: with changes not committed yet
    clang = [CLANG, "-std=c99", "-w", "-D_CRT_SECURE_NO_WARNINGS", "-L" + LIB, *DLLS]
    compilers = [("Clang -O0", clang + ["-O0"]), ("Clang -O2", clang + ["-O2"])] if note == "--clang" else [("arccc", [arccc])]
    rows = []
    for program, arguments in PROGRAMS:
        source = os.path.join(BENCH, program + ".c"); exe, out = os.path.join(WORK, program + ".exe"), os.path.join(WORK, program + ".out")
        right = os.path.join(WORK, program + "_clang.exe")
        subprocess.run([*clang, "-O2", source, "-o", right], check=True); expected = run(right, arguments, out)[1]
        for name, command in compilers:
            def build():
                line = [*command, source, "-o", exe]; r = gpu.run(line, text=True) if name == "arccc" else subprocess.run(line, capture_output=True, text=True)
                if r.returncode: sys.exit(f"{name}: {r.stderr or r.stdout}")
            build(); built = best(runs, build, exe); times = []
            for _ in range(runs):
                seconds, got = run(exe, arguments, out); times.append(seconds)
                if got != expected: sys.exit(f"{program}: {name} gives a different output. Nothing was recorded")
            rows.append(dict(zip(FIELDS, [datetime.date.today().isoformat(), commit, name, program, round(1000 * built), os.path.getsize(exe), code_size(exe), f"{min(times):.2f}", "" if note == "--clang" else note])))
    new = not os.path.exists(LOG)
    with open(LOG, "a", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, FIELDS, lineterminator="\n")
        if new: w.writeheader()
        w.writerows(rows)
    show()

if __name__ == "__main__": main()
