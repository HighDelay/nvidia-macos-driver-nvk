import pathlib
import re
import subprocess
import sys
import tempfile

root = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[1]
vk = (root / "plugin/nvmtl_vk.c").read_text()
contract = (root / "plugin/NVMTLDevice_contract.m").read_text()
objects = (root / "plugin/NVMTLObjects.m").read_text()
fails = 0


def check(name, ok):
    global fails
    print(("ok   " if ok else "FAIL ") + name)
    fails += 0 if ok else 1


def body(text, head):
    start = text.index(head)
    return text[start:text.index("\n}\n", start) + 3]


helper = body(vk, "static void nvmtl_complete_buffer_grace(nvmtl_bgrace *g, bool released)")
harness = r'''
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdlib.h>
typedef struct nvmtl_bgrace { void *completion; } nvmtl_bgrace;
@interface Tracker : NSObject @end
@implementation Tracker @end
''' + helper + r'''
static int run(bool released, bool withBlock) {
    __block int calls = 0;
    __weak Tracker *weak = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    @autoreleasepool {
        nvmtl_bgrace *g = calloc(1, sizeof *g);
        if (withBlock) {
            Tracker *t = [Tracker new];
            weak = t;
            dispatch_block_t completion = ^{ (void)t; calls++; dispatch_semaphore_signal(done); };
            g->completion = (__bridge_retained void *)[completion copy];
        }
        nvmtl_complete_buffer_grace(g, released);
    }
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (released && withBlock ? 2000 : 200) * NSEC_PER_MSEC));
    for (int i = 0; i < 100 && weak; i++) usleep(10000);
    return calls * 10 + (weak ? 1 : 0);
}
int main(void) {
    printf("released %d\n", run(true, true));
    printf("held %d\n", run(false, true));
    printf("empty %d\n", run(true, false));
    return 0;
}
'''

with tempfile.TemporaryDirectory() as tmp:
    src = pathlib.Path(tmp) / "grace.m"
    exe = pathlib.Path(tmp) / "grace"
    src.write_text(harness)
    subprocess.run(["clang", "-fobjc-arc", "-Wall", "-Werror", str(src), "-framework", "Foundation", "-o", str(exe)], check=True)
    out = dict(line.split() for line in subprocess.run([str(exe)], check=True, capture_output=True, text=True).stdout.splitlines())
check("a released import runs the deallocator once and then frees its block", out["released"] == "10")
check("an import that was not freed never runs the deallocator, and its block is still released", out["held"] == "0")
check("a grace without a deallocator is freed", out["empty"] == "0")

destroy = body(vk, "static void nvmtl_destroy_with_grace(nvk_buffer *b, nvmtl_bgrace *reserved)")
dead = destroy.find("if (reserved && !live)")
check("a reserved grace for a buffer that is not live completes at once instead of entering the grace list",
      dead >= 0 and dead < destroy.index("nvmtl_pl_release(") and "nvmtl_complete_buffer_grace(reserved, nvmtl_vk_buffer_destroy_body(b))" in destroy)
finish = body(vk, "static void nvmtl_finish_buffer_grace(nvmtl_bgrace *g)")
check("the grace reap completes through the same helper", "nvmtl_complete_buffer_grace(g, released)" in finish)

nocopy = body(contract, "- (id)newBufferWithBytesNoCopy:(void *)a0 length:(NSUInteger)a1 options:(NSUInteger)a2 deallocator:(id)a3")
nocopy = nocopy[nocopy.index("NVMTLBuffer *b = [NVMTLBuffer new];"):]
first_set = nocopy.index("b->_hostDealloc = a3 ? [a3 copy] : nil;")
check("the deallocator is attached only after a buffer exists", first_set > nocopy.index("nvmtl_vk_buffer_import_host(a0, a1, &b->_shadow)"))
nil_return = nocopy.index("could neither import nor allocate")
fallback_set = nocopy.index("b->_hostDealloc = a3 ? [a3 copy] : nil;", nil_return)
check("a nil result never owns the deallocator", nil_return < fallback_set and "_hostDealloc" not in nocopy[nocopy.rindex("free(grace);", 0, nil_return):nil_return])
imports = [m.start() for m in re.finditer(r"nvmtl_vk_buffer_import_host\(a0, a1, &b->_(?:shadow|b)\) == 0\) \{", nocopy)]
check("both host imports keep their reserved grace", len(imports) == 2 and all("b->_importGrace = grace;" in nocopy[i:i + 200] for i in imports))

dealloc = body(objects, "- (void)dealloc {\n    if (_b.buf && nvmtl_trace_on()) nvtrace(\"BUFFREE")
check("dealloc captures the caller's pointer and length before retiring the import",
      dealloc.index("void *ptr = _hostPtr ?: host->map;") < dealloc.index("nvmtl_retire_import(host, _importGrace, afterFree)"))

print("FAILED" if fails else "all ok")
sys.exit(1 if fails else 0)
