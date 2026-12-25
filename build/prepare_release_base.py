#!/usr/bin/env python3
"""Prepare a verified release package as the base of the next version.

Copies the package, selects the rebuilt NVK renderer, stamps the new version
on the driver kexts and refreshes every checksum manifest.
"""
import argparse
import json
from pathlib import Path
import plistlib
import re
import shutil
import sys
import tempfile

import stage_package as integrity

RENDERER = integrity.RUNTIME / 'libvulkan_nouveau.dylib'
SYMBOLS = integrity.RUNTIME / 'libvulkan_nouveau.dylib.syms'
KEXTS = (integrity.NVRM, integrity.FRAMEBUFFER, integrity.AGDC, integrity.ACTIVE_ACCEL, *integrity.ACCEL.values())
VERSION_KEYS = ('CFBundleVersion', 'CFBundleShortVersionString')


def parse_version(text):
    integrity.require(re.fullmatch(r'\d+(?:\.\d+){1,2}', text) is not None, 'invalid driver version: ' + repr(text))
    return tuple(int(part) for part in text.split('.'))


def external_symbols(binary):
    listing = integrity.run('nm', '-gj', binary).stdout.split()
    integrity.require(listing, 'renderer has no external symbols')
    return ''.join(name + '\n' for name in sorted(set(listing), key=str.encode))


def stamp_kext(kext, previous, version):
    plist = kext / 'Contents/Info.plist'
    integrity.regular(plist)
    info = plistlib.loads(plist.read_bytes())
    integrity.require(all(info.get(key) == previous for key in VERSION_KEYS),
                      'kext version does not match the base package: ' + str(kext))
    plist.write_bytes(plistlib.dumps({**info, **dict.fromkeys(VERSION_KEYS, version)}, sort_keys=False))
    integrity.run('codesign', '--force', '--sign', '-', '--timestamp=none', kext)
    integrity.run('codesign', '--verify', '--strict', kext)


def prepare(base, output, version, renderer):
    base = Path(base).resolve(strict=True)
    renderer = Path(renderer).resolve(strict=True)
    output = Path(output).absolute()
    integrity.require(not output.exists() and not output.is_symlink(), 'output already exists: ' + str(output))
    integrity.require(not integrity.inside(output.resolve(), base), 'output must be outside the base package')
    integrity.validate_links(base)
    integrity.verify_manifest(base)
    previous = (base / 'VERSION').read_text().strip()
    integrity.require(parse_version(version) > parse_version(previous),
                      f'version {version} must be newer than the base {previous}')
    for path in (RENDERER, SYMBOLS):
        integrity.regular(base / path)
    integrity.run('lipo', renderer, '-verify_arch', 'x86_64')
    integrity.run('codesign', '--verify', '--strict', renderer)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.release-base-', dir=output.parent) as temporary:
        work = Path(temporary) / 'pkgroot'
        shutil.copytree(base, work, symlinks=True)
        integrity.replace_file(renderer, work / RENDERER)
        (work / RENDERER).chmod(0o755)
        (work / SYMBOLS).write_text(external_symbols(work / RENDERER))
        (work / 'VERSION').write_text(version + '\n')
        for kext in KEXTS:
            stamp_kext(work / kext, previous, version)
        for kext in integrity.ACCEL.values():
            integrity.write_manifest(work / kext.parent)
        integrity.write_manifest(work)
        work.rename(output)
    return {'base_version': previous, 'version': version,
            'base_manifest_sha256': integrity.digest(base / 'SHA256SUMS'),
            'renderer_sha256': integrity.digest(output / RENDERER)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('base', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--version', required=True)
    parser.add_argument('--renderer', type=Path, required=True)
    args = parser.parse_args()
    try:
        print(json.dumps(prepare(args.base, args.output, args.version, args.renderer), indent=2))
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        print('STOP: ' + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
