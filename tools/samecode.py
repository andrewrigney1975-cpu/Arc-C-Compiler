"""Checks that the GPU and the CPU build of the kernels make the same executables, byte for byte.

  python tools/samecode.py ARCCC.exe [--c99|--c11] FILE.c...
Intel's compiler for the GPU has translated correct kernels wrongly before. Run tools/cpu.py on the
same programs first: that shows that the kernels themselves are right, and that they end.
"""
import os, sys
import cpu, gpu

def main():
    args = sys.argv[1:]; exe = os.path.abspath(args.pop(0)); std = "-std=c23"
    if args[0] in ("--c99", "--c11"): std = "-std=" + args.pop(0)[2:]
    os.makedirs(cpu.WORK, exist_ok=True); os.environ["TMP"] = os.environ["TEMP"] = cpu.WORK
    model = cpu.build(exe); first = "attr_clear" if std == "-std=c23" else "br_flag"; bad = 0
    dump, a, b = (os.path.join(cpu.WORK, n) for n in ("same.bin", "same_cpu.exe", "same_gpu.exe"))
    for f in args:
        for p in (dump, a, b): os.path.exists(p) and os.remove(p)
        gpu.run([exe, std, f, "-o", b], text=True, env={**os.environ, "ARCCC_DUMP": f"{first}={dump}"})
        made = cpu.run([model, dump, a]); r = gpu.run([exe, std, f, "-o", b], text=True)
        if "0x70000001" in r.stderr: sys.exit(f"{f}: the GPU was reset; stopped")
        if made[0] or r.returncode: bad += 1; print(f"{f}: {made[1].decode(errors='replace').strip()} {r.stderr.strip()}", flush=True); continue
        x, y = open(a, "rb").read(), open(b, "rb").read()
        if x == y: continue
        at = next((i for i, (p, q) in enumerate(zip(x, y)) if p != q), min(len(x), len(y))); bad += 1
        print(f"{f}: differs at {at:#x}\n  CPU {x[max(at - 8, 0):at + 16].hex(' ')}\n  GPU {y[max(at - 8, 0):at + 16].hex(' ')}", flush=True)
    print(f"{len(args)} programs compared, {bad} differ"); sys.exit(bad > 0)
if __name__ == "__main__": main()
