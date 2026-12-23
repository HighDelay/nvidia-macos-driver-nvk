import re
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
source = (root / "kexts/NVRMFB/fb/nvrm-fb.cpp").read_text(encoding="utf-8")
fails = 0


def check(name, ok):
    global fails
    print(("ok   " if ok else "FAIL ") + name)
    fails += 0 if ok else 1


def body(head, end="\n}\n"):
    start = source.index(head)
    return source[start:source.index(end, start) + len(end)]


counters = re.search(r"^static SInt64 gPrezeroRuns,.*?;\n", source, re.M)[0]
update = body("static inline void prezeroUpdateMax(")
run = body("struct NVPrezeroRun {", "\n};\n")
finish = body("static void prezeroRunFinish(")

harness = r"""
#include <cstdint>
#include <cstdio>
typedef long long SInt64;
typedef unsigned long long NvU64;
static void absolutetime_to_nanoseconds(uint64_t abs, uint64_t *ns) { *ns = abs * 10; }
static SInt64 OSAddAtomic64(SInt64 v, volatile SInt64 *p) { return __atomic_fetch_add(p, v, __ATOMIC_RELAXED); }
""" + counters + update + run + finish + r"""
static void show(const char *name) {
    std::printf("%s %lld,%lld,%lld,%lld,%lld,%lld\n", name, gPrezeroRuns, gPrezeroZeroedBytes, gPrezeroZeroUs,
                gPrezeroRunMaxBlocks, gPrezeroRunMaxBytes, gPrezeroRunMaxUs);
}
int main() {
    prezeroRunFinish({100, 0, 0, 0}, 900100);
    show("idle");
    prezeroRunFinish({1000, 20000, 4096, 2}, 31000);
    show("first");
    prezeroRunFinish({5000, 10000, 8192, 1}, 20000);
    show("second");
    return 0;
}
"""
with tempfile.TemporaryDirectory(prefix="prezero-run-") as tmp:
    cpp, binary = Path(tmp) / "run.cpp", Path(tmp) / "run"
    cpp.write_text(harness)
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-Wall", "-Wextra", "-Werror", str(cpp), "-o", str(binary)], check=True)
    out = dict(line.split() for line in subprocess.run([str(binary)], check=True, capture_output=True, text=True).stdout.splitlines())

check("a run that zeroed nothing is not counted", out["idle"] == "0,0,0,0,0,0")
check("a run adds its bytes and zeroing time and sets the maxima", out["first"] == "1,4096,200,2,4096,300")
check("totals accumulate while each maximum is kept separately", out["second"] == "2,12288,300,2,8192,300")

worker = body("void NVRMNVDAFramebuffer::prezeroFire(")
begin = worker.index("const uint64_t zeroBegin = mach_absolute_time();")
zero = worker.index("nvu_zero_wide(kva, (size_t)allocSize);")
back = worker.index("const NvU64 back = q[0];")
stop = worker.index("run.zeroAbs += mach_absolute_time() - zeroBegin;")
check("zeroing is timed up to the read-back that flushes the writes", begin < zero < back < stop)
check("every zeroed block is counted, stored or not",
      stop < worker.index("run.bytes += allocSize;") < worker.index("run.blocks++;") < worker.index("bool stored = false;"))
check("the run starts once, before the refill loop",
      worker.count("NVPrezeroRun run =") == 1
      and worker.index("NVPrezeroRun run = {mach_absolute_time(), 0, 0, 0};") < worker.index("for (unsigned step = 0;"))
check("the run is recorded once, after the loop and before the worker is marked idle",
      worker.count("prezeroRunFinish(run, mach_absolute_time());") == 1
      and stop < worker.index("prezeroRunFinish(run,") < worker.rindex("me->fPrezeroWorking = false;"))

for name, var in (("runs", "gPrezeroRuns"), ("zeroed_bytes", "gPrezeroZeroedBytes"), ("zero_us", "gPrezeroZeroUs"),
                  ("run_max_blocks", "gPrezeroRunMaxBlocks"), ("run_max_bytes", "gPrezeroRunMaxBytes"),
                  ("run_max_us", "gPrezeroRunMaxUs")):
    declared = f"SYSCTL_QUAD(_debug, OID_AUTO, nvrmfb_vram_prezero_{name}, CTLFLAG_RD | CTLFLAG_LOCKED, (SInt64 *)&{var}, "
    check(f"debug.nvrmfb_vram_prezero_{name} is read-only and registered",
          source.count(declared) == 1 and source.count(f"sysctl_register_oid(&sysctl__debug_nvrmfb_vram_prezero_{name});") == 1)

print("FAILED" if fails else "all ok")
sys.exit(1 if fails else 0)
