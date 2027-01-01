"""Compiles big inputs and compares their output with Clang's.

Usage: python scale.py path/to/arccc.exe [megabytes...]
Each input holds many different programs from fuzz.py, each with its own names,
and a main() that runs them all. Sizes should go up in steps, because the test
stops as soon as something is wrong or a pass runs for long enough to worry
about a GPU reset. A failing input is kept.
"""
import os, re, subprocess, sys, tempfile, time
from fuzz import CLANG, LIB, Gen
FIRST_SEED = 900000
LONG_PASS = 400 # ms; Windows resets the GPU after about 2 s
LIMIT = 64 << 20 # what arccc accepts, including the headers it adds itself
KEEP = set("""printf main int char short long unsigned signed float double void const static struct union enum typedef if else for while do
    switch case default break continue return goto sizeof define pragma pack push pop""".split())
TOKEN = re.compile(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|\.?\d(?:[eEpP][+-]|[\w.])*|[A-Za-z_]\w*|//[^\n]*|/\*.*?\*/', re.S)

def renamed(i):
    def name(m):
        t = m[0]
        return f"{t}_{i}" if (t[0].isalpha() or t[0] == "_") and (t not in KEEP or t == "main") else t
    return TOKEN.sub(name, Gen(FIRST_SEED + i).program())

def program(size):
    parts, n = [], 200
    while True:
        p = renamed(len(parts)); n += len(p) + 50
        if n > size: break
        parts.append(p)
    calls = "".join(f'printf("%d\\n", main_{i}());\n' for i in range(len(parts)))
    return "\n".join(parts) + "\nint main(void) {\n" + calls + "return 0; }\n", len(parts)

def main():
    exe = os.path.abspath(sys.argv[1]); d = tempfile.mkdtemp(prefix="scale-", dir=os.path.dirname(exe)); os.environ["TMP"] = os.environ["TEMP"] = d
    src, a, b = (os.path.join(d, x) for x in ("scale.c", "a.exe", "b.exe"))
    for mb in map(float, sys.argv[2:] or ["1", "4", "16", "64"]):
        text, count = program(min(int(mb * (1 << 20)), LIMIT - 65536)); open(src, "w", newline="\n").write(text)
        t = time.time(); r = subprocess.run([exe, src, "-o", a, "--time"], capture_output=True, text=True, timeout=300); ours = time.time() - t
        if r.returncode: sys.exit(f"{mb:g} MB: arccc failed: {r.stderr[-300:]}  {src}")
        gpu = re.findall(r"GPU time ([\d.]+) ms", r.stderr); passes = re.findall(r"^\s*([\d.]+) ms\s+(\d+) x (\S+)", r.stderr.split("GPU time")[-1], re.M)
        t = time.time(); subprocess.run([CLANG, "-std=c99", "-O0", "-ffp-model=precise", "-ffp-contract=off", "-w", f"-L{LIB}", "-llegacy_stdio_definitions", "-o", b, src], check=True); theirs = time.time() - t
        x, y = ((p.returncode, p.stdout) for p in (subprocess.run([f], capture_output=True, timeout=300) for f in (a, b)))
        slow = max((float(ms) / int(n), name) for ms, n, name in passes)
        print(f"{len(text)} bytes, {count} programs: {'same output' if x == y else 'OUTPUT DIFFERS'}; {len(gpu)} submission(s), last {gpu[-1]} ms of GPU time, "
            f"longest pass {slow[1]} {slow[0]:.1f} ms; {ours:.2f} s in all, clang -O0 {theirs:.1f} s", flush=True)
        if x != y: sys.exit(src)
        if slow[0] > LONG_PASS: sys.exit("stopped: a pass runs too long")
    for f in (src, a, b): os.remove(f)
main()
