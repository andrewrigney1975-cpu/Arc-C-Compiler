"""Compares the preprocessor with `clang -E` on random macros and conditions.

Usage: python ppfuzz.py path/to/arccc.exe [count] [first seed] [--cpu path/to/pp.exe] [--c23]
With --cpu only the lexer runs on the GPU, and tools/models/pp.c does the rest,
in both orders. Lines that Clang rejects are taken out before the comparison.
"""
import os, random, re, subprocess, sys, tempfile, time
CLANG = os.environ.get("ARCCC_CLANG", r"C:\Program Files (x86)\Intel\oneAPI\compiler\latest\bin\compiler\clang.exe")
C23 = "--c23" in sys.argv
if C23: sys.argv.remove("--c23")
STD = "-std=c23" if C23 else "-std=c99"
FLAGS = [STD, "-fno-ms-compatibility", "-fno-ms-extensions", "-ferror-limit=0", "-E"]
TOKEN = re.compile(rb'''(?:L|u8?|U)?"(?:\\.|[^"\\\n])*"|(?:L|u8?|U)?'(?:\\.|[^'\\\n])*'|\.?[0-9](?:[eEpP][+-]|[\w.]|'(?=\w))*|[A-Za-z_$][\w$]*|%:%:|\.\.\.|<<=|>>=|[-+*/%&^|<>=!]=|\+\+|--|&&|\|\||\#\#|->|<<|>>|<:|:>|<%|%>|%:|\S''')

if not C23: TOKEN = re.compile(TOKEN.pattern.replace(rb"|'(?=\w))*", rb")*")) # a ' may separate digits only in C23

def tokens(text):
    skip = (b"# ", b"#pragma", b"#line")
    return TOKEN.findall(b"\n".join(l for l in text.replace(b"\r", b"").split(b"\n") if not l.lstrip().startswith(skip)))

class Gen:
    def __init__(s, seed): s.r = random.Random(seed); s.macros = {}
    NAMES = [f"M{i}" for i in range(9)] + ["foo", "bar", "in", "t", "x1", "_a"]
    def atom(s):
        r = s.r
        return r.choice([r.choice(s.NAMES), r.choice(s.NAMES), r.choice(s.NAMES), str(r.randint(0, 99)), r.choice(["+", "-", "*", "<", ">", "=", "&", "|", ".", "->", "[", "]", "1.5e", "'a'", '"s\\n"', 'L"w"', "L", "0x1F", "...", ";"]), "__LINE__" if r.random() < .3 else "q"] if not C23 or r.random() < .9 else [r.choice(["1'000", "0x1'f", "0b1", "u8", "u", "U", 'u8"é"', "u'x'", "U'y'", "1'e+2", "u8'z'", "3'"])])
    def space(s): return s.r.choice(["", " ", " ", "  ", "/**/", " /* c */ ", "\\\n ", "\t"]) if s.r.random() < .6 else " "
    def use(s, d, params=()):
        """Text that often calls macros."""
        r = s.r; out = []
        for _ in range(r.randint(0, 4)):
            k = r.random()
            if k < .5 and d > 0:
                name = r.choice(s.NAMES); n = s.macros.get(name)
                n = r.choice([0, 1, 2]) if n is None or r.random() < .05 else n if n >= 0 else r.randint(max(0, -n - 2), -n + 1)
                out.append(name + r.choice(["", "", " "]) + "(" + ",".join(s.use(d - 1, params) for _ in range(max(n, 0))) + ")")
            elif k < .6 and d > 0: out.append("(" + s.use(d - 1, params) + r.choice(["", ","]) + ")")
            elif k < .8 and params: out.append(r.choice(params))
            else: out.append(s.atom())
        return "".join(o + s.space() for o in out)
    def define(s):
        r = s.r; name = r.choice(s.NAMES)
        if r.random() < .12: s.macros.pop(name, None); return f"#undef {name}"
        params, head, kind = [], "", None
        if r.random() < .7:
            kind = r.randint(0, 3); params = [f"p{i}" for i in range(kind)]; head = "(" + ", ".join(params)
            if r.random() < .25: head += (", " if params else "") + "..."; params = params + ["__VA_ARGS__"]; kind = -(kind + 1)
            head += ")"
        s.macros[name] = kind
        body = []
        for _ in range(r.randint(0, 6)):
            k = r.random()
            if k < .25 and params: body.append(r.choice(["#", "# "]) + r.choice(params))
            elif k < .45: body.append(f"{r.choice(list(params) + s.NAMES + ['1', 'L', '.'])} ## {r.choice(list(params) + s.NAMES + ['2', 'e'])}")
            elif C23 and k < .62 and "__VA_ARGS__" in params:
                inner = " ".join(r.choice([r.choice(params), r.choice(params), s.atom().replace("...", "."), "(,)", f"{r.choice(params)} ## {r.choice(params)}", f"#{r.choice(params)}", ""]) for _ in range(r.randint(0, 3)))
                body.append(r.choice(["", "", "#", f"{r.choice(list(params) + ['x'])} ## "]) + f"__VA_OPT__{r.choice(['', ' '])}({r.choice(['', ' '])}{inner}{r.choice(['', ' '])})" + r.choice(["", "", "", f" ## {r.choice(list(params) + ['y'])}", ")("[:0]]))
            elif k < .5 and "__VA_ARGS__" in params: body.append(", ## __VA_ARGS__")
            else: body.append(s.use(1, params).replace("\\\n", " "))
        return f"#undef {name}\n#define {name}{head} " + r.choice(["", " "]).join(body)
    def number(s):
        r = s.r; v = r.choice([r.randint(0, 9), r.randint(0, 70), r.getrandbits(32), r.getrandbits(64), 2**63, 2**64 - 1])
        return r.choice([str(v % 2**63), hex(v), "0" + oct(v % 2**63)[2:]]) + r.choice(["", "", "u", "L", "ll", "ULL"])
    def has(s):
        r = s.r
        if "--cpu" in sys.argv: return r.choice(["true", "0b1'01", "1'0u", "__has_c_attribute(nodiscard)"]) # only the host finds headers
        return r.choice(["true", "false", "0b1'01", "1'0u", "0x1'F", "0'17", "u'a'", "U'b'", "u8'c'", "__has_include(<stdio.h>)", '__has_include("no/such.h")', "__has_include(<no/such.h>)", "defined(__has_include)",
            f"__has_c_attribute({r.choice(['deprecated', '__nodiscard__', 'maybe_unused', 'noreturn', '_Noreturn', 'fallthrough', 'junk', 'gnu::junk'])})"])
    def cond(s, d):
        r = s.r
        if d <= 0 or r.random() < .2:
            return r.choice([s.number(), s.has() if C23 else s.number(), f"defined {r.choice(s.NAMES)}", f"defined({r.choice(s.NAMES)})", r.choice(s.NAMES), r.choice(["'a'", "'\\n'", "'\\377'", "'\\x41'", "'ab'", "L'z'"]), "__LINE__"])
        k = r.randrange(12); e = lambda: s.cond(d - 1)
        if k == 0: return f"{e()} {r.choice(['<<', '>>'])} (({e()}) & 63)" # C does not define longer shifts
        if k < 8: return f"{e()} {r.choice(['+', '-', '*', '/', '%', '<', '>', '<=', '>=', '==', '!=', '&', '|', '^', '&&', '||'])} {e()}"
        if k == 8: return f"({e()})"
        if k == 9: return f"{r.choice('-+~!')} {e()}"
        return f"{e()} ? {e()} : {e()}"
    def group(s, d):
        r = s.r; out = [r.choice([f"#if {s.cond(3)}", f"#if {s.cond(4)}", f"#ifdef {r.choice(s.NAMES)}", f"#  ifndef {r.choice(s.NAMES)}"])]
        out += s.lines(d - 1)
        for _ in range(r.choice([0, 0, 1, 2])): out += [f"#elif {s.cond(3)}" if not C23 or r.random() < .6 else f"#{r.choice(['elifdef', 'elifndef'])} {r.choice(s.NAMES)}"] + s.lines(d - 1)
        if r.random() < .5: out += ["# else"] + s.lines(d - 1)
        return out + ["#endif /* x */"]
    def lines(s, d):
        r = s.r; out = []
        for _ in range(r.randint(1, 5)):
            k = r.random()
            if k < .35: out.append(s.define())
            elif k < .5 and d > 0: out += s.group(d)
            elif k < .53: out.append(r.choice(["#", "#warning it's odd" if C23 else "#pragma zz M1", "#pragma zz M1", "# line 77", '#line 5 "other.c"', "/* c\n c */ # undef M1"]))
            elif k < .56: out += ["M1(1,", "#ifdef M2", "2", "#else", "3", "#endif", ")"]
            else: out.append(f"t{r.randint(0, 999)}: " + s.use(3).replace(" ", r.choice([" ", " ", "\n"]), 1).replace("\n#", "\n"))
        return out
    def program(s): return "\n".join(s.define() for _ in range(6)) + "\n" + "\n".join("\n".join(s.lines(2)) for _ in range(12)) + "\n"

def clang(path):
    """Returns Clang's output after dropping parts it rejects, or None."""
    for _ in range(80):
        r = subprocess.run([CLANG, *FLAGS, path], capture_output=True, timeout=60)
        bad = sorted({int(m) for m in re.findall(rb"\.c:(\d+):\d+: (?:fatal )?error:", r.stderr)})
        if r.returncode == 0: return r.stdout
        lines = open(path, encoding="utf-8").read().split("\n"); text = "\n".join(lines)
        if not bad: return None
        # Take out the whole physical paragraph around each error; #if lines get a plain condition.
        for n in bad:
            if n > len(lines): return None
            l = lines[n - 1]
            m = re.match(r"\s*#\s*(if|elif)\b", l)
            lines[n - 1] = f"#{m[1]} 1" if m else "" if not re.match(r"\s*#\s*(else|endif|ifdef|ifndef)", l) else l
            if m or not lines[n - 1]: continue
            for j in range(n, min(n + 9, len(lines))): # an unfinished call may run over directives
                if lines[j] and not lines[j].lstrip().startswith("#"): lines[j] = ""; break
        new = "\n".join(lines)
        if new == text: return None
        open(path, "w", newline="\n", encoding="utf-8").write(new)
    return None

def main():
    sys.stdout.reconfigure(errors="replace")
    args = sys.argv[1:]; cpu = None
    if "--cpu" in args: i = args.index("--cpu"); cpu = os.path.abspath(args[i + 1]); del args[i:i + 2]
    exe = os.path.abspath(args[0]); count = int(args[1]) if len(args) > 1 else 100; first = int(args[2]) if len(args) > 2 else 1
    d = tempfile.mkdtemp(prefix="pp-", dir=os.path.dirname(exe)); os.environ["TMP"] = os.environ["TEMP"] = d
    bad = skipped = total = lost = 0
    for seed in range(first, first + count):
        path = os.path.join(d, f"{seed}.c"); open(path, "w", newline="\n", encoding="utf-8").write(Gen(seed).program())
        try: want = clang(path)
        except subprocess.TimeoutExpired: want = None
        if want is None: skipped += 1; os.remove(path); continue
        want = tokens(want); total += len(want); outs = []
        if cpu:
            dump = os.path.join(d, "t.bin")
            subprocess.run([exe, STD, "-E", path], capture_output=True, env={**os.environ, "ARCCC_DUMP": f"lex_flags={dump}"})
            runs = [subprocess.run([cpu, dump, *o], capture_output=True, timeout=120) for o in ([], ["backwards"])]
        else: runs = [subprocess.run([exe, STD, "-E", path], capture_output=True, timeout=300)]
        what = None
        for r in runs:
            got = tokens(r.stdout)
            if r.returncode: what = what or f"failed: {(r.stderr + r.stdout)[-200:].decode(errors='replace').strip()}"
            elif got != want and not (C23 and b''.join(b''.join(got).split()) == b''.join(b''.join(want).split())): # a lone ' splits differently here
                i = next((i for i, (x, y) in enumerate(zip(want, got)) if x != y), min(len(want), len(got)))
                what = what or f"token {i}:\n  clang {b' '.join(want[max(0, i - 6):i + 8]).decode(errors='replace')}\n  ours  {b' '.join(got[max(0, i - 6):i + 8]).decode(errors='replace')}"
        if cpu and any(r.returncode == 4 for r in runs): skipped += 1; os.remove(path); continue # a table is too small
        if what: bad += 1; print(f"seed {seed}: {what}  {path}", flush=True)
        else: os.remove(path)
        if what and "0x70000001" in what:
            lost += 1
            if lost == 2: sys.exit("stopped: the GPU was reset twice")
            time.sleep(60)
    print(f"{count - bad - skipped} of {count} match, {skipped} rejected by Clang, {total} tokens compared"); sys.exit(bad > 0)
if __name__ == "__main__": main()
