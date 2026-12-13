import pathlib
import re
import subprocess
import sys
import tempfile

source = pathlib.Path(__file__).resolve().parents[1]
plugin = source / "plugin"
text = (plugin / "nvmtl_vk.c").read_text()


def function(name):
    pattern = rf"^[A-Za-z_][^;\n(]*\b{re.escape(name)}\("
    start = re.search(pattern, text, re.M).start()
    return text[start:text.index("\n}", start) + 2]


def between(first, last):
    start = text.index(first)
    end = text.index("\n", text.index(last, start))
    return text[start:end]


harness = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vulkan/vulkan.h>

typedef struct { int unused; } nvk_image;
static bool g_color_compression, g_depth_compression, g_auto_depth_compression, g_msaa_compression;
static bool requested;
static const char *prog;
#define getprogname() prog

static int nvmtl_vk_depth_create_full_lifetime(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, uint32_t samples,
                                               uint32_t mtl_type, uint32_t layers, uint32_t mips, bool dedicated, nvk_image *out)
{
    requested = dedicated;
    return 0;
}

@@TARGET@@

static void configure(uint32_t vendor)
{
    struct { uint32_t vendorID; } pp = { vendor };
@@POLICY@@
}

enum { NVIDIA = 0x10de, OTHER = 0x1002, D32 = VK_FORMAT_D32_SFLOAT, D32S8 = VK_FORMAT_D32_SFLOAT_S8_UINT, D16 = VK_FORMAT_D16_UNORM };

struct item {
    const char *name, *program, *color, *depth, *workstation;
    uint32_t vendor, w, h, format, samples, type, layers, mips;
    int target, want;
};

#define CASE(name, program, color, depth, ws, vendor, w, h, format, samples, type, layers, mips, target, want) \
    { name, program, color, depth, ws, vendor, w, h, format, samples, type, layers, mips, target, want }

static const struct item items[] = {
    CASE("automatic 2560x1440", "app", 0, 0, 0, NVIDIA, 2560, 1440, D32, 1, 2, 1, 1, 1, 1),
    CASE("automatic 1440x2560", "app", 0, 0, 0, NVIDIA, 1440, 2560, D32, 1, 2, 1, 1, 1, 1),
    CASE("automatic 2048x2048", "app", 0, 0, 0, NVIDIA, 2048, 2048, D32, 1, 2, 1, 1, 1, 1),
    CASE("automatic 3840x2160", "app", 0, 0, 0, NVIDIA, 3840, 2160, D32, 1, 2, 1, 1, 1, 1),
    CASE("automatic 1920x1080 stays off", "app", 0, 0, 0, NVIDIA, 1920, 1080, D32, 1, 2, 1, 1, 1, 0),
    CASE("automatic 2560x1080 stays off", "app", 0, 0, 0, NVIDIA, 2560, 1080, D32, 1, 2, 1, 1, 1, 0),
    CASE("automatic 2048x1024 stays off", "app", 0, 0, 0, NVIDIA, 2048, 1024, D32, 1, 2, 1, 1, 1, 0),
    CASE("automatic 2047x2047 stays off", "app", 0, 0, 0, NVIDIA, 2047, 2047, D32, 1, 2, 1, 1, 1, 0),
    CASE("automatic D32 with stencil stays off", "app", 0, 0, 0, NVIDIA, 2560, 1440, D32S8, 1, 2, 1, 1, 1, 0),
    CASE("automatic D16 stays off", "app", 0, 0, 0, NVIDIA, 2560, 1440, D16, 1, 2, 1, 1, 1, 0),
    CASE("automatic multisample stays off", "app", 0, 0, 0, NVIDIA, 2560, 1440, D32, 4, 4, 1, 1, 1, 0),
    CASE("automatic array stays off", "app", 0, 0, 0, NVIDIA, 2560, 1440, D32, 1, 3, 2, 1, 1, 0),
    CASE("automatic mipmapped stays off", "app", 0, 0, 0, NVIDIA, 2560, 1440, D32, 1, 2, 1, 4, 1, 0),
    CASE("automatic shared target stays off", "app", 0, 0, 0, NVIDIA, 2560, 1440, D32, 1, 2, 1, 1, 0, 0),
    CASE("automatic other vendor stays off", "app", 0, 0, 0, OTHER, 2560, 1440, D32, 1, 2, 1, 1, 1, 0),
    CASE("automatic WindowServer stays off", "WindowServer", 0, 0, 0, NVIDIA, 2560, 1440, D32, 1, 2, 1, 1, 1, 0),
    CASE("WindowServer opt-in", "WindowServer", 0, 0, "1", NVIDIA, 2560, 1440, D32, 1, 2, 1, 1, 1, 1),
    CASE("depth override off", "app", 0, "0", 0, NVIDIA, 2560, 1440, D32, 1, 2, 1, 1, 1, 0),
    CASE("colour override off", "app", "0", 0, 0, NVIDIA, 2560, 1440, D32, 1, 2, 1, 1, 1, 0),
    CASE("colour on", "app", "1", 0, 0, NVIDIA, 1920, 1080, D32S8, 1, 2, 1, 1, 1, 1),
    CASE("colour on, depth off", "app", "1", "0", 0, NVIDIA, 2560, 1440, D32, 1, 2, 1, 1, 1, 0),
    CASE("colour on, other vendor", "app", "1", 0, 0, OTHER, 2560, 1440, D32, 1, 2, 1, 1, 1, 0),
    CASE("depth on alone", "app", 0, "1", 0, NVIDIA, 1920, 1080, D32, 1, 2, 1, 1, 1, 1),
    CASE("depth on alone, shared target", "app", 0, "1", 0, NVIDIA, 1920, 1080, D32, 1, 2, 1, 1, 0, 0),
    CASE("depth on alone, WindowServer", "WindowServer", 0, "1", 0, NVIDIA, 1920, 1080, D32, 1, 2, 1, 1, 1, 0),
    CASE("depth on, colour off", "app", "0", "1", 0, NVIDIA, 1920, 1080, D32, 1, 2, 1, 1, 1, 1),
};

int main(void)
{
    int failures = 0;
    for (size_t i = 0; i < sizeof items / sizeof *items; i++) {
        const struct item *c = &items[i];
        unsetenv("NVMTL_COLOR_COMPRESSION");
        unsetenv("NVMTL_DEPTH_COMPRESSION");
        unsetenv("NVMTL_MSAA_COMPRESSION");
        unsetenv("NVMTL_WS_COLOR_COMPRESSION");
        if (c->color) setenv("NVMTL_COLOR_COMPRESSION", c->color, 1);
        if (c->depth) setenv("NVMTL_DEPTH_COMPRESSION", c->depth, 1);
        if (c->workstation) setenv("NVMTL_WS_COLOR_COMPRESSION", c->workstation, 1);
        prog = c->program;
        configure(c->vendor);
        requested = !c->want;
        nvmtl_vk_depth_create_target(c->w, c->h, c->format, 0, c->samples, c->type, c->layers, c->mips, c->target, NULL);
        const int ok = requested == (c->want != 0);
        printf("%s %s\n", ok ? "ok  " : "FAIL", c->name);
        failures += !ok;
    }
    return failures != 0;
}
'''


def build_and_run(policy, target):
    program = harness.replace("@@TARGET@@", target).replace("@@POLICY@@", policy)
    with tempfile.TemporaryDirectory() as work:
        c = pathlib.Path(work) / "policy.c"
        c.write_text(program)
        exe = str(c.with_suffix(""))
        includes = pathlib.Path.home() / "Vulkan-Headers" / "include"
        subprocess.run(["xcrun", "clang", "-O1", "-g", "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                        "-I" + str(includes), str(c), "-o", exe], check=True)
        return subprocess.run([exe], capture_output=True, text=True)


policy = between('    const char *color_compression = getenv("NVMTL_COLOR_COMPRESSION");', "    g_msaa_compression = ")
target = function("nvmtl_vk_depth_create_target")

result = build_and_run(policy, target)
sys.stdout.write(result.stdout)
if result.returncode:
    sys.exit("the automatic depth compression policy does not hold")

mutants = {
    "an explicit depth override no longer wins": (
        policy, "g_auto_depth_compression = allow_compression && !color_compression && !depth_compression;",
        "g_auto_depth_compression = allow_compression && !color_compression;"),
    "an explicit colour override no longer wins": (
        policy, "g_auto_depth_compression = allow_compression && !color_compression && !depth_compression;",
        "g_auto_depth_compression = allow_compression && !depth_compression;"),
    "WindowServer is no longer excluded": (
        policy, "const bool allow_compression = pp.vendorID == 0x10de && allow_ws_compr;",
        "const bool allow_compression = pp.vendorID == 0x10de;"),
    "other vendors are no longer excluded": (
        policy, "const bool allow_compression = pp.vendorID == 0x10de && allow_ws_compr;",
        "const bool allow_compression = allow_ws_compr;"),
    "stencil formats are no longer excluded": (
        target, "vkfmt == VK_FORMAT_D32_SFLOAT &&", "true &&"),
    "small targets are no longer excluded": (
        target, "const bool large_extent = ", "const bool large_extent = true || "),
    "depth compression on its own no longer works": (
        policy, "if (depth_compression && !strcmp(depth_compression, \"1\")) g_depth_compression = allow_compression;", ""),
}
survivors = []
for name, (where, old, new) in mutants.items():
    if where.count(old) != 1:
        sys.exit(f"the mutant for '{name}' no longer applies to the source")
    changed = where.replace(old, new)
    outcome = build_and_run(changed if where is policy else policy, changed if where is target else target)
    print(("killed  " if outcome.returncode else "SURVIVED ") + name)
    if not outcome.returncode:
        survivors.append(name)
if survivors:
    sys.exit("the test does not detect: " + ", ".join(survivors))
print("PASS: automatic depth compression policy")
