#!/usr/bin/env python3
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[1]
source = (root / 'plugin/NVMTLObjects.m').read_text()
a = source.index('typedef struct { float x, y, u, v; } nvmtl_jbr_vertex;')
b = source.index('- (void)nvmtlBindBytes:', a)
HELPER = source[a:b]
bind = source[b:source.index('- (void)setVertexBytes:', b)]
gated = '_ps->_jbrMaskQuads' in bind and 'set == NVMTL_SET_VERTEX' in bind
device = (root / 'plugin/NVMTLDevice.m').read_text()
flag = device.index('ps->_jbrMaskQuads = nvmtl_jbr_mask_pipeline(')
opt_out = '!getenv("NVMTL_NO_JBR_MASK_FIX")' in device[device.rindex('if (', 0, flag):flag]

FIXTURE = r'''
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
%s
static unsigned errors;
static void check(int ok, const char *name) { printf("%%s %%s\n", ok ? "ok  " : "FAIL", name); if (!ok) errors++; }
static void quad(nvmtl_jbr_vertex *q, float x0, float y0, float x1, float y1, float u, float v) {
    nvmtl_jbr_vertex t[6] = {{x0,y0,u,v},{x1,y0,u,v},{x1,y1,u,v},{x1,y1,u,v},{x0,y1,u,v},{x0,y0,u,v}};
    memcpy(q, t, sizeof t);
}
int main(void) {
    nvmtl_jbr_vertex a[12], ref[12];
    quad(a, 10, 6, 314, 22, 224.0f / 256.0f, 128.0f / 160.0f);
    quad(a + 6, 0, 0, 5, 5, 0.25f, 0.5f);
    memcpy(ref, a, sizeof a);
    nvmtl_center_jbr_full_tiles((uint8_t *)a, sizeof a);
    int centred = 1, rest = memcmp(a + 6, ref + 6, 6 * sizeof a[0]) == 0;
    for (int i = 0; i < 6; i++) centred &= a[i].u == 224.5f / 256.0f && a[i].v == 128.5f / 160.0f && a[i].x == ref[i].x && a[i].y == ref[i].y;
    check(centred, "full-tile span moves to the texel centre, positions kept");
    check(rest, "a coverage quad in the same batch is untouched");
    quad(a, 10, 6, 314, 60, 224.0f / 256.0f, 128.0f / 160.0f); memcpy(ref, a, 6 * sizeof a[0]);
    nvmtl_center_jbr_full_tiles((uint8_t *)a, 6 * sizeof a[0]);
    check(!memcmp(a, ref, 6 * sizeof a[0]), "taller than a tile is untouched");
    quad(a, 10, 6, 314, 22, 224.0f / 256.0f, 128.0f / 160.0f); a[3].x += 1; memcpy(ref, a, 6 * sizeof a[0]);
    nvmtl_center_jbr_full_tiles((uint8_t *)a, 6 * sizeof a[0]);
    check(!memcmp(a, ref, 6 * sizeof a[0]), "a non-rectangle is untouched");
    quad(a, 10, 6, 314, 22, 224.0f / 256.0f, 128.0f / 160.0f); memcpy(ref, a, 6 * sizeof a[0]);
    nvmtl_center_jbr_full_tiles((uint8_t *)a, 6 * sizeof a[0] - 16);
    check(!memcmp(a, ref, 6 * sizeof a[0]), "a length that is not whole quads is untouched");
    printf("%%s: %%u failures\n", errors ? "FAIL" : "PASS", errors);
    return errors ? 1 : 0;
}
'''

with tempfile.TemporaryDirectory(prefix='nvmtl-jbr-') as t:
    p = pathlib.Path(t)
    (p / 't.c').write_text(FIXTURE % HELPER)
    r = subprocess.run(['clang', '-O0', str(p / 't.c'), '-o', str(p / 't')], capture_output=True, text=True, timeout=120)
    if r.returncode:
        print(r.stderr[-1500:]); sys.exit(1)
    r = subprocess.run([str(p / 't')], capture_output=True, text=True, timeout=60)
    print(r.stdout, end='')
    ok = r.returncode == 0
print('ok   bind site gated' if gated else 'FAIL bind site is not gated')
print('ok   NVMTL_NO_JBR_MASK_FIX opts out' if opt_out else 'FAIL no NVMTL_NO_JBR_MASK_FIX opt-out')
sys.exit(0 if ok and gated and opt_out else 1)
