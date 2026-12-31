"""Compares `#if` conditions with Clang.

Usage: python condfuzz.py path/to/arccc.exe [files] [first seed]
Unlike ppfuzz.py, most conditions here are valid, and each file shows which of
400 groups' branches were taken. `defined` never appears in macros or their
arguments: C leaves the first open, and Clang expands the name after it in the
second, which C does not ask for and arccc does not do.
"""
import os, random, re, subprocess, sys, tempfile
from ppfuzz import CLANG
NAMES = ["A", "B", "C", "D", "E", "F1", "F2", "G1", "G2", "N0", "U1", "U2"]
START = """#define LP (
#define NAME F1
#define CALL(x) NAME(x)
#define PAIR 1, 0
#define PASS2(...) V(__VA_ARGS__)
#define V(x, ...) (x)
#define CAT(a, b) a ## b
#define SELF SELF + 1
#define N0() 1"""

def source(seed):
    r = random.Random(seed)
    def ex(d=0, p=(), inner=False): # p: parameters in scope; inner: in a macro or an argument
        k = r.randrange(12) if d < 4 else r.randrange(4); e = lambda i=inner: ex(d + 1, p, i)
        if p and r.random() < .35: return r.choice(p)
        if k < 2 or (k == 3 and inner): return str(r.randrange(8))
        if k == 2: return r.choice(["A", "B", "C", "D", "E", "U1", "U2"])
        if k == 3: return r.choice(["defined(%s)", "defined %s"]) % r.choice(NAMES)
        if k < 7: return f"({e()} {r.choice(['+', '-', '*', '<', '>', '==', '!=', '&&', '||', '&', '|', '^'])} {e()})"
        if k == 7: return f"F{r.choice('12')}({e(True)})"
        if k == 8: return f"G{r.choice('12')}({e(True)}, {e(True)})"
        if k == 9: return "!" + e()
        if k == 10: return f"({e()} ? {e()} : {e()})"
        return r.choice(["N0()", "LP 1 )", "CALL(3)", "(A)", "F1 (2)", "NAME (1)", "PASS2(PAIR)", "PASS2(1, 2)", "SELF", "F1(F1(1))", "CAT(A, )", "V(1, 2)"])
    lines = START.split("\n")
    for i in range(400):
        for n in r.sample(NAMES[:9], 2):
            lines.append(f"#undef {n}")
            if r.random() < .2: continue
            if n[0] == "F": lines.append(f"#define {n}(x) {ex(2, ('x',), True)}")
            elif n[0] == "G": lines.append(f"#define {n}(x, y) {ex(2, ('x', 'y'), True)}")
            else: lines.append(f"#define {n} {ex(3, (), True) if r.random() < .6 else r.randrange(4)}")
        lines += [f"#if {ex()}", f"yes{i}", f"#elif {ex()}", f"elif{i}", "#else", f"no{i}", "#endif"]
    return lines

def main():
    exe = os.path.abspath(sys.argv[1]); count = int(sys.argv[2]) if len(sys.argv) > 2 else 20; first = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    d = tempfile.mkdtemp(prefix="cond-", dir=os.path.dirname(exe)); os.environ["TMP"] = os.environ["TEMP"] = d; bad = replaced = 0
    for seed in range(first, first + count):
        path = os.path.join(d, f"{seed}.c"); lines = source(seed)
        while True: # replace the conditions that Clang rejects
            open(path, "w", newline="\n").write("\n".join(lines) + "\n")
            a = subprocess.run([CLANG, "-std=c99", "-w", "-E", "-P", path], capture_output=True, text=True)
            wrong = {int(n) for n in re.findall(r"\.c:(\d+):\d+: error", a.stderr)}
            if not wrong: break
            for n in wrong: lines[n - 1] = "#elif 0" if lines[n - 1].startswith("#elif") else "#if 0"
            replaced += len(wrong)
        b = subprocess.run([exe, "-E", path], capture_output=True, text=True, timeout=120)
        if a.returncode or b.returncode or a.stdout.split() != b.stdout.split():
            bad += 1; print(f"seed {seed}: {b.stderr.strip()[:200] or 'a different branch'}  {path}", flush=True)
            if "0x70000001" in b.stderr: sys.exit("stopped: the GPU was reset")
        else: os.remove(path)
    print(f"{count - bad} of {count} files of conditions match, {count * 800 - replaced} conditions compared"); sys.exit(bad > 0)
main()
