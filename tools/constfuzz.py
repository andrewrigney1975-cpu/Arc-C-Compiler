"""Writes random C23 programs with constexpr variables and enums with a chosen type.

  python tools/constfuzz.py FOLDER COUNT [SEED]
"""
import os, random, sys
INTS = {"signed char": (1, 1), "unsigned char": (1, 0), "short": (2, 1), "unsigned short": (2, 0), "int": (4, 1), "unsigned": (4, 0), "long long": (8, 1), "unsigned long long": (8, 0)}

def span(t): size, signed = INTS[t]; return (-(1 << 8 * size - 1), (1 << 8 * size - 1) - 1) if signed else (0, (1 << 8 * size) - 1)
def literal(v): return "(-9223372036854775807ll - 1)" if v == -(1 << 63) else f"{v}ull" if v >= 1 << 63 else f"{v}ll" if abs(v) >= 1 << 31 else str(v)
def pick(r, t):
    lo, hi = span(t); return max(lo, min(hi, r.choice([lo, hi, hi - 1, 0, 1, r.randint(-100, 100), r.randint(lo, hi)])))

def program(seed):
    r = random.Random(seed); top, body, names, small = [], [], [], []
    for n in range(r.randint(6, 14)):
        before = len(names); t = r.choice(list(INTS)); home = top if r.random() < .6 else body
        if r.random() < .5:
            v = pick(r, t); home.append(f"{r.choice(['', 'static '])}constexpr {t} c{n} = {literal(v)};"); names.append((f"c{n}", v))
        else:
            v, parts, lo, hi = None, [], *span(t)
            for m in range(r.randint(1, 5)):
                if v is None or v == hi or r.random() < .4: v = pick(r, t); parts.append(f"e{n}_{m} = {literal(v)}")
                else: v += 1; parts.append(f"e{n}_{m}")
                names.append((f"e{n}_{m}", v))
            tag = "" if r.random() < .3 else f" e{n}"; home.append(f"enum{tag} : {t} {{ {', '.join(parts)} }};")
            if tag: body.append(f'printf("%d %d\\n", (int)sizeof(enum e{n}), (enum e{n})-1 < (enum e{n})0);')
        if home is top: small += [x for x in names[before:] if 0 < x[1] < 50]
    for n, (name, v) in enumerate(small[:4]):
        top.append(f"static int a{n}[{name} + 1] = {{[{name}] = {name}}};"); body.append(f'printf("%d %d\\n", (int)sizeof a{n}, a{n}[{name}]);')
    for _ in range(12):
        (a, _v), (b, _w) = r.choice(names), r.choice(names); op = r.choice(["+", "-", "*", "&", "|", "^", "<", ">=", "=="])
        body.append(f'printf("%llx %d\\n", (unsigned long long)((unsigned long long){a} {op} {b}), (int)sizeof({a} {op} {b}));')
        body.append(f'printf("%d\\n", {a} < {b} ? 1 : 2);')
    for f in range(3):
        k = r.randint(-4096, 4096); body += [f"constexpr {r.choice(['float', 'double'])} f{f} = {k / 64!r}{r.choice(['', 'f'])};", f'printf("%d\\n", (int)(f{f} * 192));']
    cases = {v: n for n, v in names if abs(v) < 1 << 31}
    for v, n in list(cases.items())[:3]: body.append(f"switch ({literal(v)}) {{ " + " ".join(f"case {m}: puts(\"{m}\"); break;" for m in cases.values()) + " }")
    return "#include <stdio.h>\n" + "\n".join(top) + "\nint main(void) {\n    " + "\n    ".join(body) + "\n    return 0;\n}\n"

if __name__ == "__main__":
    folder, count, first = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]) if len(sys.argv) > 3 else 1
    os.makedirs(folder, exist_ok=True)
    for seed in range(first, first + count): open(os.path.join(folder, f"{seed}.c"), "w", newline="\n").write(program(seed))
