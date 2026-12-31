"""Compares arccc with Clang on random programs.

Usage: python fuzz.py path/to/arccc.exe [count] [first seed]
Programs avoid undefined behaviour: unsigned arithmetic, masked shifts, and
guarded division. A failing program is kept and its path printed.
"""
import os, random, subprocess, sys, tempfile
CLANG = os.environ.get("ARCCC_CLANG", r"C:\Program Files (x86)\Intel\oneAPI\compiler\latest\bin\compiler\clang.exe")
# Intel's Clang links against its own libraries.
LIB = os.path.normpath(os.path.join(os.path.dirname(CLANG), "..", "..", "lib"))
TYPES = ["char", "unsigned char", "short", "unsigned short", "int", "unsigned", "long long", "unsigned long long"]

class Gen:
    def __init__(s, seed):
        s.r = random.Random(seed); s.funcs = []; s.n = 0
    def const(s):
        v = s.r.choice([s.r.randint(0, 9), s.r.randint(0, 300), s.r.getrandbits(31), s.r.getrandbits(63)])
        return s.r.choice([str(v), hex(v)]) + s.r.choice(["", "u", "ull"])
    def expr(s, d, vs):
        r = s.r
        if d <= 0 or r.random() < .15: return r.choice(vs) if vs and r.random() < .7 else s.const()
        e = lambda: s.expr(d - 1, vs)
        u = lambda: f"((unsigned long long)({e()}))" if r.random() < .5 else f"((unsigned)({e()}))"
        k = r.randrange(14)
        if k < 4: return f"({u()} {r.choice('+-*')} {u()})"
        if k == 4: return f"{u()} {r.choice('/%')} ({u()} | 1)"
        if k == 5: return f"({e()} {r.choice('&|^')} {e()})"
        if k == 6: return f"({u()} {r.choice(['<<', '>>'])} ({e()} & 31))"
        if k == 7: return f"({e()} {r.choice(['<', '>', '<=', '>=', '==', '!='])} {e()})"
        if k == 8: return f"({e()} {r.choice(['&&', '||'])} {e()})"
        if k == 9: return f"({e()} ? {e()} : {e()})"
        if k == 10: return f"{r.choice(['-', '~'])}{u()}" if r.random() < .7 else f"!({e()})"
        if k == 11: return f"(({r.choice(TYPES)}){r.choice([s.const(), '(' + e() + ')', '(' + e() + ')'])})"
        if k == 12 and s.funcs:
            f, n = r.choice(s.funcs)
            return f"{f}({', '.join(e() for _ in range(n))})"
        return f"({e()}, {e()})"
    def block(s, d, vs, wr, loops):
        r, out, vs, wr = s.r, [], list(vs), list(wr)
        for _ in range(r.randint(1, 4)):
            k = r.randrange(9)
            if k < 2:
                s.n += 1; v = f"v{s.n}"
                out.append(f"{r.choice(TYPES)} {v} = {s.expr(3, vs)};"); vs.append(v); wr.append(v)
            elif k < 4 and wr: out.append(f"{r.choice(wr)} {r.choice(['=', '^=', '&=', '|='])} {s.expr(3, vs)};")
            elif k == 4 and wr: out.append(f"{r.choice(wr)} = {s.expr(2, vs)} + (unsigned){r.choice(wr)};")
            elif k == 5 and d: out.append(f"if ({s.expr(2, vs)}) {s.block(d-1, vs, wr, loops)}" + (f" else {s.block(d-1, vs, wr, loops)}" if r.random() < .5 else ""))
            elif k == 6 and d:
                s.n += 1; i = f"i{s.n}"
                out.append(f"for (int {i} = 0; {i} < {r.randint(1, 5)}; {i}++) {s.block(d-1, vs + [i], wr, True)}")
            elif k == 7 and d:
                s.n += 1; i = f"i{s.n}"
                out.append(f"{{ int {i} = {r.randint(1, 5)}; {r.choice([f'while ({i}-- > 0) @', f'do @ while (--{i} > 0);'])} }}".replace("@", s.block(d-1, vs + [i], wr, True)))
            elif k == 8 and loops and r.random() < .4: out.append(f"if ({s.expr(1, vs)}) {r.choice(['break', 'continue'])};")
        return "{ " + "\n".join(out) + " }"
    def program(s):
        text = ""
        for i in range(s.r.randint(2, 6)):
            n = s.r.randint(0, 6); ps = [f"p{j}" for j in range(n)]
            sig = ", ".join(f"{s.r.choice(TYPES)} {p}" for p in ps) or "void"
            text += f"{s.r.choice(TYPES)} f{i}({sig}) {{ unsigned long long acc = {s.const()};\n{s.block(2, ps + ['acc'], ps + ['acc'], False)}\nreturn acc ^ ({s.expr(3, ps + ['acc'])}); }}\n"
            s.funcs.append((f"f{i}", n))
        text += "int main() { unsigned long long h = 7;\n"
        for f, n in s.funcs:
            for _ in range(3): text += f"h = h * 31 + {f}({', '.join(s.const() for _ in range(n))});\n"
        return text + "return (int)(h ^ (h >> 32)); }\n"

def main():
    exe = os.path.abspath(sys.argv[1]); count = int(sys.argv[2]) if len(sys.argv) > 2 else 100; first = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    d = tempfile.mkdtemp(prefix="fuzz-", dir=os.path.dirname(exe)); bad = 0
    for seed in range(first, first + count):
        src = os.path.join(d, f"{seed}.c"); a, b = src[:-2] + "-a.exe", src[:-2] + "-b.exe"
        open(src, "w").write(Gen(seed).program())
        subprocess.run([CLANG, "-std=c99", "-O1", "-w", f"-L{LIB}", "-o", b, src], check=True)
        r = subprocess.run([exe, src, "-o", a], capture_output=True, text=True)
        if r.returncode: print(f"seed {seed}: arccc failed: {r.stderr.strip()[:200]}  {src}"); bad += 1; continue
        try: x, y = (subprocess.run([p], timeout=20).returncode for p in (a, b))
        except subprocess.TimeoutExpired: print(f"seed {seed}: timeout {src}"); bad += 1; continue
        if x != y: print(f"seed {seed}: got {x}, want {y}  {src}"); bad += 1
        else: [os.remove(p) for p in (src, a, b)]
    print(f"{count - bad} of {count} programs match"); sys.exit(bad > 0)
main()
