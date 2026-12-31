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
        s.r = random.Random(seed); s.funcs = []; s.n = 0; s.arrays = []; s.scalars = []; s.types = {}; s.shared = 0; s.structs = []; s.fields = []
    def const(s):
        v = s.r.choice([s.r.randint(0, 9), s.r.randint(0, 300), s.r.getrandbits(31), s.r.getrandbits(63)])
        return s.r.choice([str(v), hex(v)]) + s.r.choice(["", "u", "ull"])
    # C leaves the order of calls within an expression open, so functions only
    # read shared variables. main() writes them.
    def element(s, d, vs, write=False):
        """An lvalue inside some array, reached in one of several ways."""
        own = s.arrays[s.shared:] if write else s.arrays
        a, i = s.r.choice(own), f"(({s.expr(d - 1, vs)}) & 7)"
        return s.r.choice([f"{a}[{i}]", f"{a}[{i}]", f"*({a} + {i})", f"{i}[{a}]", f"(&{a}[7])[-(int){i}]", f"*&{a}[{i}]"])
    # Structs: each is (tag, members), a member is (path, type) for a scalar.
    def struct(s, k):
        text, paths = f"struct s{k} {{ ", []
        for m in range(s.r.randint(1, 6)):
            t, c = s.r.choice(TYPES), s.r.randrange(8)
            if c < 3:
                w = s.r.randint(1, {"c": 8, "s": 16, "i": 32, "l": 64}[t.replace("unsigned ", "").replace("unsigned", "int")[0]])
                text += f"{t} m{m} : {w}; "; paths.append(f".m{m}")
                if s.r.random() < .1: text += f"{t} : {s.r.choice([0, 1])}; "
            elif c == 3: text += f"{t} m{m}[3]; "; paths += [f".m{m}[{i}]" for i in range(3)]
            elif c == 4 and s.structs:
                j = s.r.randrange(len(s.structs)); text += f"struct s{j} m{m}; "; paths += [f".m{m}{p}" for p in s.structs[j]]
            else: text += f"{t} m{m}; "; paths.append(f".m{m}")
        s.structs.append(paths)
        return text + "};\n"
    def values(s, k): return "{" + ", ".join(s.const() for _ in range(s.r.randint(1, len(s.structs[k])))) + "}"
    def init(s):
        k = s.r.randrange(4)
        if k == 0: return ""
        if k == 1: return " = {" + ", ".join(s.const() for _ in range(s.r.randint(1, 8))) + "}"
        if k == 2: return f" = {{{s.const()}, [{s.r.randint(2, 6)}] = {s.const()}, {s.const()}}}"
        return " = {" + ", ".join(f"[{i}] = {s.const()}" for i in s.r.sample(range(8), 3)) + "}"
    def expr(s, d, vs):
        r = s.r
        if d > 0 and s.arrays and r.random() < .12: return s.element(d, vs)
        if s.fields and r.random() < .15: return r.choice(s.fields)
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
            k = r.randrange(12)
            if k == 9 and s.arrays[s.shared:]:
                out.append(f"{s.element(2, vs, True)} {r.choice(['=', '^=', '+=', '|='])} (unsigned)({s.expr(2, vs)});")
            elif k == 10:
                s.n += 1; a = f"a{s.n}"
                t = r.choice(TYPES); s.types[a] = t
                out.append(f"{'static ' if not s.shared and r.random() < .3 else ''}{t} {a}[8]{s.init() or ' = {0}'};")
                s.arrays.append(a); out.append(s.block(max(d - 1, 0), vs, wr, loops)); s.arrays.pop()
            elif k == 11 and s.arrays[s.shared:]:
                s.n += 1; p = f"q{s.n}"; a = r.choice(s.arrays[s.shared:])
                out.append(f"{{ {s.types[a]} *{p} = {a} + {r.randint(0, 3)}; {r.choice([f'(*{p})++', f'*{p}++ ^= 5, --*{p}', f'++{p}; *{p} = {p}[-1]', f'++{p}[({s.expr(1, vs)}) & 3]'])}; }}")
            elif k < 2:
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
        text = "int printf(const char *, ...);\n"
        for _ in range(s.r.randint(0, 3)):
            s.n += 1; a = f"g{s.n}"; t = s.types[a] = s.r.choice(TYPES)
            text += f"{s.r.choice(['', 'static '])}{t} {a}[8]{s.init()};\n"; s.arrays.append(a)
        for _ in range(s.r.randint(0, 3)):
            s.n += 1; g = f"g{s.n}"; s.scalars.append(g)
            text += f"{s.r.choice(['', 'static '])}{s.r.choice(TYPES)} {g}{s.r.choice(['', ' = ' + s.const()])};\n"
        objects = []
        for k in range(s.r.randint(0, 3)):
            text += s.struct(k); s.n += 1; o = f"o{s.n}"; objects.append((o, k))
            text += f"{s.r.choice(['', 'static '])}struct s{k} {o}{s.r.choice(['', ' = ' + s.values(k)])};\n"
        if s.r.random() < .5:
            text += f"enum {{ E1, E2 = {s.r.randint(-9, 9)}, E3, E4 = E3 * 2 + (int)sizeof(int[E2 * E2 + 1]) }};\n"; s.scalars_ro = ["E1", "E2", "E3", "E4"]
        else: s.scalars_ro = []
        s.fields = [o + p for o, k in objects for p in s.structs[k]] + s.scalars_ro
        for o, k in objects:
            a, b = s.r.choice(s.structs[k]), s.r.choice(s.structs[k]); keep = s.fields
            s.fields = keep + ["a" + a, "b->" + b[1:]]
            text += f"struct s{k} mk{k}(struct s{k} a, {s.r.choice(TYPES)} x, struct s{k} *b) {{ a{a} {s.r.choice(['=', '+=', '^='])} (unsigned)({s.expr(2, ['x'])}); {s.r.choice(['return a;', 'if (x & 1) return *b; return a;', f'struct s{k} c = a; c{b} = (unsigned)x; return c;'])} }}\n"
            s.fields = keep
        s.shared = len(s.arrays)
        for i in range(s.r.randint(2, 6)):
            n = s.r.randint(0, 6); ps = [f"p{j}" for j in range(n)]
            sig = ", ".join(f"{s.r.choice(TYPES)} {p}" for p in ps) or "void"
            text += f"{s.r.choice(TYPES)} f{i}({sig}) {{ unsigned long long acc = {s.const()};\n{s.block(2, ps + ['acc'] + s.scalars, ps + ['acc'], False)}\nreturn acc ^ ({s.expr(3, ps + ['acc'] + s.scalars)}); }}\n"
            s.funcs.append((f"f{i}", n))
        text += "int main() { unsigned long long h = 7;\n"
        s.shared = 0; text += s.block(3, s.scalars + ['h'], s.scalars + ['h'], False) + "\n"
        for o, k in objects:
            w = s.r.choice(s.structs[k])
            for _ in range(3):
                text += s.r.choice([f"{o} = mk{k}({o}, {s.expr(2, s.scalars)}, &{o});", f"{o} = mk{k}(mk{k}({o}, 1, &{o}), 2, &(struct s{k}){s.values(k)});",
                    f"{o}{w} {s.r.choice(['=', '+=', '|=', '^='])} (unsigned)({s.expr(2, s.scalars)});", f"{{ struct s{k} t = {s.values(k)}, *p = &t; h += (unsigned long long)(p->{w[1:]} = {s.const()}); *p = {o}; {o} = t; }}",
                    f"h ^= (unsigned long long)mk{k}({o}, 3, &{o}){w};", f"{{ struct s{k} t[2] = {{{o}, {s.values(k)}}}; {o} = t[{s.expr(1, s.scalars)} ? 0 : 1]; }}"]) + "\n"
        for f, n in s.funcs:
            for _ in range(3): text += f"h = h * 31 + {f}({', '.join(s.const() for _ in range(n))});\n"
        for g in s.scalars: text += f'printf("{g} %lld\\n", (long long){g});\n'
        for o, k in objects:
            text += f'printf("{o} size %d\\n", (int)sizeof {o});\n'
            for p in s.structs[k]: text += f'printf("{o}{p} %lld\\n", (long long){o}{p});\n'
        for a in s.arrays: text += f'for (int i = 0; i < 8; i++) printf("{a}[%d] %lld\\n", i, (long long){a}[i]);\n'
        return text + "return (int)(h ^ (h >> 32)); }\n"

def main():
    exe = os.path.abspath(sys.argv[1]); count = int(sys.argv[2]) if len(sys.argv) > 2 else 100; first = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    d = tempfile.mkdtemp(prefix="fuzz-", dir=os.path.dirname(exe)); bad = 0
    for seed in range(first, first + count):
        src = os.path.join(d, f"{seed}.c"); a, b = src[:-2] + "-a.exe", src[:-2] + "-b.exe"
        open(src, "w").write(Gen(seed).program())
        subprocess.run([CLANG, "-std=c99", "-O1", "-w", f"-L{LIB}", "-llegacy_stdio_definitions", "-o", b, src], check=True)
        r = subprocess.run([exe, src, "-o", a], capture_output=True, text=True)
        if r.returncode: print(f"seed {seed}: arccc failed: {r.stderr.strip()[:200]}  {src}"); bad += 1; continue
        try: x, y = ((r.returncode, r.stdout) for r in (subprocess.run([p], timeout=20, capture_output=True) for p in (a, b)))
        except subprocess.TimeoutExpired: print(f"seed {seed}: timeout {src}"); bad += 1; continue
        if x != y: print(f"seed {seed}: output differs  {src}"); bad += 1
        else: [os.remove(p) for p in (src, a, b)]
    print(f"{count - bad} of {count} programs match"); sys.exit(bad > 0)
main()
