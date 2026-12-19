import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[1]
plugin = root / "plugin"
vk = (plugin / "nvmtl_vk.c").read_text()
device = (plugin / "NVMTLDevice.m").read_text()
fails = 0


def check(name, ok):
    global fails
    print(("ok   " if ok else "FAIL ") + name)
    fails += 0 if ok else 1


def body(text, head):
    start = text.index(head)
    return text[start:text.index("\n}\n", start) + 3]


harness = r'''
#include <stdio.h>
#include "nvmtl_hostpin.h"
#define GB (1ull << 30)
#define MB (1ull << 20)
int main(void) {
    printf("first_roblox %lld\n", (long long)nvmtl_hostpin_threshold(NULL, "RobloxPlayer", 4096));
    printf("first_other %lld\n", (long long)nvmtl_hostpin_threshold(NULL, "WindowServer", 4096));
    printf("first_helper %lld\n", (long long)nvmtl_hostpin_threshold(NULL, "RobloxPlayerHelper", 4096));
    printf("env_other %lld\n", (long long)nvmtl_hostpin_threshold("2048", "WindowServer", 4096));
    printf("env_off %lld\n", (long long)nvmtl_hostpin_threshold("0", "RobloxPlayer", 4096));
    printf("env_negative %lld\n", (long long)nvmtl_hostpin_threshold("-5", "RobloxPlayer", 4096));
    printf("budget8 %llu\n", (unsigned long long)nvmtl_hostpin_budget(8 * GB, NULL));
    printf("budget16 %llu\n", (unsigned long long)nvmtl_hostpin_budget(16 * GB, NULL));
    printf("budget_env %llu\n", (unsigned long long)nvmtl_hostpin_budget(8 * GB, "512"));
    printf("budget_env_huge %llu\n", (unsigned long long)nvmtl_hostpin_budget(8 * GB, "99999999999999"));
    printf("budget_env_off %llu\n", (unsigned long long)nvmtl_hostpin_budget(8 * GB, "0"));
    unsigned n = 0; uint64_t live = 0;
    while (nvmtl_hostpin_admit(live, 12 * MB, nvmtl_hostpin_budget(8 * GB, NULL), 1)) { live += 12 * MB; n++; }
    printf("staging8 %u\n", n);
    printf("admit_edge %d\n", nvmtl_hostpin_admit(GB - 12 * MB, 12 * MB, GB, 1));
    printf("admit_over %d\n", nvmtl_hostpin_admit(GB - 12 * MB + 1, 12 * MB, GB, 1));
    printf("admit_too_big %d\n", nvmtl_hostpin_admit(0, GB + 1, GB, 1));
    printf("admit_unknown_pressure %d\n", nvmtl_hostpin_admit(0, 12 * MB, GB, 0));
    printf("admit_warn %d\n", nvmtl_hostpin_admit(0, 12 * MB, GB, 2));
    printf("admit_critical %d\n", nvmtl_hostpin_admit(0, 12 * MB, GB, 4));
    printf("admit_no_budget %d\n", nvmtl_hostpin_admit(0, 12 * MB, 0, 1));
    printf("admit_overflow %d\n", nvmtl_hostpin_admit(UINT64_MAX - 4, 12 * MB, UINT64_MAX, 1));
    printf("round %zu\n", nvmtl_hostpin_round(12 * MB + 1, 4096));
    printf("round_small_align %zu\n", nvmtl_hostpin_round(100, 16));
    printf("round_overflow %zu\n", nvmtl_hostpin_round(SIZE_MAX - 10, 4096));
    printf("round_bad_align %zu\n", nvmtl_hostpin_round(4096, 3000));
    int good = 1;
    size_t aligns[] = { 16, 4096, 65536, 2 * MB };
    for (unsigned i = 0; i < sizeof aligns / sizeof aligns[0]; i++) {
        size_t len = nvmtl_hostpin_round(12 * MB + 1, aligns[i]);
        unsigned char *p = nvmtl_hostpin_map(len, aligns[i]);
        size_t a = aligns[i] < (size_t)getpagesize() ? (size_t)getpagesize() : aligns[i];
        if (!p || ((uintptr_t)p & (a - 1))) { good = 0; continue; }
        for (size_t k = 0; k < len; k += 4096) if (p[k]) good = 0;
        p[0] = 1; p[len - 1] = 2;
        if (munmap(p, len)) good = 0;
    }
    printf("map_aligned %d\n", good);
    printf("map_unaligned_len %d\n", nvmtl_hostpin_map(4096 + 1, 4096) == NULL);
    return 0;
}
'''

with tempfile.TemporaryDirectory() as tmp:
    src = pathlib.Path(tmp) / "hostpin.c"
    exe = pathlib.Path(tmp) / "hostpin"
    src.write_text(harness)
    subprocess.run(["clang", "-Wall", "-Werror", "-I", str(plugin), str(src), "-o", str(exe)], check=True)
    out = dict(line.split() for line in subprocess.run([str(exe)], check=True, capture_output=True, text=True).stdout.splitlines())

MB = 1 << 20
GB = 1 << 30
check("RobloxPlayer sends Shared buffers from 4 MB to driver-pinned pages by default", out["first_roblox"] == str(4096 << 10))
check("other processes, including a renamed helper, keep the old placement by default",
      out["first_other"] == "0" and out["first_helper"] == "0")
check("a setting turns it on for any process, and 0 or a negative value turns it off",
      out["env_other"] == str(2048 << 10) and out["env_off"] == "0" and out["env_negative"] == "0")
check("the default budget is an eighth of RAM: 1 GB on 8 GB, 2 GB on 16 GB",
      out["budget8"] == str(GB) and out["budget16"] == str(2 * GB))
check("a budget setting is used as given, capped at half of RAM, and 0 refuses every pin",
      out["budget_env"] == str(512 * MB) and out["budget_env_huge"] == str(4 * GB) and out["budget_env_off"] == "0")
check("on 8 GB, Roblox gets 85 of its 12 MB staging buffers pinned, not hundreds", out["staging8"] == "85")
check("the budget admits up to its exact end and refuses one byte past it",
      out["admit_edge"] == "1" and out["admit_over"] == "0" and out["admit_too_big"] == "0")
check("memory pressure at warning or critical refuses every pin; an unreadable level does not",
      out["admit_warn"] == "0" and out["admit_critical"] == "0" and out["admit_unknown_pressure"] == "1")
check("a zero budget and an overflowing total are refused", out["admit_no_budget"] == "0" and out["admit_overflow"] == "0")
check("sizes round up to the import alignment, never below a page, and overflow or a bad alignment fails",
      out["round"] == str(12 * MB + 4096) and out["round_small_align"] == "4096"
      and out["round_overflow"] == "0" and out["round_bad_align"] == "0")
check("the pages are mapped zeroed, writable and aligned for every import alignment", out["map_aligned"] == "1")
check("a length that is not a multiple of the alignment is not mapped", out["map_unaligned_len"] == "1")

create = body(vk, "int nvmtl_vk_buffer_create_hostpin(size_t size, nvk_buffer *out)\n{")
admit = create.index("nvmtl_hostpin_admit(live, len, g_hostpin_budget_bytes, pressure)")
check("the budget is reserved before any page is mapped or pinned",
      admit < create.index("atomic_compare_exchange_weak(&g_hostpin_live") < create.index("nvmtl_hostpin_map(") < create.index("nvmtl_vk_buffer_import_host("))
fail = create[create.index("nvmtl_vk_buffer_import_host("):create.index("out->own_map = p;")]
check("a failed map or import unmaps the pages and gives the reservation back",
      "munmap(p, len)" in fail and "atomic_fetch_sub(&g_hostpin_live, (uint64_t)len)" in fail and "return -1;" in fail)
check("pinned pages are marked kernel-zeroed and keep the requested length",
      "out->own_map = p; out->own_len = len; out->size = size; out->fresh = 1;" in create)

destroy = body(vk, "static bool nvmtl_vk_buffer_destroy_body(nvk_buffer *b)\n{")
unmap = destroy.index("munmap(b->own_map, b->own_len)")
check("the pages are unmapped only after the imported memory is freed, and leave the budget",
      destroy.index("pvkFreeMemory(g_dev, (VkDeviceMemory)b->mem, NULL);") < unmap < destroy.rindex("memset(b, 0, sizeof *b);")
      and "atomic_fetch_sub(&g_hostpin_live, (uint64_t)b->own_len)" in destroy[unmap:])
check("nothing else unmaps them", vk.count("munmap(b->own_map") == 1)

alloc = body(device, "- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)len options:(MTLResourceOptions)opt {")
check("the allocation throttle still refuses every buffer before any placement",
      alloc.index("if (nvmtl_alloc_blocked()) return nil;") < alloc.index("nvmtl_vk_buffer_create_hostpin(") and alloc.count("nvmtl_alloc_blocked()") == 1)
check("only Shared buffers are pinned first",
      "const int64_t first = b->_storage == MTLStorageModeShared ? nvmtl_hostpin_first_bytes() : 0;" in alloc)
check("a pinned buffer skips the system-memory allocation and the VRAM working copy",
      "if (!pinned && nvmtl_vk_buffer_create(" in alloc and "int swc = !pinned &&" in alloc)
check("both system-memory refusals fall back to pinned pages before failing",
      alloc.count("&& nvmtl_shared_spill(b, len)") == 2)
spill = body(device, "static int nvmtl_shared_spill(NVMTLBuffer *b, NSUInteger len) {")
check("the fallback is for Shared buffers at or above its threshold only",
      "min <= 0 || b->_storage != MTLStorageModeShared || (int64_t)len < min" in spill)
check("the fallback defaults to 1 MB for RobloxPlayer and is off elsewhere",
      'nvmtl_hostpin_setting("NVMTL_SHARED_HOSTPIN_MIN_KB", 1024,' in device
      and 'nvmtl_hostpin_setting("NVMTL_SHARED_HOSTPIN_FIRST_KB", 4096,' in device)

print("FAILED" if fails else "all ok")
sys.exit(1 if fails else 0)
