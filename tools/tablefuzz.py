"""Writes random C99 programs with big initialised tables, for tools/cpu.py.

  python tools/tablefuzz.py FOLDER COUNT [SEED]
"""
import os, random, sys

SCALARS = ["int", "unsigned char", "char", "short", "long long", "double", "const char *", "unsigned"]

class Table:
    def __init__(self, r): self.r, self.structs, self.decls = r, 0, []
    def type(self, d):
        r = self.r; k = r.random()
        if d == 0 or k < .35: return ("scalar", r.choice(SCALARS))
        if k < .45: return ("text", r.randint(2, 6))
        if k < .6: return ("array", r.randint(1, 4), self.type(d - 1))
        return self.struct(d, "union" if r.random() < .12 else "struct")
    def struct(self, d, kind="struct"):
        r = self.r; fields = [self.type(d - 1) if r.random() < .85 else ("bits", r.randint(2, 20)) for _ in range(r.randint(1, 4))]
        if kind == "union": fields = [f for f in fields if f[0] != "bits" and "const char *" not in self.pointers(f)] or [("scalar", "int")]
        name = f"{kind} s{self.structs}"; self.structs += 1
        self.decls.append(f"{name} {{ {' '.join(self.declare(f, f'm{i}') + ';' for i, f in enumerate(fields))} }};")
        return (kind, name, fields)
    def pointers(self, t): # addresses differ between programs, so unions must not show them
        return t[1] if t[0] == "scalar" else "" if t[0] in ("text", "bits") else self.pointers(t[2]) if t[0] == "array" else "".join(map(self.pointers, t[2]))
    def declare(self, t, name):
        if t[0] == "scalar": return f"{t[1]} {name}"
        if t[0] == "bits": return f"int {name} : {t[1]}"
        if t[0] == "text": return f"char {name}[{t[1]}]"
        if t[0] == "array": return self.declare(t[2], f"{name}[{t[1]}]")
        return f"{t[1]} {name}"
    def scalar(self, t):
        r = self.r; n = r.randint(-100, 120)
        if t[0] == "bits": return str(r.randrange(1 << (t[1] - 1)))
        if t[1] == "const char *": return r.choice([f'"s{n}"', f'("p" "{n}")', "0", f'&"x{n}"[1]', f'"y{n}" + 1'])
        if t[1] == "double": return f"{n / 4}"
        return r.choice([str(n), f"({n})", f"{abs(n)} * 2 % 50", f"(int){n}", "'c'", f"{abs(n)} > 3 ? 4 : 5", f"sizeof(int[{abs(n) % 9 + 1}])"])
    def full(self, t):
        """All values of t without braces of its own. Braces at the start would be taken for those."""
        r = self.r
        if t[0] in ("scalar", "bits"): return [self.scalar(t)]
        if t[0] == "text": return [f'"{"abcdef"[:r.randint(0, t[1])]}"'] if r.random() < .6 else [str(r.randint(0, 99)) for _ in range(t[1])]
        if t[0] == "array": return [v for i in range(t[1]) for v in self.part(t[2], i)]
        return [v for i, f in enumerate(t[2][:1] if t[0] == "union" else t[2]) for v in self.part(f, i)]
    def part(self, t, i): return [self.braces(t)] if i and t[0] not in ("scalar", "bits") and self.r.random() < .5 * self.mixed else self.full(t)
    def braces(self, t):
        r = self.r
        if t[0] in ("scalar", "bits"): return "{" + self.scalar(t) + "}"
        if t[0] == "text": return "{" + (f'"{"abcdef"[:t[1] - 1]}"' if r.random() < .5 else ", ".join(str(r.randint(0, 99)) for _ in range(r.randint(1, t[1])))) + "}"
        if t[0] == "array": return self.listing(t[2], t[1])
        if t[0] == "union": i = r.randrange(len(t[2])); return f"{{.m{i} = {self.one(t[2][i])}}}"
        out, order = [], list(range(len(t[2])))
        if r.random() < .3:
            r.shuffle(order)
            return "{" + ", ".join(f".m{i} = {self.one(t[2][i])}" for i in order[:r.randint(1, len(order))]) + "}"
        for f in t[2][:r.randint(1, len(t[2]))]: out.append(self.one(f))
        return "{" + ", ".join(out) + r.choice(["", ","]) + "}"
    def one(self, t): # a value, and braces if it needs them
        if t[0] == "text" and self.r.random() < .5: return f'"{"abcdef"[:self.r.randint(0, t[1])]}"'
        return self.scalar(t) if t[0] in ("scalar", "bits") else self.braces(t)
    def listing(self, t, n, whole=None):
        """A braced list for an array of n."""
        r = self.r; style = whole or r.choice(["each", "flat", "index", "mixed"]); tail = r.choice(["", ","])
        if style == "each": return "{" + ", ".join(self.one(t) for _ in range(n if whole else r.randint(1, n))) + tail + "}"
        if style == "flat":
            was, self.mixed = self.mixed, 0; v = [v for _ in range(n) for v in self.full(t)]; self.mixed = was
            return "{" + ", ".join(v) + tail + "}"
        if style == "mixed": return "{" + ", ".join(v for _ in range(n) for v in (self.full(t) if r.random() < .5 else [self.one(t)])) + tail + "}"
        runs, at = [], 0 # runs that do not overlap, in any order
        while at < n: size = r.randint(1, 6); runs.append(list(range(at, min(n, at + size)))); at += size + r.choice([0, 0, 1, 5])
        if r.random() < .5: r.shuffle(runs)
        if runs[0][0] == 0 and r.random() < .5: first = True
        else: first = False
        out = []
        for k, run in enumerate(runs):
            for j, i in enumerate(run): out.append(("" if j or (k == 0 and first) else f"[{r.choice([str(i), f'{i} + 0', f'N{i}'])}] = ") + self.one(t))
        if t[0] == "scalar" and r.random() < .5: i = r.randrange(n); out.append(f"[{i}] = {self.scalar(t)}") # set again
        return "{" + ", ".join(out) + tail + "}"
    def show(self, t, at, d=0):
        if t[0] in ("scalar", "bits"):
            kind = t[1] if t[0] == "scalar" else "int"
            if kind == "const char *": return f'printf("%s ", {at} ? {at} : "-");'
            return f"real({at});" if kind == "double" else f'printf("%lld ", (long long){at});'
        if t[0] == "text": return f'for (int i{d} = 0; i{d} < {t[1]}; i{d}++) printf("%d,", {at}[i{d}]);'
        if t[0] == "array": return f"for (int i{d} = 0; i{d} < {t[1]}; i{d}++) {{ {self.show(t[2], f'{at}[i{d}]', d + 1)} }}"
        return " ".join(self.show(f, f"{at}.m{i}", d) for i, f in enumerate(t[2][:1] if t[0] == "union" else t[2])) # unions: what the first member sees

# Unions may show any bits as a double. The C libraries print different digits after the 17th, so big numbers are shown as their bits.
REAL = 'static void real(double d) { union { double d; unsigned long long u; } b; b.d = d; if (d > -1e9 && d < 1e9) printf("%.2f ", d); else printf("%016llx ", b.u); }'

def program(seed):
    r = random.Random(seed); t = Table(r); t.mixed = 1; body, tables = [], []
    for k in range(6):
        e = t.type(2) if k % 3 == 2 else t.struct(2); n = r.choice([r.randint(1, 30), r.randint(17, 90)]); style = r.choice(["each", "flat", "index", "index", "mixed"])
        size = r.choice(["", "", n, n + 3]); where = r.random(); wrap = r.random() < .25
        values = t.listing(e, n, style)
        if wrap: line = f"struct w{k} {{ int before; {t.declare(('array', n, e), 't')}; short after; }} w{k}[2] = {{{{1, {values}, 2}}, {{.after = 7, .t = {values}}}}};"
        else: line = t.declare(e, f"t{k}[{size}]") + f" = {values};"
        (body if where < .25 else tables).append(("static " if r.random() < .5 else "") + line)
        if wrap: body.append(f'for (int k = 0; k < 2; k++) {{ printf("%d %d: ", w{k}[k].before, w{k}[k].after); {t.show(("array", n, e), f"w{k}[k].t")} puts(""); }}')
        else: body.append(f'printf("%d: ", (int)sizeof t{k}); for (int i = 0; i < (int)(sizeof t{k} / sizeof *t{k}); i++) {{ {t.show(e, f"t{k}[i]")} }} puts("");')
    names = "enum { " + ", ".join(f"N{i}" for i in range(100)) + " };"
    return "#include <stdio.h>\n" + REAL + "\n" + names + "\n" + "\n".join(t.decls + tables) + "\nint main(void) {\n    " + "\n    ".join(body) + "\n    return 0;\n}\n"

if __name__ == "__main__":
    folder, count, first = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]) if len(sys.argv) > 3 else 1
    os.makedirs(folder, exist_ok=True)
    for seed in range(first, first + count): open(os.path.join(folder, f"{seed}.c"), "w", newline="\n").write(program(seed))
