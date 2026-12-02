#!/usr/bin/env python3
"""Offline host checks for the NMFRAME kernel writer and latch evidence.

The writer state machine and flip outcome are extracted from nvrm-accel.cpp;
the one-shot per-head flip-cookie predicate is extracted from the shared KEXT
ABI header. Source-order assertions tie those helpers back to the production
submit, notification, pending-status, and HOME paths.
"""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
ACCEL = ROOT / "kexts/NVRM/accel/nvrm-accel.cpp"
FB = ROOT / "kexts/NVRMFB/fb/nvrm-fb.cpp"
ABI_ACCEL = ROOT / "kexts/NVRM/nvrm_gpuva_abi.h"
ABI_FB = ROOT / "kexts/NVRMFB/nvrm_gpuva_abi.h"


def extract_function(source: str, marker: str) -> str:
    """Return one C/C++ function, respecting comments and quoted strings."""
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    state = "code"
    escaped = False
    i = opening
    while i < len(source):
        c = source[i]
        n = source[i + 1] if i + 1 < len(source) else ""
        if state == "line_comment":
            if c == "\n":
                state = "code"
        elif state == "block_comment":
            if c == "*" and n == "/":
                state = "code"
                i += 1
        elif state in ("string", "char"):
            if escaped:
                escaped = False
            elif c == "\\":
                escaped = True
            elif (state == "string" and c == '"') or (state == "char" and c == "'"):
                state = "code"
        elif c == "/" and n == "/":
            state = "line_comment"
            i += 1
        elif c == "/" and n == "*":
            state = "block_comment"
            i += 1
        elif c == '"':
            state = "string"
        elif c == "'":
            state = "char"
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return source[start:i + 1]
        i += 1
    raise AssertionError(f"unterminated function: {marker}")


def extract_writer_helpers(source: str) -> str:
    start = source.index("static const unsigned kNmFrameWriterSlots")
    end = source.index("static int nvAccelNmFrameTraceSysctl", start)
    return source[start:end]


def run_host_harness(source: str, name: str) -> str:
    compiler = shutil.which("clang++") or shutil.which("c++")
    if not compiler:
        raise SystemExit(f"{name} requires clang++ or c++ on PATH")
    with tempfile.TemporaryDirectory(prefix="nmframe-kernel-") as directory:
        cpp = Path(directory) / "nmframe.cpp"
        binary = Path(directory) / "nmframe"
        cpp.write_text(source)
        subprocess.run([compiler, "-std=c++17", "-O0", str(cpp), "-o", str(binary)], check=True)
        result = subprocess.run([str(binary)], check=True, capture_output=True, text=True)
        return result.stdout.strip()


accel = ACCEL.read_text()
fb = FB.read_text()
abi_accel = ABI_ACCEL.read_text()
abi_fb = ABI_FB.read_text()
assert abi_accel == abi_fb, "duplicated NVRM flip ABI headers must remain byte-identical"

writer_helpers = extract_writer_helpers(accel)
flip_outcome_enum = accel[accel.index("enum { kNvFlipShown"):
                          accel.index("static int nvAccelFlipOutcome(")]
flip_outcome = extract_function(accel, "static int nvAccelFlipOutcome(")
flip_cookie_claim = extract_function(abi_accel, "static inline int nvrm_frame_trace_claim(")
slot_start = fb.index("struct NVRMFrameTraceInfo")
slot_end = fb.index("class NVRMNVDAFramebuffer", slot_start)
frame_trace_slots = fb[slot_start:slot_end]

writer_harness = r'''#include <cassert>
#include <cstdint>
#include <cstdio>
using SInt64 = int64_t;
using IOReturn = int;
static constexpr IOReturn kIOReturnSuccess = 0;
static constexpr IOReturn kIOReturnBusy = -1;
static constexpr IOReturn kIOReturnNotReady = -2;  // distinct host sentinel for the asleep outcome
struct IOSimpleLock { unsigned lockDepth = 0; };
static IOSimpleLock gFakeSimpleLock;
static IOSimpleLock *IOSimpleLockAlloc() { return &gFakeSimpleLock; }
static void IOSimpleLockFree(IOSimpleLock *) {}
static void IOSimpleLockLock(IOSimpleLock *lock) { ++lock->lockDepth; }
static void IOSimpleLockUnlock(IOSimpleLock *lock) { assert(lock->lockDepth); --lock->lockDepth; }
static bool nvSurfTraceIdentitySafe(unsigned) { return true; }  // the real predicate is exercised in test_surface_mark_dispatch.py
static bool OSCompareAndSwapPtr(void *oldValue, void *newValue, void *volatile *address) {
    if (*address != oldValue) return false;
    *address = newValue;
    return true;
}
static int gNmFrameTrace = 1;
static int gSurfGpuOn = 1;
''' + writer_helpers + r'''
''' + flip_outcome_enum + flip_outcome + r'''
static NVSurfWriter *find_writer(unsigned id) {
    for (unsigned i = 0; i < kNmFrameWriterSlots; ++i)
        if (gSurfWriter[i].id == id) return &gSurfWriter[i];
    return nullptr;
}
int main() {
    nvSurfWriterReset();
    const unsigned first = nvSurfWriterMark(41, true, true);
    assert(first != 0 && nvSurfWriterCurrent(41) == first);
    assert(nvSurfWriterMark(41, false, false) == 0);
    assert(nvSurfWriterCurrent(41) == first && "a completed unambiguous writer remains joinable");

    const unsigned overlapBase = nvSurfWriterMark(42, true, true);
    assert(overlapBase != 0);
    assert(nvSurfWriterMark(42, true, true) == 0);
    assert(nvSurfWriterCurrent(42) == 0 && "overlapping writers must fail closed");
    NVSurfWriter *overlap = find_writer(42);
    assert(overlap && overlap->pending != 0 && overlap->ambiguous);
    // The plugin emits exactly one kernel READY after its per-surface hold set drains.
    assert(nvSurfWriterMark(42, false, false) == 0);
    overlap = find_writer(42);
    assert(overlap && overlap->pending == 0 && overlap->token == 0);
    assert(nvSurfWriterCurrent(42) == 0 && "one final READY clears overlap, not its lost identity");
    const unsigned recovered = nvSurfWriterMark(42, true, true);
    assert(recovered != 0 && recovered != overlapBase);
    assert(nvSurfWriterCurrent(42) == recovered);
    assert(nvSurfWriterMark(42, false, false) == 0);
    assert(nvSurfWriterCurrent(42) == recovered);

    assert(nvAccelFlipOutcome(kIOReturnSuccess) == kNvFlipShown);
    assert(nvAccelFlipOutcome(kIOReturnBusy) == kNvFlipKept);
    assert(nvAccelFlipOutcome(kIOReturnNotReady) == kNvFlipAsleep);
    assert(nvAccelFlipOutcome(1) == kNvFlipRefused);
    std::puts("PASS writer lifetime, overlap invalidation/recovery, and busy outcome");
}
'''

cookie_harness = r'''#include <cassert>
#include <cstdint>
''' + flip_cookie_claim + r'''
int main() {
    volatile unsigned long long headFlip[8] = {};
    headFlip[0] = 0x101;
    headFlip[3] = 0x303;
    assert(!nvrm_frame_trace_claim(&headFlip[0], 0x303));
    assert(headFlip[0] == 0x101 && headFlip[3] == 0x303);
    assert(nvrm_frame_trace_claim(&headFlip[0], 0x101));
    assert(headFlip[0] == 0 && headFlip[3] == 0x303);
    assert(!nvrm_frame_trace_claim(&headFlip[0], 0x101) && "a duplicate completion may not double-latch");
    assert(nvrm_frame_trace_claim(&headFlip[3], 0x303));
    assert(headFlip[3] == 0);
}
'''

slot_harness = r'''#include <cassert>
#include <cstdarg>
#include <cstdio>
#include <cstring>
using UInt64 = unsigned long long;
using UInt32 = unsigned int;
using SInt32 = int;
static int OSAddAtomic(int delta, volatile SInt32 *value) {
    return __atomic_add_fetch(value, delta, __ATOMIC_ACQ_REL);
}
static void IOLog(const char *format, ...) {
    va_list args; va_start(args, format); std::vprintf(format, args); va_end(args);
}
static void kprintf(const char *, ...) {}
#define NVRM_FLIP_FLAG_FRAME_TRACE 0x80000000u
struct NVRMFlipRequest { UInt32 flags=0, surfaceID=0, writerToken=0; UInt64 traceFlip=0; };
''' + flip_cookie_claim + frame_trace_slots + r'''
static NVRMFrameTraceSlot gpu0[8] = {};
static NVRMFrameTraceSlot gpu1[8] = {};
int main() {
    NVRMFlipRequest request = {NVRM_FLIP_FLAG_FRAME_TRACE, 71, 11, 101};
    const NVRMFrameTraceInfo requestInfo = nvrmFrameTraceRequest(&request, true);
    assert(requestInfo.sid == 71 && requestInfo.writer == 11 && requestInfo.flip == 101);
    assert(nvrmFrameTraceRequest(&request, false).flip == 0 && "unapproved requests carry no trace metadata");
    assert(nvrmFrameTracePrepare(gpu0, 1, 71, 11, 0, 101));
    assert(nvrmFrameTracePrepare(gpu0, 6, 92, 0, 1, 202));
    assert(nvrmFrameTracePrepare(gpu1, 1, 81, 21, 2, 111));
    assert(!nvrmFrameTracePrepare(gpu0, 1, 73, 13, 0, 303) && "a busy head slot cannot be overwritten");
    assert(!nvrmFrameTracePrepare(gpu0, 8, 75, 14, 1, 404) && "an impossible KMS head cannot create trace evidence");
    nvrmFrameTraceAccepted(gpu0, 1, 303, 1000);  // rejected/busy cookie: no submission record
    nvrmFrameTraceAccepted(gpu0, 1, 101, 1001);  // only an accepted primary submit is a swap record
    nvrmFrameTraceLatch(gpu0, 6, 2000);          // one head completing preserves the other head slot
    assert(__atomic_load_n(&gpu0[1].flip, __ATOMIC_ACQUIRE) == 101);
    assert(__atomic_load_n(&gpu1[1].flip, __ATOMIC_ACQUIRE) == 111 && "framebuffer instances must not share cookies");
    nvrmFrameTraceLatch(gpu0, 6, 2001);          // duplicate notification/poll has no second claim
    nvrmFrameTraceCancel(gpu0, 1, 999);          // cancellation must match the pending cookie
    assert(__atomic_load_n(&gpu0[1].flip, __ATOMIC_ACQUIRE) == 101);
    nvrmFrameTraceCancel(gpu0, 1, 101);          // busy/rejected work is cancelled, never called latched
    nvrmFrameTraceLatch(gpu0, 1, 3000);
    nvrmFrameTraceLatch(gpu1, 1, 3010);
    assert(nvrmFrameTracePrepare(gpu0, 1, 74, 12, 3, 103));
    nvrmFrameTraceLatch(gpu0, 1, 4000);
}
'''

writer_result = run_host_harness(writer_harness, "NMFRAME writer host test")
run_host_harness(cookie_harness, "NMFRAME per-head cookie host test")
slot_output = run_host_harness(slot_harness, "NMFRAME per-head trace slot host test")
slot_rows = [line for line in slot_output.splitlines() if line.startswith("NMFRAME event=")]
slot_fields = [dict(part.split("=", 1) for part in line.split()[1:]) for line in slot_rows]
assert [(r["event"], r["sid"], r["writer"], r["pipe"], r["head"], r["head_space"], r["flip"]) for r in slot_fields] == [
    ("swap", "71", "11", "0", "1", "kms", "101"),
    ("latch", "92", "0", "1", "6", "kms", "202"),
    ("latch", "81", "21", "2", "1", "kms", "111"),
    ("latch", "74", "12", "3", "1", "kms", "103"),
], f"unexpected per-head submit/latch evidence: {slot_rows!r}"

# Tie the pure helpers to the production event, status-poll, submit and HOME paths.
submit = extract_function(fb, "NvBool NVRMNVDAFramebuffer::submitConfig(")
event_callback = extract_function(fb, "static void eventCallback(")
waiter = extract_function(fb, "bool NVRMNVDAFramebuffer::waitFlipDone(")
home = extract_function(accel, "static IOReturn nvAccelIopHome(IOService *fb, unsigned head)\n{")
copy_present = extract_function(accel, "static bool nvAccelCopyToScanout(IOAccelResource2 *res, unsigned long long traceFlip)\n{")

apply = submit.index("const NvBool accepted = fKms->applyModeSetConfig(fDev, cfg, rep, NV_TRUE);")
rejected = submit.index("if (!accepted || rep->flipResult != NV_KMS_FLIP_RESULT_SUCCESS)", apply)
accepted_trace = submit.index("nvrmFrameTraceAccepted(", rejected)
assert apply < rejected, "the KAPI acceptance result must be checked before reporting a flip"
assert apply < rejected < accepted_trace, "only a successful KAPI submit may become latch evidence"
assert "NV_KMS_FLIP_RESULT_IN_PROGRESS" in submit[:apply], "a busy prior flip must return before a new submit is accepted"
surface_match = submit.index("if (primary->config.surface != frameTrace->surface) continue;")
prepare = submit.index("if (nvrmFrameTracePrepare(", surface_match)
prepared_head = submit.index("traceHeads |= 1u << h;", prepare)
assert surface_match < prepare < prepared_head, \
    "a frame's IOSurface/writer may be attached only to heads submitting that exact KAPI surface"
accepted_guard = submit.rindex("if (traceHeads && frameTrace && frameTrace->flip)", 0, accepted_trace)
assert accepted_guard > rejected and accepted_trace > accepted_guard, \
    "accepted and cancelled evidence must be limited to heads that reserved the matching surface/cookie slot"
assert "flipOccurred.head" in event_callback and "flipWake(event->u.flipOccurred.head)" in event_callback, \
    "hardware notification must wake the wait for its reported physical head"
assert "nvrmFrameTraceLatch(" not in event_callback, \
    "a notification alone is a wake signal, not proof that the per-head primary notifier completed"
status_query = waiter.index("if (!fKms->getFlipPendingStatus(")
query_error = waiter.index("return false;", status_query)
status_latch = waiter.index("nvrmFrameTraceLatch(", query_error)
assert status_query < query_error < waiter.index("if (headPending == NV_FALSE)", query_error) < status_latch, \
    "latch evidence must follow a successful per-head KAPI status query"
assert "nvrmFrameTraceLatch(" in waiter and "if (headPending == NV_FALSE)" in waiter and "traceFlip != ~0ull" in waiter, \
    "successful not-pending status must claim the latch for the head being polled"
assert "NVRMFrameTraceSlot fNmFrameTraceSlots[8] = {}" in fb, \
    "frame trace cookies must belong to each framebuffer instance, not global head-only state"
assert '"NVRMKMSHead"' in fb and 'fIndex, frameTrace->flip' in submit, \
    "the framebuffer pipe slot must be explicitly mapped to its assigned NVKMS head"
assert 'head_space=kms' in fb and 'pipe=%u head=%u' in fb, \
    "zero-copy records must distinguish the NVKMS head from its framebuffer pipe slot"
assert "nvAccelFramebufferKmsHead(fb)" in accel and 'kmshead=%d' in accel, \
    "active-aperture copies must resolve KMS head from the framebuffer mapping or report unknown"
assert 'head_space=pipe' in accel and 'dst=active_aperture' in accel and 'op=%llu' in accel, \
    "an active-aperture copy must carry its own operation identity without masquerading as a flip"
assert "holds NVRMDisplayGate and its primary-head gate from prepare through notifier polling" in fb, \
    "document the lock lifetime that protects per-head payload identity across submit and poll"
assert "nvAccelFrameTraceFlip(" not in home, "HOME restoration must not mint a frame cookie"
assert not re.search(r"\bf\.traceFlip\s*=", home), "HOME restoration must not carry a frame cookie"
assert not re.search(r"\bf\.flags\s*\|=.*NVRM_FLIP_FLAG_FRAME_TRACE", home), \
    "HOME restoration must not masquerade as a video frame"
assert '"NMFRAME event=copy' in copy_present and "event=latch" not in copy_present, \
    "copy mode records copy completion and must not fabricate a hardware flip/latch"
assert "flip=%llu" not in copy_present, "copy operation IDs must not be labeled as flip cookies"
assert copy_present.index('"NMFRAME event=copy') > copy_present.index('__asm__ volatile("sfence"'), \
    "copy completion must be logged after write-combining aperture writes are fenced"

transaction = extract_function(accel, "IOReturn NVDisplayPipe::performTransaction(IOAccelDisplayPipeTransaction2 *txn)")
assert transaction.index("copyQueued = traceCopy") < transaction.index("nvSurfWaitReady(") < transaction.index("copySourceReady = traceCopy") < transaction.index("copyBegin = traceCopy"), \
    "queue time, GPU/source readiness and first CPU byte sampling must have distinct timestamps"
assert "writer0=%u writer_ready=%u writer=%u" in transaction, \
    "copy lineage must retain initial, pre-read and post-copy writer checks"
assert transaction.index("copyBegin =") < transaction.index("for (unsigned y = 0; y < h; y++)"), \
    "copy begin must precede the first scanout read/write loop"

print(writer_result)
print("PASS per-instance/per-head submit/latch/cancel records, busy exclusion, and HOME exclusion")
