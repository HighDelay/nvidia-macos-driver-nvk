"""Run on a trusted local Mesa build from build/build_nvk.sh on Intel macOS."""
import argparse
import json
import shlex
import subprocess
import tempfile
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('build', type=Path, help='Mesa build directory with compile_commands.json')
    args = parser.parse_args()
    build = args.build.resolve()
    here = Path(__file__).resolve().parent
    entries = json.loads((build / 'compile_commands.json').read_text())
    command = next(e for e in entries if e['file'].endswith('/nir_opt_dead_write_vars.c'))
    flags = command.get('arguments') or shlex.split(command['command'])
    includes = [f for f in flags if f.startswith(('-I', '-D', '-mmacosx-version-min='))]
    libs = [build / 'src' / part for part in (
        'compiler/nir/libnir.a', 'compiler/libcompiler.a', 'util/libmesa_util.a',
        'util/libmesa_util_simd.a', 'util/libmesa_util_clflush.a', 'util/libmesa_util_clflushopt.a',
        'util/blake3/libblake3.a', 'c11/impl/libmesa_util_c11.a')]
    with tempfile.TemporaryDirectory() as tmp:
        for test in ('nir-diff', 'nir-relocate', 'nir-bench'):
            obj = Path(tmp) / (test + '.o')
            binary = Path(tmp) / test
            subprocess.run(['clang', '-std=c11', '-O3', *includes, '-c', here / (test + '.c'),
                            '-o', obj], check=True, cwd=build)
            subprocess.run(['clang++', obj, *libs, '-lz', '-lcompression', '-framework',
                            'CoreFoundation', '-framework', 'IOKit', '-o', binary], check=True)
            subprocess.run([binary], check=True)


if __name__ == '__main__':
    main()
