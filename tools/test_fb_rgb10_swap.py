#!/usr/bin/env python3
"""debug.nvrmfb_rgb10_swap=1: a 30-bit head flips to macOS's own l10r surface, HDR10 included, instead of copying it.

The predicate is compiled from the driver and must be false for every single condition that makes a flip unsafe. The colour
half checks that the display engine's view of an l10r word (X2B10G10R10 with red and blue exchanged by the input matrix)
is exactly what the copy route shows for the same word."""
import pathlib, re, subprocess, tempfile
root = pathlib.Path(__file__).resolve().parents[1]
fb = (root / 'kexts/NVRMFB/fb/nvrm-fb.cpp').read_text()

def method(name):
    start = fb.index('    bool ' + name + '() const\n    {')
    return fb[start:fb.index('\n    }\n', start) + 7]
predicate = method('directRgb10')
assert 'static int gRgb10Swap = 0;' in fb, 'copying stays the default'
assert 'if (directRgb10()) return true;' in method('canFlipL10r')
assert '(fScan30 || fScanWant30) && !directRgb10() ? 128 : 0)' in fb, 'no variable refresh while frames are copied'
assert 'const bool swapInputs = l10r && l10rSwapsInput();' in fb
assert 'if (l10r) sp.format = l10rSwapsInput() ? NvKmsSurfaceMemoryFormatX2B10G10R10' in fb, 'format and matrix from one rule'
assert 'return !fL10rFlipEnabled;' in fb
assert 'fRgb10Swap = (fmts & (1ull << NvKmsSurfaceMemoryFormatX2B10G10R10)) != 0;' in fb, 'only where NVKMS lists the format'
matrix = fb[fb.index('template <typename Matrix> static inline void nvrmL10rInput'):]
matrix = matrix[:matrix.index('\n}\n') + 3]
needed = ['fRgb10Swap', 'fModeSet', 'fScan30']
refused = ['fScanWant30', 'fScanConsole', 'fConsoleAperture', 'fHeadSlept', 'fSubmissionFaulted', 'fDpyLost', 'fCurTransform',
           'fSurActive', 'fSurBuilding', 'fHidden']
assert set(re.findall(r'\bf[A-Z]\w+', predicate)) == set(needed + refused), 'a condition was added or removed: update this test'
checks = ''.join(f'    {{ Head h; h.{n} = false; assert(!h.directRgb10()); }}\n' for n in needed)
checks += ''.join(f'    {{ Head h; h.{n} = true; assert(!h.directRgb10()); }}\n' for n in refused)
fixture = r'''
#include <cassert>
#include <cstdio>
#include "nv_iop_pixel.h"
''' + matrix + r'''
static int gRgb10Swap = 1;
struct Head {
    bool ''' + ', '.join(n + ' = true' for n in needed) + ', ' + ', '.join(n + ' = false' for n in refused) + ';\n' + predicate + r'''
};
struct Csc { int m[3][4]; };
int main() {
    { Head h; assert(h.directRgb10()); gRgb10Swap = 0; assert(!h.directRgb10()); gRgb10Swap = 7; assert(!h.directRgb10()); gRgb10Swap = 1; }
''' + checks + r'''
    Csc csc = {{{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}}};
    nvrmL10rInput(csc);
    const unsigned words[] = {0u, 0xffffffffu, 0x3ff00000u, 0x000ffc00u, 0x000003ffu, 0xc0000000u | 940u << 20 | 64u << 10 | 512u, 0x12345678u};
    for (unsigned word : words) {
        unsigned copied = 0;
        nv_iop_convert_row(&copied, &word, 1, NV_IOP_FMT_L10R, true);
        const auto field = [](unsigned v, int c) { return (int)(v >> (10 * c) & 1023u); };
        for (int c = 0; c < 3; c++) {
            int direct = csc.m[c][3];
            for (int k = 0; k < 3; k++) direct += csc.m[c][k] * field(word, k);
            assert(direct == field(copied, c));
        }
    }
    puts("PASS: off by default, refused in every unsafe state, and the same colours as the copy");
}
'''
with tempfile.TemporaryDirectory() as d:
    d = pathlib.Path(d); (d / 't.cpp').write_text(fixture)
    subprocess.run(['clang++', '-std=c++17', '-Wall', '-Werror', '-Wno-unused-function', f'-I{root}/kexts/NVRM/accel', str(d / 't.cpp'), '-o', str(d / 't')], check=True)
    subprocess.run([str(d / 't')], check=True)
