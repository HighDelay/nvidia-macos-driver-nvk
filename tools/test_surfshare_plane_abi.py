#!/usr/bin/env python3
from pathlib import Path
import itertools
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
header = (ROOT / 'kexts/NVRM/nvrm_surfshare_abi.h').read_text()
accel = (ROOT / 'kexts/NVRM/accel/nvrm-accel.cpp').read_text()
plugin = (ROOT / 'plugin/nvmtl_vk.c').read_text()


def value(name):
    match = re.search(r'#define\s+' + name + r'\s+(0x[0-9a-fA-F]+|\d+)u?\b', header)
    assert match, name
    return int(match.group(1), 0)


fields = {
    'pending': 1,
    'GPU_MARK': value('NVRM_SS_PLANE_GPU_MARK'),
    'TRYLOCK': value('NVRM_SS_PLANE_TRYLOCK'),
    'GPU_MARK_TRACE': value('NVRM_SS_PLANE_GPU_MARK_TRACE'),
    'GPU_GROUP': value('NVRM_SS_PLANE_GPU_GROUP'),
    'GROUP_OP': value('NVRM_SS_PLANE_GPU_GROUP_OP_MASK'),
    'GROUP_COOKIE': value('NVRM_SS_PLANE_GPU_GROUP_COOKIE_MASK'),
}
for (a, x), (b, y) in itertools.combinations(fields.items(), 2):
    assert x & y == 0, '%s (%#x) overlaps %s (%#x)' % (a, x, b, y)
for name in ('GPU_MARK', 'TRYLOCK', 'GPU_MARK_TRACE', 'GPU_GROUP'):
    assert bin(fields[name]).count('1') == 1, name
assert fields['GPU_MARK'] == 0x80000000 and fields['TRYLOCK'] == 0x40000000

op_shift = value('NVRM_SS_PLANE_GPU_GROUP_OP_SHIFT')
cookie_shift = value('NVRM_SS_PLANE_GPU_GROUP_COOKIE_SHIFT')
cookie_max = value('NVRM_SS_PLANE_GPU_GROUP_COOKIE_MAX')
operations = [value('NVRM_SS_PLANE_GPU_GROUP_' + op) for op in ('PROBE', 'BEGIN', 'JOIN', 'READY', 'PUBLISH', 'ABORT')]
assert fields['GROUP_OP'] >> op_shift == 7 and fields['GROUP_OP'] & ((1 << op_shift) - 1) == 0
assert max(operations) <= fields['GROUP_OP'] >> op_shift and len(set(operations)) == len(operations)
assert cookie_max << cookie_shift == fields['GROUP_COOKIE']
assert fields['pending'] < 1 << cookie_shift

first_legacy_token = int(re.search(r'gSurfWriterNextToken = (0x[0-9a-fA-F]+)u', accel).group(1), 0) + 1
assert cookie_max < first_legacy_token
assert 'gSurfGroupNextCookie >= NVRM_SS_PLANE_GPU_GROUP_COOKIE_MAX' in accel

mark = re.search(r'pnvk_surface_dirty\(g_dev, surfaceID, (0x[0-9a-fA-F]+)u \| \(pending', plugin)
assert mark and int(mark.group(1), 0) == fields['GPU_MARK']
trylock = re.search(r'nvmtl_vk_surface_dirty_try\([^)]*\)\s*\{\s*return nvmtl_vk_surface_mark_newest\(surfaceID, plane, (0x[0-9a-fA-F]+)u\)', plugin)
assert trylock and int(trylock.group(1), 0) == fields['TRYLOCK']
assert fields['GPU_MARK'] & fields['GPU_GROUP'] == 0

print('PASS: surface-share plane flags are disjoint and match the plugin')
sys.exit(0)
