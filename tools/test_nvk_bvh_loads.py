from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
patch = (root / "nvk/nvk-macos.patch").read_text()
source = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
start = source.index("      static_assert(NVK_BVH_HEADER_SIZE % 8")
stop = source.index("      nir_def *tmax =", start)
body = source[start:stop]
constants = "\n".join(line for line in source.splitlines()
                      if line.startswith(("#define NVK_BVH_NODE_PREFETCH_SIZE ", "#define NVK_BVH_HEADER_SIZE ")))
fixture = r"""
#include <assert.h>
#include <stdint.h>
#include <string.h>
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
typedef struct { uint32_t value[2]; } nir_def;
struct load_info { unsigned align_mul; };
static nir_def pairs[7], words[14];
static unsigned loads;
static nir_def *load(unsigned count, unsigned bits, const uint8_t *addr, struct load_info info) {
    assert(count == 2 && bits == 32 && info.align_mul == 8);
    assert((uintptr_t)addr % 8 == 0 && loads < ARRAY_SIZE(pairs));
    memcpy(pairs[loads].value, addr, sizeof(pairs[loads].value));
    return &pairs[loads++];
}
static nir_def *channel(nir_def *pair, unsigned index) {
    assert(index < 2);
    nir_def *word = &words[2 * (pair - pairs) + index];
    word->value[0] = pair->value[index];
    return word;
}
#define nir_iadd_imm(b, addr, offset) ((addr) + (offset))
#define nir_build_load_global(b, n, bits, addr, ...) load(n, bits, addr, (struct load_info){__VA_ARGS__})
#define nir_channel(b, pair, index) channel(pair, index)
int main(void) {
    _Alignas(16) uint32_t data[16];
    for (unsigned i = 0; i < 16; i++) data[i] = 0xff800000u + i;
    for (unsigned offset = 0; offset <= 2; offset += 2) {
        loads = 0;
        const uint8_t *node_addr = (const uint8_t *)(data + offset);
        @BODY@
        assert(loads == 7 && ARRAY_SIZE(node_data) == 14);
        for (unsigned i = 0; i < ARRAY_SIZE(node_data); i++)
            assert(node_data[i]->value[0] == data[offset + i]);
    }
}
"""
with tempfile.TemporaryDirectory() as directory:
    exe = Path(directory) / "check"
    subprocess.run(["clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
                    "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                    "-x", "c", "-", "-o", str(exe)], check=True, text=True,
                   input=constants + "\n" + fixture.replace("@BODY@", body))
    subprocess.run([str(exe)], check=True)
print("PASS paired BVH loads preserve all 14 words at both 8-byte alignments")
