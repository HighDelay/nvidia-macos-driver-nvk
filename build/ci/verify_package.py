#!/usr/bin/env python3
"""Verify a finished driver package and compare it with the previous release."""
import argparse
import json
from pathlib import Path
import plistlib
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import stage_package as integrity
from prepare_release_base import KEXTS, RENDERER, SYMBOLS, VERSION_KEYS, external_symbols

MACHO = b'\xcf\xfa\xed\xfe'
INHERITED = (
    'Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime/libLLVM.dylib',
    'Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime/libzstd.1.dylib',
    'Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/libnvencvt.dylib',
    'Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/nvmtl-air-dis',
    'Library/GPUBundles/nvmtl/libvulkan.1.4.362.dylib',
    'Library/GPUBundles/nvmtl/wine/dxvk/x64/d3d11.dll',
    'Library/GPUBundles/nvmtl/wine/dxvk/x64/dxgi.dll',
    'Library/GPUBundles/nvmtl/wine/vkd3d/x64/d3d12.dll',
    'Library/GPUBundles/nvmtl/wine/vkd3d/x64/d3d12core.dll',
    'nullmoth-runtime-check',
)
PERSONAL = re.compile(rb'/(?:Users|Volumes)/[^\0\n"]{1,120}')


def file_names(root):
    return {path.relative_to(root).as_posix() for path in root.rglob('*') if path.is_file() or path.is_symlink()}


def machos(root):
    for path in sorted(root.rglob('*')):
        if path.is_file() and not path.is_symlink():
            with path.open('rb') as stream:
                if stream.read(4) == MACHO:
                    yield path


def load_commands(path):
    text = integrity.run('otool', '-l', path).stdout
    minimum = re.search(r'\bminos (\S+)', text)
    sdk = re.search(r'\n\s+sdk (\S+)', text)
    uuid = re.search(r'\buuid (\S+)', text)
    return {'minos': minimum and minimum[1], 'sdk': sdk and sdk[1], 'uuid': uuid and uuid[1]}


def number(text):
    return tuple(int(part) for part in text.split('.'))


def verify(root, base, version):
    integrity.validate_links(root)
    integrity.verify_manifest(root)
    integrity.validate_native_gld(root)
    integrity.validate_modeset_abi(root)
    require = integrity.require
    require((root / 'VERSION').read_text() == version + '\n', 'unexpected VERSION')
    identity = json.loads((root / 'PACKAGE-IDENTITY.json').read_text())
    require(identity['package_version'] == version and identity['release_tag'] == f'v{version}-nvk', 'unexpected package identity')
    require(identity['source_dirty'] is False, 'the package was built from modified sources')
    integrity.run('bash', root / 'sums_complete.sh', root)
    metadata = [name for name in file_names(root) if name.split('/')[-1] == '.DS_Store' or '/._' in '/' + name]
    require(not metadata, 'Finder metadata in the package: ' + ', '.join(metadata))
    for kext in KEXTS:
        info = plistlib.loads((root / kext / 'Contents/Info.plist').read_bytes())
        require(all(info.get(key) == version for key in VERSION_KEYS), 'stale kext version: ' + str(kext))
    require((root / SYMBOLS).read_text() == external_symbols(root / RENDERER), 'renderer symbol list is stale')
    binaries = {}
    for path in machos(root):
        name = path.relative_to(root).as_posix()
        integrity.run('lipo', path, '-verify_arch', 'x86_64')
        integrity.run('codesign', '--verify', '--strict', path)
        commands = load_commands(path)
        require(commands['minos'] is None or number(commands['minos']) <= (15, 5), 'requires a newer macOS: ' + name)
        leaked = sorted({match.decode(errors='replace') for match in PERSONAL.findall(path.read_bytes())})
        previous = load_commands(base / name) if (base / name).is_file() else None
        binaries[name] = {**commands, 'previous': previous, 'build_paths': leaked[:5]}
    for bundle in sorted(path for path in root.rglob('*') if path.suffix in ('.kext', '.bundle') and path.is_dir()):
        integrity.run('codesign', '--verify', '--strict', bundle)
    for name in INHERITED:
        require(integrity.digest(root / name) == integrity.digest(base / name), 'inherited file changed: ' + name)
    names, previous_names = file_names(root), file_names(base)
    removed = sorted(previous_names - names)
    require(not removed, 'files of the previous release are missing: ' + ', '.join(removed))
    compared = {name: item for name, item in binaries.items() if item['previous'] and item['uuid']}
    return {
        'version': version, 'source_commit': identity['source_commit'], 'files': len(names),
        'signed_x86_64_binaries': len(binaries),
        'added_files': sorted(names - previous_names),
        'same_uuid_as_previous': [name for name, item in compared.items() if item['uuid'] == item['previous']['uuid']],
        'new_uuid': [name for name, item in compared.items() if item['uuid'] != item['previous']['uuid']],
        'build_metadata_changes': {name: item for name, item in binaries.items() if item['previous']
                                   and any(item[key] != item['previous'][key] for key in ('minos', 'sdk'))},
        'build_paths': {name: item['build_paths'] for name, item in binaries.items() if item['build_paths']},
        'inherited_byte_for_byte': list(INHERITED),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('package', type=Path)
    parser.add_argument('--base', type=Path, required=True)
    parser.add_argument('--version', required=True)
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    report = verify(args.package.resolve(strict=True), args.base.resolve(strict=True), args.version)
    args.report.write_text(json.dumps(report, indent=2) + '\n')
    print(f'{report["files"]} files and {report["signed_x86_64_binaries"]} signed binaries verified')


if __name__ == '__main__':
    main()
