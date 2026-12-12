import pathlib
import re
import subprocess
import tempfile

source = pathlib.Path(__file__).resolve().parents[1]
plugin = source / "plugin"
text = (plugin / "nvmtl_vk.c").read_text()

def function(name):
    pattern = rf"^[^;\n]*\b{re.escape(name)}\([^;\n]*\)\n\{{"
    start = re.search(pattern, text, re.M).start()
    body = text.index("\n}", start)
    return text[start:body + 2]

stub = r'''
#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <vulkan/vulkan.h>
#include "nvmtl_vk.h"
enum { MIB = 1024 * 1024 };
static VkPhysicalDeviceMemoryProperties g_memp;
static VkDevice g_dev;
static VkPhysicalDevice g_pdev;
static size_t g_alloc_bytes;
static uint64_t g_heap_vram_refused;
static int g_budget_ext, g_state = 1;
static PFN_vkGetPhysicalDeviceMemoryProperties2 pvkGetPhysicalDeviceMemoryProperties2;
static PFN_vkMapMemory pvkMapMemory;
static PFN_vkUnmapMemory pvkUnmapMemory;
static uintptr_t next_mem;
static int reject_vram, rm_refuses_vram, last_memtype = -1;
static uint64_t now_ns = 1;

#define nvlog(...) ((void)0)
#define clock_gettime_nsec_np(ignored) now_ns
int nvmtl_vk_init(void) { return 0; }
static uint32_t heap_memtype_bits(void) { return 3; }
static size_t nvmtl_buf_guard(void) { return 0; }
static int memtype(uint32_t bits, VkMemoryPropertyFlags required) {
    for (uint32_t i = 0; i < g_memp.memoryTypeCount; i++)
        if ((bits & (1u << i)) &&
            (g_memp.memoryTypes[i].propertyFlags & required) == required)
            return (int)i;
    return -1;
}
static uint64_t nvmtl_vk_headroom_eff(uint64_t budget, int measured) { return 0; }
static int nvmtl_vk_vram_wall(uint64_t size, uint64_t *free_bytes, uint64_t *budget,
                              uint64_t *used, int *measured) {
    return reject_vram;
}
static VkResult pvkAllocateMemory(VkDevice dev, const VkMemoryAllocateInfo *info,
                                  const VkAllocationCallbacks *cb, VkDeviceMemory *out) {
    last_memtype = info->memoryTypeIndex;
    if (rm_refuses_vram && last_memtype == 0) return VK_ERROR_OUT_OF_DEVICE_MEMORY;
    *out = (VkDeviceMemory)++next_mem;
    return VK_SUCCESS;
}
static void pvkFreeMemory(VkDevice dev, VkDeviceMemory mem, const VkAllocationCallbacks *cb) {}
'''

main = r'''
static void *charge_and_free(void *unused)
{
    (void)unused;
    for (unsigned i = 0; i < 10000; i++) {
        uint64_t epoch = nvmtl_vk_budget_charge(1);
        assert(epoch != 0);
        nvmtl_vk_budget_discharge(1, epoch);
    }
    return NULL;
}
int main(void)
{
    g_memp.memoryHeapCount = 1;
    g_memp.memoryHeaps[0].flags = VK_MEMORY_HEAP_DEVICE_LOCAL_BIT;
    g_memp.memoryHeaps[0].size = 1024 * (uint64_t)MIB;
    g_memp.memoryTypeCount = 2;
    g_memp.memoryTypes[0].propertyFlags = VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;
    g_memp.memoryTypes[1].propertyFlags =
        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;

    nvk_heap local, spill, newer;
    uint64_t budget, used, delta;
    nvmtl_vk_vram_budget_sample(&budget, &used, &delta);
    assert(nvmtl_vk_heap_create_body(64 * MIB, 0, &local) == 0 && last_memtype == 0);
    reject_vram = 1;
    assert(nvmtl_vk_heap_create_body(32 * MIB, 0, &spill) == 0 && last_memtype == 1);
    nvmtl_vk_heap_destroy(&spill);
    nvmtl_vk_vram_budget_sample(&budget, &used, &delta);
    assert(delta == 64 * MIB);

    reject_vram = 0;
    rm_refuses_vram = 1;
    assert(nvmtl_vk_heap_create_body(32 * MIB, 0, &spill) == 0 && last_memtype == 1);
    nvmtl_vk_heap_destroy(&spill);
    nvmtl_vk_vram_budget_sample(&budget, &used, &delta);
    assert(delta == 64 * MIB);

    rm_refuses_vram = 0;
    g_vram_bytes = 64 * MIB;
    now_ns += 51000000;
    nvmtl_vk_vram_budget_sample(&budget, &used, &delta);
    assert(used == 64 * MIB && delta == 0);
    assert(nvmtl_vk_heap_create_body(32 * MIB, 0, &newer) == 0 && last_memtype == 0);
    nvmtl_vk_heap_destroy(&local);
    nvmtl_vk_vram_budget_sample(&budget, &used, &delta);
    assert(delta == 32 * MIB);
    nvmtl_vk_heap_destroy(&newer);
    nvmtl_vk_vram_budget_sample(&budget, &used, &delta);
    assert(delta == 0 && g_alloc_bytes == 0);

    pthread_t workers[4];
    for (unsigned i = 0; i < 4; i++) assert(pthread_create(&workers[i], NULL, charge_and_free, NULL) == 0);
    for (unsigned i = 0; i < 4; i++) assert(pthread_join(workers[i], NULL) == 0);
    nvmtl_vk_vram_budget_sample(&budget, &used, &delta);
    assert(delta == 0);
    puts("PASS: both spill paths, budget refresh, release and concurrent accounting");
    return 0;
}
'''
budget = text[text.index("static pthread_mutex_t g_budget_lock"):text.index("// Deliberate, counted leaks")]
names = ["nvmtl_vk_vram_budget_sample", "nvmtl_vk_heap_create_body", "nvmtl_vk_heap_destroy"]
if "static VkDeviceSize nvmtl_heap_fill_size(" in text:
    names.insert(0, "nvmtl_heap_fill_size")
with tempfile.TemporaryDirectory() as work:
    c = pathlib.Path(work) / "probe.c"
    c.write_text(stub + budget + "\n\n".join(map(function, names)) + main)
    exe = str(c.with_suffix(""))
    includes = pathlib.Path.home() / "Vulkan-Headers" / "include"
    subprocess.run(["xcrun", "clang", "-O1", "-g", "-fsanitize=address,undefined",
                    "-fno-sanitize-recover=all", "-I" + str(plugin), "-I" + str(includes),
                    str(c), "-o", exe], check=True)
    subprocess.run([exe], check=True)
