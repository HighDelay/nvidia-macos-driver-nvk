#!/usr/bin/env python3
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
source = (root / "plugin/NVMTLObjects.m").read_text(encoding="utf-8")
start = source.index("static MTLTextureType nvmtl_textype_for_shape(")
end = source.index("\n}", start) + 2

probe = r"""
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
""" + source[start:end] + r"""

static int failures = 0;
static void check(id shape, MTLTextureType expected) {
    MTLTextureType got = nvmtl_textype_for_shape(shape);
    if (got != expected) {
        NSLog(@"shape %@: expected %lu, got %lu", shape, (unsigned long)expected, (unsigned long)got);
        ++failures;
    }
}

int main(void) {
    @autoreleasepool {
        check(@{@"dimension": @"Buffer"}, MTLTextureTypeTextureBuffer);
        check(@{@"dimension": @"D3"}, MTLTextureType3D);
        check(@{@"dimension": @"D1"}, MTLTextureType1D);
        check(@{@"dimension": @"D1", @"arrayed": @YES}, MTLTextureType1DArray);
        check(@{@"dimension": @"Cube"}, MTLTextureTypeCube);
        check(@{@"dimension": @"Cube", @"arrayed": @YES}, MTLTextureTypeCubeArray);
        check(@{@"dimension": @"D2", @"arrayed": @NO, @"array_ref": @YES}, MTLTextureType2D);
        check(@{@"dimension": @"D2", @"arrayed": @YES}, MTLTextureType2DArray);
        check(@{@"dimension": @"D2", @"multisampled": @YES}, MTLTextureType2DMultisample);
        check(@{@"dimension": @"D2", @"multisampled": @YES, @"arrayed": @YES},
              MTLTextureType2DMultisampleArray);
        check(@{@"dimension": @"D2", @"arrayed": NSNull.null, @"multisampled": NSNull.null},
              MTLTextureType2D);
        check(@"2DArray", MTLTextureType2DArray);
        check(@"3D", MTLTextureType3D);
        check(@"CubeArray", MTLTextureTypeCubeArray);
        check(nil, MTLTextureType2D);
    }
    return failures != 0;
}
"""

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "shape"
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
                    "-x", "objective-c", "-", "-framework", "Foundation", "-o", exe],
                   input=probe, text=True, check=True)
    subprocess.run([exe], check=True)
print("PASS: texture shape reflection")
