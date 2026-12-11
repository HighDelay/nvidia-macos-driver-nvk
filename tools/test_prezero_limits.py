import re
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
source = (root / "kexts/NVRMFB/fb/nvrm-fb.cpp").read_text(encoding="utf-8")

block = re.search(r"    enum \{\n        kPrezeroMaxBucketsCap.*?\n    struct NVPrezeroSlot \{", source, re.S)
assert block, "prezero limit block not found"
limits = block[0][: -len("    struct NVPrezeroSlot {")]

fixture = r"""
#include <cstdio>
typedef unsigned long long NvU64;
struct Fb {
    NvU64 fBarLen;
@@LIMITS@@
};
static int failures;
static void expect(NvU64 bar, unsigned buckets, unsigned per, unsigned slots, NvU64 block, NvU64 bytes) {
    Fb fb{bar};
    if (fb.prezeroMaxBuckets() != buckets || fb.prezeroPerBucket() != per || fb.prezeroMaxSlots() != slots ||
        fb.prezeroMaxBlock() != block || fb.prezeroMaxBytes() != bytes) {
        std::fprintf(stderr, "FAIL: BAR1 %llu MiB -> %u %u %u %llu %llu\n", bar >> 20, fb.prezeroMaxBuckets(),
                     fb.prezeroPerBucket(), fb.prezeroMaxSlots(), fb.prezeroMaxBlock() >> 20, fb.prezeroMaxBytes() >> 20);
        failures++;
    }
    if (fb.prezeroMaxBuckets() > Fb::kPrezeroMaxBucketsCap || fb.prezeroMaxSlots() > Fb::kPrezeroMaxSlotsCap) {
        std::fprintf(stderr, "FAIL: BAR1 %llu MiB exceeds the array caps\n", bar >> 20);
        failures++;
    }
}
int main() {
    const NvU64 MiB = 1ull << 20;
    expect(256 * MiB, 8, 4, 32, 8 * MiB, 64 * MiB);
    expect(512 * MiB, 8, 4, 32, 8 * MiB, 64 * MiB);
    expect(2047 * MiB, 8, 4, 32, 8 * MiB, 64 * MiB);
    expect(2048 * MiB, 12, 6, 64, 36 * MiB, 64 * MiB);
    expect(4096 * MiB, 12, 6, 64, 36 * MiB, 128 * MiB);
    expect(8192 * MiB, 12, 6, 64, 36 * MiB, 256 * MiB);
    expect(32768 * MiB, 12, 6, 64, 36 * MiB, 256 * MiB);
    return failures ? 1 : 0;
}
"""

with tempfile.TemporaryDirectory(prefix="prezero-limits-") as tmp:
    cpp = Path(tmp) / "limits.cpp"
    binary = Path(tmp) / "limits"
    cpp.write_text(fixture.replace("@@LIMITS@@", limits))
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-Wall", "-Wextra", "-Werror", str(cpp), "-o", str(binary)],
                   check=True)
    result = subprocess.run([str(binary)], capture_output=True, text=True)
    assert result.returncode == 0, result.stderr

assert "NVPrezeroSlot fPrezeroSlots[kPrezeroMaxSlotsCap]" in source
assert "NVPrezeroBucket fPrezeroBuckets[kPrezeroMaxBucketsCap]" in source
assert "NVPrezeroSlot gone[kPrezeroMaxSlotsCap];" in source
print("PASS: prezero pool limits per BAR1 size stay within the slot and bucket arrays")
