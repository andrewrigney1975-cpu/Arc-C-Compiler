"""Writes programs that ask _Generic about random types, for tools/cpu.py or tests against Clang.

  python tools/genericfuzz.py FOLDER COUNT [SEED]
Every line compares the type of an expression with a type that is equal or differs a little.
"""
import os, random, sys

def qualifiers(r): return r.choice(["", "", "", "const ", "volatile ", "const volatile "])

def random_type(r):
    """A type as a list: the base first, then what is built on it."""
    t = [(qualifiers(r), r.choice(["char", "signed char", "unsigned char", "int", "struct s", "long", "view", "row", "void"]))]
    for _ in range(r.randint(0, 4)):
        last, legal = t[-1], ["*", "*", "*"]
        base = len(t) == 1
        if last[0] != "(" and not (base and last[1] == "void"): legal.append("[")
        if last[0] != "[" and last[0] != "(" and not (base and (last[1] == "row" or last[0])): legal.append("(")
        k = r.choice(legal)
        t.append(("*", qualifiers(r)) if k == "*" else ("[", r.randint(1, 3)) if k == "[" else ("(", r.choice(["void", "int", "const char *", "char *, int", "int, ...", "signed char", "const int, view", "int (*)(char)"])))
    if t[-1][0] == "(" or (len(t) == 1 and t[0][1] == "void"): t.append(("*", ""))
    return t

def declare(t, name=""):
    for i in range(len(t) - 1, 0, -1):
        k, v = t[i]
        if k == "*": name = f"*{v}{name}"
        else:
            if name.startswith("*"): name = f"({name})"
            name += f"[{v}]" if k == "[" else f"({v})"
    return f"{t[0][0]}{t[0][1]} {name}"

def changed(r, t):
    t = list(t); i = r.randrange(len(t)); k, v = t[i]
    if i == 0: t[0] = (qualifiers(r), v) if r.random() < .6 else (k, {"char": "signed char", "signed char": "char"}.get(v, v))
    elif k == "*": t[i] = (k, qualifiers(r))
    elif k == "[": t[i] = (k, r.randint(1, 3))
    return t

def value(t):
    """The type an expression of type t has as a value."""
    t = list(t)
    if t[-1][0] == "[": t[-1] = ("*", "")
    elif t[-1][0] == "*": t[-1] = ("*", "")
    elif len(t) == 1 and t[0][1] not in ("view", "row"): t[0] = ("", t[0][1])
    return t

def program(seed):
    r = random.Random(seed); out = ["#include <stdio.h>", "struct s { int x; };", "typedef const int *view;", "typedef const char row[2];"]; body = []
    for n in range(40):
        t = random_type(r); out.append(f"extern {declare(t, f'v{n}')};")
        for e, u in [(f"v{n}", t), (f"&v{n}", t + [("*", "")])] + ([(f"*v{n}", t[:-1]), (f"v{n}[0]", t[:-1])] if len(t) > 1 and t[-1][0] in "*[" and t[-2][0] != "(" and not (len(t) == 2 and t[0][1] == "void") else []):
            for _ in range(3):
                want = changed(r, value(u)) if r.random() < .6 else value(u)
                if want[-1][0] == "(" or want[0][1] == "void" and len(want) == 1: continue
                body.append(f'    printf("%d", _Generic({e}, {declare(want).strip()}: 1, default: 0));')
        body.append('    puts("");')
    return "\n".join(out + ["int main(void) {"] + body + ["    return 0;", "}"]) + "\n"

if __name__ == "__main__":
    folder, count, first = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]) if len(sys.argv) > 3 else 1
    os.makedirs(folder, exist_ok=True)
    for seed in range(first, first + count): open(os.path.join(folder, f"{seed}.c"), "w", newline="\n").write(program(seed))
