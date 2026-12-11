#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1] / "kexts/NVRMFB/fb/nvrm-fb.cpp").read_text()


def extract(mark, after=0):
    start = source.index(mark, after)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        if source[end] == "{":
            depth += 1
        if source[end] == "}":
            depth -= 1
            if not depth:
                return source[start:end + 1]
    raise AssertionError(mark)


notify = extract('if (functionName && functionName->isEqualTo("NVRMGpuPower"))')
hotplug = extract("void NVRMNVDAFramebuffer::hotplugFire(")
assert "UInt64 s3EdidDeadline = 0;" in notify
assert "st == 1 && (uintptr_t)param2 == 1 && fInternal" in notify
assert "&fS3EdidDeadline, s3EdidDeadline, __ATOMIC_RELEASE" in notify
assert "fb->fDisplay == handles[i]" in hotplug
assert "now < __atomic_load_n(&fb->fS3EdidDeadline" in hotplug
assert "wakingPanel && nvrmRestoreDisplayEdid(gDpy[kdpy], dd)" in hotplug
assert "if (!restored) continue;" in hotplug

fixture = r'''
#include <cassert>
#include <cstdint>
#include <cstring>
using NvU8 = std::uint8_t;
using NvU16 = std::uint16_t;
using NvU32 = std::uint32_t;
constexpr bool NV_TRUE = true;
struct nvrm_dpy_rec {
    bool internal;
    NvU32 handle, edidSize;
    NvU8 edid[256];
};
struct NvKmsKapiDynamicDisplayParams {
    bool connected, overrideEdid;
    NvU32 handle;
    struct { NvU8 buffer[256]; NvU16 bufferSize; } edid;
};
static void nvu_copy(void *dst, const void *src, size_t n) { memcpy(dst, src, n); }
static void nvu_zero(void *dst, size_t n) { memset(dst, 0, n); }
'''
checks = r'''
int main()
{
    nvrm_dpy_rec saved = {true, 7, 256, {}};
    const NvU8 header[] = {0, 255, 255, 255, 255, 255, 255, 0};
    memcpy(saved.edid, header, sizeof header);
    saved.edid[8] = 0x10;
    saved.edid[9] = 0xac;
    saved.edid[126] = 1;
    auto checksum = [](NvU8 *block) {
        unsigned sum = 0;
        for (unsigned i = 0; i < 127; ++i) sum += block[i];
        block[127] = static_cast<NvU8>(-sum);
    };
    checksum(saved.edid);
    saved.edid[128] = 2;
    checksum(saved.edid + 128);

    NvKmsKapiDynamicDisplayParams fallback = {true, false, 7, {{}, 128}};
    fallback.edid.buffer[8] = 0x3a;
    fallback.edid.buffer[9] = 0xc4;
    auto candidate = fallback;
    assert(nvrmRestoreDisplayEdid(saved, &candidate));
    assert(candidate.overrideEdid && candidate.edid.bufferSize == 256);
    assert(!memcmp(saved.edid, candidate.edid.buffer, 256));

    auto wrong = saved;
    wrong.internal = false;
    candidate = fallback;
    assert(!nvrmRestoreDisplayEdid(wrong, &candidate) && !candidate.overrideEdid);
    wrong = saved;
    wrong.edid[129]++;
    assert(!nvrmRestoreDisplayEdid(wrong, &candidate) && !candidate.overrideEdid);
    wrong = saved;
    wrong.edidSize = 128;
    assert(!nvrmRestoreDisplayEdid(wrong, &candidate) && !candidate.overrideEdid);

    candidate = fallback;
    candidate.handle++;
    assert(!nvrmRestoreDisplayEdid(saved, &candidate) && !candidate.overrideEdid);
    candidate = fallback;
    candidate.connected = false;
    assert(!nvrmRestoreDisplayEdid(saved, &candidate) && !candidate.overrideEdid);
    candidate = fallback;
    candidate.edid.buffer[8] = 0x10;
    assert(!nvrmRestoreDisplayEdid(saved, &candidate) && !candidate.overrideEdid);
}
'''
with tempfile.TemporaryDirectory() as directory:
    source_file = Path(directory) / "check.cpp"
    binary = Path(directory) / "check"
    source_file.write_text(fixture + extract("static bool nvrmDefaultEdid(") + "\n" +
                           extract("static bool nvrmRestoreDisplayEdid(") + checks)
    subprocess.run(["clang++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                    str(source_file), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

print("PASS: bounded S3 wake EDID recovery for valid internal panels and rejection of external or invalid replacements")
