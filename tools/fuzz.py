"""Compares arccc with Clang on random programs.

Usage: python fuzz.py path/to/arccc.exe [count] [first seed]
Programs avoid undefined behaviour: unsigned arithmetic, masked shifts, and
guarded division. A failing program is kept and its path printed.
Each lost device is a GPU reset, and many in quick succession can hang Windows,
so the run stops at the first one. `arccc --time` names the pass.
"""
import os, random, subprocess, sys, tempfile
import gpu
CLANG = os.environ.get("ARCCC_CLANG", r"C:\Program Files (x86)\Intel\oneAPI\compiler\latest\bin\compiler\clang.exe")
# Intel's Clang links against its own libraries.
LIB = os.path.normpath(os.path.join(os.path.dirname(CLANG), "..", "..", "lib"))
TYPES = ["char", "unsigned char", "short", "unsigned short", "int", "unsigned", "long long", "unsigned long long"]

class Gen:
    def __init__(s, seed):
        s.r = random.Random(seed); s.funcs = []; s.n = 0; s.arrays = []; s.scalars = []; s.types = {}; s.shared = 0; s.in_main = False; s.structs = []; s.fields = []; s.reals = []; s.real_funcs = []; s.small = []
    def const(s):
        v = s.r.choice([s.r.randint(0, 9), s.r.randint(0, 300), s.r.getrandbits(31), s.r.getrandbits(63)])
        return s.r.choice([str(v), hex(v)]) + s.r.choice(["", "u", "ull"])
    # C leaves the order of calls within an expression open, so functions only
    # read shared variables and keep no state of their own. main() writes them.
    def element(s, d, vs, write=False):
        """An lvalue inside some array, reached in one of several ways."""
        own = s.arrays[s.shared:] if write else s.arrays
        if s.small and s.r.random() < .5: return f"{s.r.choice(own)}[{s.r.choice(s.small)}]" # the variable of a loop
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
                if s.r.random() < .2: text += f"{s.r.choice([t, s.r.choice(TYPES)])} : {s.r.choice([0, 1])}; "
            elif c == 3: text += f"{t} m{m}[3]; "; paths += [f".m{m}[{i}]" for i in range(3)]
            elif c == 4 and s.structs:
                j = s.r.randrange(len(s.structs)); text += f"struct s{j} m{m}; "; paths += [f".m{m}{p}" for p in s.structs[j]]
            else: text += f"{t} m{m}; "; paths.append(f".m{m}")
        s.structs.append(paths)
        text += "};\n"
        # Layout alone is compared for a union, as its members share their bytes.
        members = "".join(f"{t} u{m}{s.r.choice(['', f' : {s.r.randint(1, 8)}', f' : {s.r.randint(1, 8)}; {s.r.choice(TYPES)} : 0'])}; " for m, t in enumerate(s.r.choices(TYPES, k=s.r.randint(1, 4))))
        text += f"union u{k} {{ {members}}};\nstruct w{k} {{ char c; union u{k} u; char d; struct s{k} s; }};\n"
        return s.pack(text)
    def pack(s, text):
        """Packs the structs in `text`, in one of several ways. The setting may last beyond them."""
        r = s.r; n = r.choice([1, 1, 2, 4, 8, 16]); k = r.randrange(8)
        if k < 3: return text
        if k < 5: return f"#pragma pack(push, {n})\n{text}#pragma pack(pop)\n"
        if k == 5: return f"#pragma pack({n})\n{text}{r.choice(['#pragma pack()', '#pragma pack(0)', ''])}\n"
        if k == 6: return f"#pragma pack(push, here, {n})\n#pragma pack(push)\n#pragma pack({r.choice([1, 2, 4])})\n{text}#pragma pack(pop, here{r.choice(['', ', 2'])})\n"
        return f"#define PACK{s.n} {n}\n#pragma pack(push, PACK{s.n})\n{text}#pragma pack(pop, {r.choice([1, 2, 4, 8])})\n"
    def values(s, k): return "{" + ", ".join(s.const() for _ in range(s.r.randint(1, len(s.structs[k])))) + "}"
    def init(s):
        k = s.r.randrange(4)
        if k == 0: return ""
        if k == 1: return " = {" + ", ".join(s.const() for _ in range(s.r.randint(1, 8))) + "}"
        if k == 2: return f" = {{{s.const()}, [{s.r.randint(2, 6)}] = {s.const()}, {s.const()}}}"
        return " = {" + ", ".join(f"[{i}] = {s.const()}" for i in s.r.sample(range(8), 3)) + "}"
    def real_const(s):
        r = s.r; k = r.randrange(8)
        if k == 0: return r.choice(["0.0", "1.0", ".5", "3.", "1e308", "5e-324", "2.2250738585072014e-308", "0x1.8p-3", "0x.fffp10", "1e-400", "0.1f", "3.4e38f", "1e-45f"])
        text = "".join(r.choice("0123456789") for _ in range(r.randint(1, 25)))
        i = r.randint(0, len(text)); text = text[:i] + "." + text[i:]
        if r.random() < .5: text += f"e{r.choice(['', '+', '-'])}{r.randint(0, r.choice([5, 40, 300]))}"
        return text + r.choice(["", "", "", "f", "L"])
    def real(s, d, vs, fold=False):
        """A floating expression. With fold it is a constant one."""
        r = s.r
        if d <= 0 or r.random() < .2: return r.choice(s.reals) if s.reals and not fold and r.random() < .6 else s.real_const()
        e = lambda: s.real(d - 1, vs, fold)
        k = r.randrange(9)
        if k < 5: return f"({e()} {r.choice('+-*/')} {e()})"
        if k == 5: return f"(- {e()})" if r.random() < .5 else f"({r.choice(['float', 'double'])}){e()}"
        if k == 6: return f"({e()} {r.choice(['<', '>=', '==', '!='])} {e()} ? {e()} : {e()})"
        if k == 7: return f"({r.choice(['double', 'float'])})({s.const() if fold else s.expr(d - 1, vs)})"
        if s.real_funcs and not fold: return f"{r.choice(s.real_funcs)}({e()}, {s.expr(d - 1, vs)}, {e()})"
        return f"({e()} + {s.r.randint(-9, 9)})"
    def expr(s, d, vs):
        r = s.r
        if d > 0 and s.reals and r.random() < .1:
            return f"clip({s.real(d - 1, vs)})" if r.random() < .5 else f"({s.real(d - 1, vs)} {r.choice(['<', '>', '<=', '>=', '==', '!='])} {s.real(d - 1, vs)})"
        if d > 0 and s.arrays and r.random() < .12: return s.element(d, vs)
        if s.fields and r.random() < .15:
            f = r.choice(s.fields) # without casts, a comparison depends on how the field was promoted
            return f if d <= 0 or r.random() < .6 else f"({f} {r.choice(['<', '>', '<=', '>=', '==', '!='])} {r.choice(['-5', '-1', r.choice(s.fields), s.expr(d - 1, vs)])})"
        if d <= 0 or r.random() < .15: return r.choice(vs) if vs and r.random() < .7 else s.const()
        e = lambda: s.expr(d - 1, vs)
        u = lambda: f"((unsigned long long)({e()}))" if r.random() < .5 else f"((unsigned)({e()}))"
        k = r.randrange(14)
        if k < 4: return f"({u()} {r.choice('+-*')} {u()})"
        if k == 4 and r.random() < .5: # by a constant, which takes no division
            t, n = r.choice([("int", 31), ("unsigned", 32), ("long long", 63), ("unsigned long long", 64)])
            v = r.choice([r.randint(2, 20), 1 << r.randint(1, n - 1), max(2, r.getrandbits(r.randint(2, n))), (1 << r.randint(2, n)) - 1])
            return f"(({t})({e()}) {r.choice('/%')} {'-' if n & 1 and r.random() < .4 else ''}{v}{'' if n == 31 else 'u' if n == 32 else 'll' if n == 63 else 'ull'})"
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
            k = r.randrange(15)
            if k == 12:
                cases = r.sample(range(8), r.randint(1, 5)); body = ""
                for c in cases:
                    body += f"case {c}{r.choice(['', 'u', 'll', ' + 0'])}: {s.block(max(d - 1, 0), vs, wr, loops)} {r.choice(['break;', 'break;', ''])}\n"
                    if r.random() < .2 and "default" not in body: body += f"default: {s.block(0, vs, wr, loops)}\n"
                out.append(f"switch (({r.choice(['int', 'long long', 'unsigned char'])})({s.expr(2, vs)}) & {r.choice([7, 15])}) {{ {body} }}"); continue
            if k == 13:
                s.n += 1; l = f"L{s.n}"
                out.append(f"if ({s.expr(1, vs)}) goto {l};\n{s.block(max(d - 1, 0), vs, wr, False)}\n{l}: ;"); continue
            if k == 14 and s.in_main and s.reals:
                out.append(f"{r.choice(s.reals)} {r.choice(['=', '+=', '-=', '*='])} {s.real(3, vs)};" if r.random() < .8 else f"{r.choice(s.reals)}{r.choice(['++', '--'])};"); continue
            if k == 9 and s.arrays[s.shared:]:
                out.append(f"{s.element(2, vs, True)} {r.choice(['=', '^=', '+=', '|='])} (unsigned)({s.expr(2, vs)});")
            elif k == 10:
                s.n += 1; a = f"a{s.n}"
                t = r.choice(TYPES); s.types[a] = t
                out.append(f"{'static ' if s.in_main and r.random() < .3 else ''}{t} {a}[8]{s.init() or ' = {0}'};")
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
                s.small.append(i); body = s.block(d-1, vs + [i], wr, True); s.small.pop()
                out.append(f"for (int {i} = 0; {i} < {r.randint(1, 5)}; {i}++) {body}")
            elif k == 7 and d:
                s.n += 1; i = f"i{s.n}"
                out.append(f"{{ int {i} = {r.randint(1, 5)}; {r.choice([f'while ({i}-- > 0) @', f'do @ while (--{i} > 0);'])} }}".replace("@", s.block(d-1, vs + [i], wr, True)))
            elif k == 8 and loops and r.random() < .4: out.append(f"if ({s.expr(1, vs)}) {r.choice(['break', 'continue'])};")
        return "{ " + "\n".join(out) + " }"
    def ending(s, leave):
        """The last statement of a function, which may be at the end of loops too."""
        return s.r.choice(["@", "@", "@", "for (;;) @", "while (acc | 1) @", "for (; acc | 1; acc++) @", "do @ while (1);", "if (acc & 1) @ else while (1) for (;;) @", "while (1) { if (acc & 1) @ acc++; }"]).replace("@", leave)
    def chains(s):
        """Small functions that call each other and keep many values at once, so that inlined copies compete for registers."""
        r, text, made = s.r, "typedef struct { double x, y, z; } V3;\nstatic V3 v3(double x, double y, double z) { V3 v; v.x = x; v.y = y; v.z = z; return v; }\n", []
        for i in range(r.randint(3, 7)):
            t = r.choice(["double", "double", "float", "unsigned", "unsigned long long", "V3"]); own = ["x", "y"]; real = t in ("double", "float")
            mine = [f for f, u in made if u == t]
            def atom(): return r.choice(own) if r.random() < .8 else f"({t}){r.randint(1, 9)}"
            def value(d):
                if d <= 0 or r.random() < .15: return atom()
                k = r.randrange(10)
                if k < 4 and mine: return f"{r.choice(mine)}({value(d - 1)}, {value(d - 2)})"
                if k == 4: return f"-({value(d - 1)})"
                if k == 5: return f"({t})({'float' if real else 'unsigned short'})({value(d - 1)})"
                if k == 6: return f"({value(d - 1)} < {value(d - 1)} ? {value(d - 1)} : {value(d - 1)})"
                return f"({value(d - 1)} {r.choice('+-*')} {value(d - 1)})"
            def vector(d):
                if d <= 0 or r.random() < .1: return r.choice(own)
                if mine and r.random() < .5: return f"{r.choice(mine)}({vector(d - 1)}, {vector(d - 2)})"
                member = lambda: f"{r.choice(own)}.{r.choice('xyz')}"
                part = lambda: f"{member()} {r.choice('+-*')} {member() if r.random() < .5 else str(r.randint(1, 9)) + '.5'}"
                return f"v3({part()}, {part()}, {part()})"
            make = vector if t == "V3" else value
            body = ""
            for j in range(r.randint(0, 6)):
                k = r.randrange(6); a = f"l{j}"
                if k < 4 or t == "V3": body += f"{t} {a} = {make(2)}; "
                elif k == 4:
                    step = f"{a} {r.choice(['=', '+=', '*=', '-='])} {value(1)}"
                    body += f"{t} {a} = {atom()}; {{ int i; for (i = 0; i < {r.randint(1, 4)}; i++, {step}) {r.choice(own)} {r.choice(['=', '+=', '-='])} {value(2)}; }} "
                else: body += f"{t} {a}; {a} = ({r.choice(own)} {r.choice(['=', '+='] if t != 'V3' else ['='])} {atom()}, {value(2)}); "
                own.append(a)
                if r.random() < .25: body += f"{r.choice(own)} = {make(2)}; "
                if r.random() < .15 and t != "V3": body += f"if ({atom()} > {atom()}) return {value(2)}; "
            text += f"{r.choice(['static ', 'static ', ''])}{t} c{i}({t} x, {t} y) {{ {body}return {make(3)}; }}\n"; made.append((f"c{i}", t))
        show = ""
        for f, t in made:
            for _ in range(2):
                n = [r.randint(-9, 9) for _ in range(6)]
                if t == "V3": show += f'{{ V3 v = {f}(v3({n[0]}, {n[1]}, {n[2]}), v3({n[3]}, {n[4]}, {n[5]})); printf("{f} %016llx %016llx %016llx\\n", bits(v.x), bits(v.y), bits(v.z)); }}\n'
                elif t in ("double", "float"): show += f'printf("{f} %016llx\\n", bits({f}({n[0]}, {n[1]})));\n'
                else: show += f'printf("{f} %llu\\n", (unsigned long long){f}({n[0]}, {n[1]}));\n'
        return text, show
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
        text += "typedef union { double d; unsigned long long u; } Bits;\nstatic unsigned long long bits(double d) { Bits b; b.d = d; return d != d ? 1 : b.u; }\n"
        more, show = s.chains() if s.r.random() < .5 else ("", "")
        text += "static int clip(double d) { return d > -2e9 && d < 2e9 ? (int)d : 7; }\n"
        text += more
        if s.r.random() < .7:
            for _ in range(3): s.n += 1; g = f"r{s.n}"; text += f"{s.r.choice(['double', 'float'])} {g} = {s.real(3, [], True)};\n"; s.reals.append(g)
            for i in range(2):
                keep = s.reals; s.reals = keep + ["x", "y"]
                text += f"{s.r.choice(['double', 'float'])} fr{i}({s.r.choice(['double', 'float'])} x, {s.r.choice(TYPES)} n, {s.r.choice(['double', 'float'])} y) {{ return {s.real(3, ['n'])}; }}\n"
                s.reals = keep; s.real_funcs.append(f"fr{i}")
        for i in range(s.r.randint(2, 6)):
            n = s.r.randint(0, 6); ps = [f"p{j}" for j in range(n)]
            sig = ", ".join(f"{s.r.choice(TYPES)} {p}" for p in ps) or "void"
            ret = s.r.choice(TYPES)
            text += f"{ret} f{i}({sig}) {{ unsigned long long acc = {s.const()};\n{s.block(2, ps + ['acc'] + s.scalars, ps + ['acc'], False)}\n{s.ending(f"return acc ^ ({s.expr(3, ps + ['acc'] + s.scalars)});")} }}\n"
            s.funcs.append((f"f{i}", n))
            if s.r.random() < .5: # the same function and a twin, called through pointers
                text += f"{ret} twin{i}({sig}) {{ return {s.expr(2, ps + s.scalars)}; }}\n"
                text += f"typedef {ret} F{i}({sig});\nstatic {ret} (*t{i}[2])({sig}) = {{f{i}, &twin{i}}};\n"
                text += f"F{i} *pick{i}(int n) {{ F{i} *p = n & 1 ? twin{i} : f{i}; return n > 5 && p == t{i}[0] ? *t{i} : p; }}\n"
                s.funcs += [(f"{s.r.choice([f't{i}[{k}]', f'(*t{i}[{k}])', f'pick{i}({s.r.randint(0, 9)})', f'(*pick{i}({s.r.randint(0, 9)}))'])}", n) for k in range(2)]
        text += "int main() { unsigned long long h = 7;\n"
        s.shared = 0; s.in_main = True; text += s.block(3, s.scalars + ['h'], s.scalars + ['h'], False) + "\n"
        for o, k in objects:
            w = s.r.choice(s.structs[k])
            for _ in range(3):
                text += s.r.choice([f"{o} = mk{k}({o}, {s.expr(2, s.scalars)}, &{o});", f"{o} = mk{k}(mk{k}({o}, 1, &{o}), 2, &(struct s{k}){s.values(k)});",
                    f"{o}{w} {s.r.choice(['=', '+=', '|=', '^='])} (unsigned)({s.expr(2, s.scalars)});", f"{{ struct s{k} t = {s.values(k)}, *p = &t; h += (unsigned long long)(p->{w[1:]} = {s.const()}); *p = {o}; {o} = t; }}",
                    f"{o}{w} {s.r.choice(['/= -3', '%= -5', '>>= 1', '/= 2.5'])};", f"h = h * 31 + (({o}{w} {s.r.choice(['=', '^=', '|='])} {s.const()}) {s.r.choice(['<', '>'])} -5) + sizeof(+{o}{w});",
                    f"h ^= (unsigned long long)mk{k}({o}, 3, &{o}){w};", f"{{ struct s{k} t[2] = {{{o}, {s.values(k)}}}; {o} = t[{s.expr(1, s.scalars)} ? 0 : 1]; }}"]) + "\n"
        for f, n in s.funcs:
            for _ in range(3): text += f"h = h * 31 + {f}({', '.join(s.const() for _ in range(n))});\n"
        for g in s.reals: text += f'printf("{g} %016llx\\n", bits({g}));\n'
        for g in s.scalars: text += f'printf("{g} %lld\\n", (long long){g});\n'
        for o, k in objects:
            text += f'printf("{o} size %d %d %d\\n", (int)sizeof {o}, (int)sizeof(union u{k}), (int)sizeof(struct w{k}));\n'
            for p in s.structs[k]: text += f'printf("{o}{p} %lld\\n", (long long){o}{p});\n'
        for a in s.arrays: text += f'for (int i = 0; i < 8; i++) printf("{a}[%d] %lld\\n", i, (long long){a}[i]);\n'
        text += show
        return text + "return (int)(h ^ (h >> 32)); }\n"

def clang(args):
    """Runs Clang; False if it hangs. Clang works in a child process, which must be stopped with it."""
    p = subprocess.Popen([CLANG, *args])
    try: code = p.wait(60)
    except subprocess.TimeoutExpired:
        subprocess.run(["taskkill", "/PID", str(p.pid), "/T", "/F"], capture_output=True); p.wait(); return False
    if code: sys.exit(f"Clang failed: {args[-1]}")
    return True

def main():
    exe = os.path.abspath(sys.argv[1]); count = int(sys.argv[2]) if len(sys.argv) > 2 else 100; first = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    os.environ["TMP"] = os.environ["TEMP"] = os.path.dirname(exe) # Clang's temporary files
    d = tempfile.mkdtemp(prefix="fuzz-", dir=os.path.dirname(exe)); bad = 0
    for seed in range(first, first + count):
        src = os.path.join(d, f"{seed}.c"); a, b = src[:-2] + "-a.exe", src[:-2] + "-b.exe"
        open(src, "w").write(Gen(seed).program())
        # Fused multiply-add rounds once instead of twice. C allows it, but arccc never does it.
        for level in "-O1", "-O0": # Clang's optimiser hangs on a few programs, such as seed 202245
            if clang(["-std=c99", level, "-ffp-model=precise", "-ffp-contract=off", "-w", f"-L{LIB}", "-llegacy_stdio_definitions", "-o", b, src]): break
            print(f"seed {seed}: Clang hangs at {level}", flush=True)
        else: sys.exit(f"stopped at seed {seed}: no Clang result to compare with  {src}")
        r = gpu.run([exe, src, "-o", a], text=True)
        if r.returncode:
            print(f"seed {seed}: arccc failed: {r.stderr.strip()[:200]}  {src}", flush=True); bad += 1
            if "0x70000001" in r.stderr:
                sys.exit(f"stopped at seed {seed}: the GPU was reset")
            continue
        try: x, y = ((r.returncode, r.stdout) for r in (subprocess.run([p], timeout=20, capture_output=True) for p in (a, b)))
        except subprocess.TimeoutExpired: print(f"seed {seed}: timeout {src}", flush=True); bad += 1; continue
        if x != y: print(f"seed {seed}: output differs  {src}", flush=True); bad += 1
        else: [os.remove(p) for p in (src, a, b)]
    print(f"{count - bad} of {count} programs match"); sys.exit(bad > 0)
if __name__ == "__main__": main()
