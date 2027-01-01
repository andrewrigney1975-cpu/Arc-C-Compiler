"""Writes random C23 programs that derive types with typeof and auto, and ask _Generic about the results.

  python tools/typefuzz.py FOLDER COUNT [SEED]
Each variable is made from earlier ones. _Generic then compares its type with equal and slightly different ones.
"""
import os, random, sys
from genericfuzz import changed, declare, qualifiers, value

def derive(r, names, n):
    """Returns a declaration of v<n> and its type, made from an earlier variable."""
    old, t = r.choice(names); q = qualifiers(r).strip(); new = f"v{n}"
    def const(t, q):
        t = list(t)
        if t[-1][0] == "(" or any(k == "[" for k, _ in t[-1:]) or not q: return t
        at = len(t) - 1; have = set(t[at][1 if at else 0].split()) | set(q.split())
        text = "".join(w + " " for w in ("const", "volatile") if w in have)
        t[at] = ("*", text) if at else (text, t[0][1]); return t
    kind = r.choice(["same", "pointer", "array", "address", "auto", "addr", "unqual", "element", "function", "type", "typedef"])
    if t[-1][0] == "(" and kind in ("same", "array", "unqual", "element", "function"): kind = "pointer"
    if kind in ("array", "unqual", "function", "element", "same") and t[0][1] in ("view", "row") and len(t) == 1: kind = "addr"
    if kind == "same": return f"{q} typeof({old}) {new};", const(t, q)
    if kind == "pointer": return f"typeof({old}) *{q} {new};", t + [("*", q + " " if q else "")]
    if kind == "array": size = r.randint(1, 3); return f"typeof({old}) {new}[{size}];", t + [("[", size)]
    if kind in ("address", "addr"): return f"typeof(&{old}) {new};", t + [("*", "")]
    if kind == "auto": return f"static auto {new} = &{old};", t + [("*", "")]
    if kind == "unqual":
        if t[-1][0] == "[": return f"typeof({old}) {new};", t
        return f"typeof_unqual({old}) {new};", t[:-1] + [("*", "")] if len(t) > 1 else [("", t[0][1])]
    if kind == "element" and t[-1][0] == "[": return f"typeof({old}[0]) {new};", t[:-1]
    if kind == "function" and t[-1][0] != "[": return f"typeof({old}) (*{new})(int);", (const(t, "") if t[-1][0] == "*" and not t[-1][1] or len(t) == 1 and not t[0][0] else None) and t + [("(", "int"), ("*", "")]
    if kind == "typedef": return f"typedef typeof({old}) t{n}; t{n} *{new};", t + [("*", "")]
    return f"typeof(typeof({old}) *) {new};", t + [("*", "")]

def program(seed):
    r = random.Random(seed); out = ["#include <stdio.h>", "struct s { int x; };", "typedef const int *view;", "typedef const char row[2];"]; names, body = [], []
    for n, base in enumerate(["char", "signed char", "int", "struct s", "view", "row"]):
        q = qualifiers(r); names.append((f"v{n}", [(q, base)])); out.append(f"{q}{base} v{n};")
    for n in range(6, 46):
        line, t = derive(r, names, n)
        if not t or sum(k in "*(" for k, _ in t[1:]) > 5: continue
        out.append(line); names.append((f"v{n}", t))
    for name, t in names:
        for e, u in [(name, t), (f"&{name}", t + [("*", "")])]:
            for _ in range(3):
                want = changed(r, value(u)) if r.random() < .6 else value(u)
                if want[-1][0] == "(": continue
                body.append(f'    printf("%d", _Generic({e}, {declare(want).strip()}: 1, default: 0));')
        body.append('    puts("");')
    return "\n".join(out + ["int main(void) {"] + body + ["    return 0;", "}"]) + "\n"

if __name__ == "__main__":
    folder, count, first = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]) if len(sys.argv) > 3 else 1
    os.makedirs(folder, exist_ok=True)
    for seed in range(first, first + count): open(os.path.join(folder, f"{seed}.c"), "w", newline="\n").write(program(seed))
