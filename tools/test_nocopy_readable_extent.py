import pathlib
import re
import subprocess
import tempfile

source = pathlib.Path(__file__).resolve().parents[1]
text = (source / "plugin" / "NVMTLDevice_contract.m").read_text()

def function(name):
    pattern = rf"^static size_t {re.escape(name)}\([^;\n]*\)\n\{{"
    start = re.search(pattern, text, re.M).start()
    return text[start:text.index("\n}", start) + 2]

def method(selector):
    start = text.index(selector)
    return text[start:text.index("\n}", start) + 2]

harness = r'''
#include <assert.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
#include <unistd.h>
''' + function("nvmtl_readable_extent") + r'''
int main(void) {
    const size_t pg = (size_t)getpagesize();
    uint8_t *m = mmap(NULL, pg * 4, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    assert(m != MAP_FAILED);
    assert(mprotect(m + pg * 2, pg, PROT_NONE) == 0);
    assert(nvmtl_readable_extent(m, pg * 2) == pg * 2);
    assert(nvmtl_readable_extent(m + 16, pg) == pg);
    assert(nvmtl_readable_extent(m, pg * 2 + 1) == pg * 2);
    assert(nvmtl_readable_extent(m + pg + 100, pg * 3) == pg - 100);
    assert(nvmtl_readable_extent(m + pg * 2, pg) == 0);
    assert(mprotect(m + pg, pg, PROT_READ) == 0);
    assert(nvmtl_readable_extent(m, pg * 2) == pg * 2);
    assert(munmap(m + pg * 2, pg) == 0);
    assert(nvmtl_readable_extent(m, pg * 4) == pg * 2);
    assert(nvmtl_readable_extent(m + pg * 2, pg * 2) == 0);
    assert(nvmtl_readable_extent(m + pg * 3, pg) == pg);
    puts("PASS readable extent stops at the first unmapped or unreadable page");
    return 0;
}
'''

with tempfile.TemporaryDirectory() as tmp:
    c = pathlib.Path(tmp) / "extent.c"
    exe = pathlib.Path(tmp) / "extent"
    c.write_text(harness)
    subprocess.run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", str(c), "-o", str(exe)], check=True)
    print(subprocess.run([str(exe)], check=True, capture_output=True, text=True).stdout.strip())

nocopy = method("- (id)newBufferWithBytesNoCopy:(void *)a0 length:(NSUInteger)a1 options:(NSUInteger)a2 deallocator:(id)a3")
null_branch = nocopy.index("if (!a0) {")
extent = nocopy.index("nvmtl_readable_extent(a0, (size_t)a1)")
assert null_branch < extent, "the NULL pointer path must not probe the mapping"
imports = re.findall(r"nvmtl_vk_buffer_import_host\(a0, a1, &b->_(?:shadow|b)\)", nocopy)
assert len(imports) == 2, imports
for call in imports:
    line = nocopy[nocopy.rindex("\n", 0, nocopy.index(call)):nocopy.index(call)]
    assert "readable == (size_t)a1" in line, f"import without a fully mapped range: {line.strip()}"
owned = nocopy.index('getenv("NVMTL_MANAGED_OWNED_VRAM")')
owned_gate = nocopy[nocopy.rindex("if (sm == MTLStorageModeManaged", 0, owned):owned]
assert "readable == (size_t)a1" in owned_gate, "owned staging diffs the caller's whole length"
fallback = nocopy[nocopy.index("could neither import nor allocate"):]
assert "memcpy(b->_b.map, a0, a1)" not in fallback
assert "if (readable) memcpy(b->_b.map, a0, readable);" in fallback
assert "memset((uint8_t *)b->_b.map + readable, 0, (size_t)a1 - readable);" in fallback
assert "b->_hostPtr = a0; b->_hostLen = readable;" in fallback
assert "user(p, n)" in fallback and "const NSUInteger n = a1;" in fallback, "the deallocator must get the caller's length"
print("PASS NoCopy imports only fully mapped ranges and its copy fallback stays inside them")
