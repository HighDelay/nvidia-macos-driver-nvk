#!/usr/bin/env python3
"""A metallib's DYNL import names are resolved the way MTLLibrary.installName documents them.

"@executable_path/..." starts at the program's folder and "@loader_path/..." at the folder of the library that
imports it; a library that is not there is looked for beside the importing library. A plain path stays as it is. The
shipped helper is compiled and run, and the plugin's use of it is checked in the source."""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
load = (root / 'plugin/NVMTLLibraryLoad.m').read_text()
objects = (root / 'plugin/NVMTLObjects.m').read_text()

link = load[load.index('static NVMTLFunction *nvmtl_link_dylibs('):]
link = link[:link.index('\n}\n')]
assert link.index('isEqualToString:name]) dup = YES;') < link.index('NSString *path = nvmtl_dylib_file(name, owner);') \
    < link.index('fileExistsAtPath:path'), 'an import name reaches the disk before it is resolved'
first = objects[objects.index('const BOOL linkFirst ='):]
assert 'nvmtl_air_calls_dynamic_library(_airs[name])' in first[:first.index(';')], \
    'a specialized function that calls a dynamic library is translated before that library is linked'
marker = load[load.index('BOOL nvmtl_air_calls_dynamic_library(NSString *air)\n{'):]
assert '@"@air.dyld_flat_table"' in marker[:marker.index('\n}\n')]
stage = load[load.index('id<MTLFunction> nvmtl_link_stage('):]
assert 'nvmtl_air_calls_dynamic_library(fn->_air)' in stage[:stage.index('\n    if (!fn->_needsLink)')]
defer = objects[objects.index('if (!spec && _airs[name] &&'):]
assert 'nvmtl_air_calls_dynamic_library(_airs[name])' in defer[:defer.index('\n')]
assert 'owner->_rawPath' in link

program = r'''
#include <assert.h>
#include <stdio.h>
#include "nvmtl_dylib_path.h"
static void is(const char *name, const char *program, const char *library, unsigned attempt, const char *want)
{
    char out[64];
    const char *got = nvmtl_dylib_candidate(name, program, library, attempt, out, sizeof out);
    if (want ? !got || strcmp(got, want) : got != NULL) {
        printf("%s attempt %u: %s, wanted %s\n", name, attempt, got ? got : "(none)", want ? want : "(none)");
        assert(0);
    }
}
int main(void)
{
    const char *program = "/A.app/Contents/MacOS/A", *library = "/A.app/Contents/Resources/fx.metallib";
    is("@executable_path/core.metallib", program, library, 0, "/A.app/Contents/MacOS/core.metallib");
    is("@executable_path/../Frameworks/core.metallib", program, library, 0, "/A.app/Contents/MacOS/../Frameworks/core.metallib");
    is("@executable_path/../Frameworks/core.metallib", program, library, 1, "/A.app/Contents/Resources/core.metallib");
    is("@loader_path/lib/core.metallib", program, library, 0, "/A.app/Contents/Resources/lib/core.metallib");
    is("@loader_path/lib/core.metallib", program, library, 1, "/A.app/Contents/Resources/core.metallib");
    is("@rpath/core.metallib", program, library, 0, "/A.app/Contents/Resources/core.metallib");
    is("@executable_path/core.metallib", program, NULL, 0, "/A.app/Contents/MacOS/core.metallib");
    is("@executable_path/core.metallib", program, NULL, 1, NULL);
    is("@loader_path/core.metallib", program, NULL, 0, NULL);
    is("@executable_path/core.metallib", "", library, 0, NULL);
    is("@executable_path/core.metallib", program, library, NVMTL_DYLIB_ATTEMPTS, NULL);
    is("/System/Library/core.metallib", program, library, 0, NULL);
    is("core.metallib", program, library, 0, NULL);
    is("@loader_path", program, library, 0, NULL);
    is("@executable_path/", program, library, 0, NULL);
    is("@loader_path/", program, library, 0, NULL);
    is("", program, library, 0, NULL);
    is(NULL, program, library, 0, NULL);
    is("@executable_path/a-name-that-does-not-fit-in-the-buffer.metallib", program, library, 0, NULL);
    puts("PASS");
    return 0;
}
'''
with tempfile.TemporaryDirectory() as directory:
    source = pathlib.Path(directory) / 'test.c'
    source.write_text(program)
    binary = pathlib.Path(directory) / 'test'
    subprocess.run(['clang', '-std=c11', '-Wall', '-Wextra', '-Werror', '-fsanitize=address,undefined',
                    '-I', str(root / 'plugin'), str(source), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
