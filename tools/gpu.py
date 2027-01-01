"""Runs arccc for the test scripts."""
import subprocess, sys

def run(args, seconds=120, **options):
    """Like subprocess.run with captured output, but never kills a program that takes too long.

    Killing arccc while a kernel loops has frozen the whole computer, and nothing else can stop
    the kernel. Until Windows is restarted the computer stays usable, so this only says so.
    """
    p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **options)
    try: out, err = p.communicate(timeout=seconds)
    except subprocess.TimeoutExpired:
        print(f"\nThe GPU seems stuck in: {subprocess.list2cmdline(args)}\nDo NOT stop process {p.pid}: that can freeze the computer. Save your work and restart Windows.", file=sys.stderr, flush=True)
        out, err = p.communicate()
        sys.exit("stopped: a kernel took far too long")
    return subprocess.CompletedProcess(args, p.returncode, out, err)
