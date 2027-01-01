"""Writes random C23 programs that compute with _BitInt and ordinary integers, for tools/cpu.py.

  python tools/bitfuzz.py FOLDER COUNT [SEED]
No signed operation can overflow: sums and products are computed in unsigned types, and then converted.
"""
import os, random, sys

def kind(r):
    if r.random() < .3: return r.choice(["int", "unsigned", "short", "unsigned char", "long long", "unsigned long long"])
    u = r.random() < .5; n = r.choice([r.randint(1 if u else 2, 64), r.choice([8, 16, 31, 32, 33, 63, 64])]); return ("unsigned " if u else "") + f"_BitInt({n})"
def unsigned(r): return r.choice(["unsigned", "unsigned long long"]) if r.random() < .15 else f"unsigned _BitInt({r.choice([r.randint(1, 64), 32, 64])})"

def expr(r, names, d):
    if d == 0 or r.random() < .15: return r.choice(names) if r.random() < .8 else f"{r.randint(0, 1 << r.randint(1, 62))}{r.choice(['wb', 'uwb', 'll', 'ull'])}"
    a, b, k, u = expr(r, names, d - 1), expr(r, names, d - 1), r.random(), unsigned(r)
    if k < .35: return f"(({u}){a} {r.choice('+-*')} ({u}){b})"
    if k < .5: return f"({a} {r.choice('&|^')} {b})"
    if k < .6: return f"(({u}){a} {r.choice('/%')} (({u}){b} | ({u})1))"
    if k < .7: n = r.randint(8, 64); return f"((unsigned _BitInt({n})){a} {r.choice(['<<', '>>'])} {r.randrange(n)})"
    if k < .76: n = r.randint(8, 64); return f"((_BitInt({n})){a} >> {r.randrange(n)})"
    if k < .84: return f"({a} {r.choice(['<', '>', '<=', '>=', '==', '!='])} {b})"
    if k < .9: return f"({a} ? {b} : {expr(r, names, d - 1)})"
    if k < .95: return f"(~{a})"
    return f"(({kind(r)}){a})"

def program(seed):
    r = random.Random(seed); types = [kind(r) for _ in range(8)]; names = [f"v{i}" for i in range(8)]; fields = []
    for i in range(6): t = kind(r); n = 64 if "long" in t else 8 if "char" in t else 16 if "short" in t else int(t[t.index("(") + 1:-1]) if "(" in t else 32; fields.append(f"{t} m{i}{f' : {r.randint(1, n)}' if r.random() < .5 else ''};")
    out = ["#include <stdio.h>", f"struct s {{ {' '.join(fields)} }} o, *p = &o;"] + [f"static {t} v{i};" for i, t in enumerate(types)]
    every = names + [f"o.m{i}" for i in range(6)] + [f"p->m{i}" for i in range(6)]
    args = [kind(r) for _ in range(6)]; out.append(f"static {kind(r)} f({', '.join(f'{t} a{i}' for i, t in enumerate(args))}) {{ return {expr(r, [f'a{i}' for i in range(6)], 3)}; }}")
    body = [f'printf("%d %d\\n", (int)sizeof o, (int)_Alignof(struct s));']
    body += [f"v{i} = ({t}){r.getrandbits(r.randint(1, 64))}ull;" for i, t in enumerate(types)] # Clang cannot initialise every static _BitInt
    for _ in range(40):
        k = r.random(); x = r.choice(every)
        if k < .6: body.append(f"{x} = {expr(r, every, 3)};")
        elif k < .7: body.append(f"{x} {r.choice(['&=', '|=', '^='])} {expr(r, every, 2)};")
        elif k < .75: body.append(f"{x} = f({', '.join(expr(r, every, 1) for _ in args)});")
        elif k < .8: u = "1" ; body.append(f"{{ {unsigned(r)} t = {expr(r, every, 1)}; t{r.choice(['++', '--', ' += 77', ' -= 5', ' *= 3'])}; {x} = t; }}")
        elif k < .85: body.append(f'{{ double z = {x}; printf("%llx\\n", *(unsigned long long *)&z); }}')
        else: e = expr(r, every, 2); body.append(f'printf("%llx %d\\n", (unsigned long long){e}, (int)sizeof({e} + 0wb));')
        body.append(f'printf("%llx\\n", (unsigned long long){x});')
    return "\n".join(out) + "\nint main(void) {\n    " + "\n    ".join(body) + "\n    return 0;\n}\n"

if __name__ == "__main__":
    folder, count, first = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]) if len(sys.argv) > 3 else 1
    os.makedirs(folder, exist_ok=True)
    for seed in range(first, first + count): open(os.path.join(folder, f"{seed}.c"), "w", newline="\n").write(program(seed))
