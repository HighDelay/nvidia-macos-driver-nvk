import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[1]
text = (root / "plugin/NVMTLObjects.m").read_text()
fails = 0


def check(name, ok):
    global fails
    print(("ok   " if ok else "FAIL ") + name)
    fails += 0 if ok else 1


impl = text.index("@implementation NVMTLTexture\n")
check("the backing buffer is a synthesized nonatomic strong property over _backBuf",
      re.search(r"@interface NVMTLTexture \(\)\s*@property\(nonatomic, strong, readonly\) NVMTLBuffer \*nvmtlOwnedBackingBuffer;\s*@end", text[:impl]) is not None
      and "@synthesize nvmtlOwnedBackingBuffer = _backBuf;" in text[impl:impl + 200])
getter = text[text.index("- (id<MTLBuffer>)buffer {", impl):]
getter = getter[:getter.index("\n}\n") + 3]
check("buffer returns the owner's synthesized property instead of the ivar",
      "nvmtlOwnedBackingBuffer" in getter and "_backBuf ? _backBuf" not in getter)
track = text[text.index("static void nvmtl_purge_track(id r, MTLPurgeableState s) {"):]
track = track[:track.index("\n}\n") + 3]
pool = track.find("@autoreleasepool {")
check("purge tracking drains the weak table's temporaries in a local pool",
      0 <= pool < track.index("os_unfair_lock_lock(&gPurgeLock);"))
unlock = "os_unfair_lock_unlock(&gPurgeLock);"
check("the pool ends after the purge lock is released, so a dealloc it triggers can track purges again",
      pool >= 0 and re.fullmatch(r"\s*\}\s*\}\s*", track[track.index(unlock) + len(unlock):]) is not None)

print("FAILED" if fails else "all ok")
sys.exit(1 if fails else 0)
