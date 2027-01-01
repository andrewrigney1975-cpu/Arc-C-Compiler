"""Shows where a compiled program spends its time, by looking at its first thread every millisecond or so.

Usage: python hotspots.py PROGRAM.exe [ARGUMENTS...]
Prints the busiest 64-byte pieces of its own code, as addresses for a disassembler, and the share of time in DLLs.
"""
import collections, ctypes as C, ctypes.wintypes as W, os, subprocess, sys, time
K = C.WinDLL("kernel32", use_last_error=True)
K.OpenThread.restype = W.HANDLE; K.OpenThread.argtypes = [W.DWORD, W.BOOL, W.DWORD]
K.CreateToolhelp32Snapshot.restype = W.HANDLE; K.CreateToolhelp32Snapshot.argtypes = [W.DWORD, W.DWORD]
for f in (K.SuspendThread, K.ResumeThread): f.argtypes = [W.HANDLE]
class Entry(C.Structure): _fields_ = [(n, W.DWORD) for n in "size usage thread owner base delta flags".split()]
K.Thread32First.argtypes = K.Thread32Next.argtypes = [W.HANDLE, C.POINTER(Entry)]; K.GetThreadContext.argtypes = [W.HANDLE, C.c_void_p]
CODE, RIP = 0x140000000, 0xf8 # where the image starts; the place of rip in CONTEXT

def main():
    p = subprocess.Popen([os.path.abspath(sys.argv[1]), *sys.argv[2:]], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); time.sleep(0.05)
    snap, e, thread = K.CreateToolhelp32Snapshot(4, 0), Entry(), None; e.size = C.sizeof(e); more = K.Thread32First(snap, e)
    while more and not thread: thread = e.thread if e.owner == p.pid else None; more = K.Thread32Next(snap, e)
    handle = K.OpenThread(0x000a, False, thread) # suspend, resume and read its registers
    raw = C.create_string_buffer(1232 + 16); at = C.addressof(raw); at += -at % 16; hits, total, outside = collections.Counter(), 0, 0
    while p.poll() is None:
        C.c_uint32.from_address(at + 0x30).value = 0x100001 # CONTEXT_CONTROL
        if K.SuspendThread(handle) == 0xffffffff: break
        good = K.GetThreadContext(handle, at); K.ResumeThread(handle)
        if good:
            rip = C.c_uint64.from_address(at + RIP).value; total += 1
            if CODE <= rip < CODE + 0x10000000: hits[rip & ~63] += 1
            else: outside += 1
        time.sleep(0.001)
    print(f"{total} samples, {100 * outside / max(total, 1):.1f}% in DLLs")
    for a, n in hits.most_common(40): print(f"  {a:x} {100 * n / total:5.1f}%")

if __name__ == "__main__": main()
