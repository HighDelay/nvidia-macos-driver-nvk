#!/usr/bin/env python3
"""Test that the framebuffer GPU copy is off on every device unless the build opts in."""
from rotation.test_support import FB, method, run

policy = method(FB, 'static bool nvrmCopyGpuProvider(')
start = method(FB, 'bool NVRMNVDAFramebuffer::start(IOService *provider)')
assert start.index('PE_parse_boot_argn("nvrmfbcopyflip"') < start.index('if (fCopyPresent) {')
assert 'if (nvrmCopyGpuProvider(provider)) setProperty(NVRM_COPY_PRESENT_VRAM_PROPERTY' in start
assert 'static int gCopyPresentGpu = NVRM_COPY_GPU_DEFAULT != 0;' in FB
assert 'vendor-id' not in policy and 'device-id' not in policy and '0x2206' not in policy
default = FB[FB.index('#ifndef NVRM_COPY_GPU_DEFAULT'):].split('#endif', 1)[0] + '#endif\n'
fixture = r'''
#include <cassert>
struct IOService {
    IOService *parent;
    IOService *getProvider(){ return parent; }
};
'''
checks = r'''
int main() {
    static_assert(NVRM_COPY_GPU_DEFAULT==EXPECTED);
    IOService pci{nullptr}, fb{&pci};
    assert(nvrmCopyGpuProvider(&fb)==(EXPECTED!=0));
    assert(nvrmCopyGpuProvider(&pci)==(EXPECTED!=0));
    assert(nvrmCopyGpuProvider(nullptr)==(EXPECTED!=0));
}
'''
for mode in (None, 0, 1):
    override = '' if mode is None else f'#define NVRM_COPY_GPU_DEFAULT {mode}\n'
    run(override + f'#define EXPECTED {0 if mode is None else mode}\n' + default + fixture + policy + checks)
print('PASS: buffered GPU copy is off on every device by default and follows an explicit build override')
