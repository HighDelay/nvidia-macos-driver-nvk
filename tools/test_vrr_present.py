#!/usr/bin/env python3
"""Variable refresh follows WindowServer's display-pipe transactions, not only the framebuffer attribute.

nvrm_vrr_present.h is compiled as it ships: when a frame turns variable refresh on or off, and the frame times reported back.
The control is the driver before it, which waited for kIOFBVariableRefreshRate; macOS 26 has no sender of that attribute, so
a full-screen app at 60 or 90 fps left a 48-144 Hz panel at its fixed rate."""
import pathlib, subprocess, tempfile
root = pathlib.Path(__file__).resolve().parents[1]
fb = (root / 'kexts/NVRMFB/fb/nvrm-fb.cpp').read_text()
accel = (root / 'kexts/NVRM/accel/nvrm-accel.cpp').read_text()
for need in ['isEqualTo(NVRM_VRR_FN)', 'me->reportVrrFrame(me->fHwVblLast);', 'if (frame->hasExtension) fVrrAsked = frame->maxExtension;', 'blocked ? 0 : vrrModeExtension()',
             'me->fVrrOn ? me->vrrLongestPeriodAbs() : me->vblPeriodAbs()', 'static int gVrrPolicy = kNvrmVrrFollow;', 'static int gVrrPace = 0;', 'me->paceVrr();',
             'if (!vrrAllowed() || !OSCompareAndSwap(0, 1, &once)) return;', '        vrrBootDefaults();\n',
             'if (!nvrmVrrListed(hz, vrrHdrRate(d))) d.verticalBlankingExtension = 0;',
             'static int gVrrSteadyOnly = 1;', 'sysctl_register_oid(&sysctl__debug_nvrmfb_vrr_steady);', 'nvrmVrrSteady(&fVrrSteady, nowNs, fixedNs, 1000000000ull / fVrrMinHz)',
             '(steady || !__atomic_load_n(&gVrrSteadyOnly, __ATOMIC_RELAXED)) &&']:
    assert need in fb, 'NVRMFB: ' + need
for need in ['version_major != 25', 'nvAccelVrrFrame(this, fb, head, txn);', 'static int gVrrHold = 0;',
             'fb->getProperty(NVRM_VRR_POLICY_KEY) != kOSBooleanTrue', 'nvAccelVrrStop();',
             'nvVrrField(pipe, kPipeStampBuffer) && nvVrrField(pipe, kPipeStampSource)']:
    assert need in accel, 'NVAccel: ' + need
note = fb[fb.index('IOReturn NVRMNVDAFramebuffer::noteVrrFrame('):]; note = note[:note.index('\n}\n')]
assert 'OSAddAtomic(0, &fStopping)' in note, 'noteVrrFrame must refuse calls after stop starts'
stop = fb[fb.index('void NVRMNVDAFramebuffer::stop('):]; stop = stop[:stop.index('\n}\n')]
assert '__atomic_store_n(&fVrrReport, nullptr, __ATOMIC_RELEASE);' in stop, 'stop must clear the VRR report callback'
defaults = fb[fb.index('void NVRMNVDAFramebuffer::vrrBootDefaults()'):]; defaults = defaults[:defaults.index('\n}\n')]
for need in ['gVrrPolicy = kNvrmVrrForce;', 'gVrrPace = kNvrmVrrBootPace;', 'gRgb10Swap = 1;']:
    assert need in defaults, 'nvfbvrr=1 alone must be enough: ' + need
change = fb[fb.index('IOReturn NVRMNVDAFramebuffer::setProperties('):]; change = change[:change.index('\n}\n')]
order = ['if (!value) return super::setProperties(properties);', 'request->getCount() != 1', 'nvrmVrrPolicyValid(', 'kIOClientPrivilegeLocalUser) != kIOReturnSuccess) return kIOReturnNotPrivileged;',
         'if (!vrrAllowed()) return kIOReturnUnsupported;', '__atomic_store_n(&gVrrPolicy']
assert [change.index(s) for s in order] == sorted(change.index(s) for s in order), 'every check comes before the store'
assert change.count('__atomic_store_n') == 1 and 'gRgb10Swap' not in change and 'gVrrPace' not in change, 'the setting changes VRR only, never HDR10 or 10-bit output'
own = fb[fb.index('unsigned NVRMNVDAFramebuffer::vrrModeExtension() const'):]; own = own[:own.index('\n}\n')]
assert 'nvrmVrrListed' not in own, 'a mode listed as a fixed rate still runs at a variable one'
body = accel[accel.index('IOReturn NVDisplayPipe::performTransaction'):]
assert body.index('nvAccelVrrFrame(this') < body.index('nvAccelIopFlip(fb'), 'the state must be set before the flip that carries it'
fixture = r'''
#include <cassert>
#include <cstdio>
#include <initializer_list>
#include "nvrm_vrr_present.h"
struct Run {
    NVRMVrrSteady s = {}; unsigned long long now = 5000000000ull; int switches = 0;
    void frames(double seconds, std::initializer_list<double> ms) {   // the gaps, over and over
        for (double t = 0; t < seconds * 1000;) for (double g : ms) {
            now += (unsigned long long)(g * 1e6); t += g;
            const bool was = s.on; switches += nvrmVrrSteady(&s, now, 8333333, 20833333) != was;
        }
    }
};
int main() {
    { Run r; r.frames(1.5, {13.3}); assert(!r.s.on); r.frames(1, {13.3}); assert(r.s.on);          // 75 fps, after two even seconds
      r.frames(60, {12.1, 14.5, 13.3}); r.frames(0.03, {33}); assert(r.s.on && r.switches == 1);   // one dropped frame is no reason to stop
      r.frames(0.2, {8.3, 33}); assert(!r.s.on);                                                    // uneven: the fixed rate again
      r.frames(3, {13.3}); assert(r.s.on);
      r.frames(0.5, {500}); assert(!r.s.on); }                                                      // a still screen ends it at the next frame
    { Run r; r.frames(3, {16.7, 25}); assert(!r.s.on); }                                            // 48 fps, no faster than the slowest refresh
    { Run r; r.frames(2.1, {16.7, 16.7, 16.7, 16.7, 16.7, 25}); assert(r.s.on); }                   // 55 fps, rounded up by the fixed rate
    { Run r; r.frames(60, {16.7, 14.8, 18.9, 20.1}); assert(r.switches == 1); }                     // 57 fps with its usual jitter
    for (double fps : {24., 30., 40.}) { Run r; r.frames(60, {1000 / fps}); assert(!r.s.on && !r.switches); }
    { Run r; r.frames(120, {8.3, 8.3, 8.3, 8.3, 33.3, 8.3, 16.7, 41.7}); assert(!r.switches); }     // a desktop
    { Run r; for (int i = 0; i < 40; i++) { r.frames(4, {8.3}); r.frames(1, {8.3, 40}); }           // bursts of movement: each try waits longer
      assert(r.switches <= 60);
      r.frames(10.5, {13.3}); assert(r.s.on); }                                                      // and a game after a busy desktop still gets it soon
    { Run r; r.frames(60, {8.3, 8.3, 16.7, 8.3, 25, 8.3, 8.3}); assert(!r.switches); }              // scrolling: fast, but 25 ms is more than rounding
    { Run r; r.frames(3, {13.3}); assert(r.s.on); r.frames(0.4, {8.3, 8.3, 19, 8.3, 20}); assert(!r.s.on); }   // jumps inside the panel's range flicker too
    { Run r; r.frames(3, {13.3}); for (double g = 13.3; g < 19; g += 0.1) r.frames(0.1, {g}); assert(r.s.on && r.switches == 1); }   // a game slowing down
    { Run r; r.frames(60, {8.33}); assert(!r.switches); r.frames(3, {10}); assert(r.s.on); }       // the full rate needs none, 100 fps does

    assert(nvrmVrrWanted(1, 2314, 2314) && !nvrmVrrWanted(1, 2314, 0));

    assert(!nvrmVrrWanted(1, 0, 2314) && !nvrmVrrWanted(0, 2314, 2314) && !nvrmVrrWanted(7, 2314, 2314));
    assert(nvrmVrrWanted(2, 2314, 0) && !nvrmVrrWanted(2, 0, 0));

    assert(!nvrmVrrListed(144, 120) && nvrmVrrListed(120, 120) && nvrmVrrListed(60, 120) && nvrmVrrListed(144, 0) && nvrmVrrListed(144, 144));
    static_assert(kNvrmVrrBootPace >= 2 && kNvrmVrrBootPace <= kNvrmVrrMaxPace, "a divider paceVrr accepts");
    assert(nvrmVrrPolicyValid(0) && nvrmVrrPolicyValid(2) && !nvrmVrrPolicyValid(3) && !nvrmVrrPolicyValid(~0ull) && !nvrmVrrPolicyValid(1ull << 32));

    unsigned long long active, shortest, longest;
    assert(nvrmVrrWindow(497750000, 2720, 1525, 1440, 48, &active, &shortest, &longest));
    assert(active > 7800000 && active < 7900000 && shortest > 8300000 && shortest < 8400000 && longest == 20833333);
    assert(!nvrmVrrWindow(0, 2720, 1525, 1440, 48, &active, &shortest, &longest));
    assert(!nvrmVrrWindow(497750000, 2720, 1525, 1440, 0, &active, &shortest, &longest));
    assert(!nvrmVrrWindow(497750000, 2720, 1525, 1440, 120, &active, &shortest, &longest));

    unsigned long long own = 0, written = 0, shared = 8333500;
    shared = nvrmVrrInterval(shared, 0, &own, &written); assert(shared == 8333500 && !written);
    shared = nvrmVrrInterval(shared, 4, &own, &written); assert(shared == 2083375);
    shared = nvrmVrrInterval(shared, 4, &own, &written); assert(shared == 2083375 && own == 8333500);
    shared = nvrmVrrInterval(shared, 2, &own, &written); assert(shared == 4166750);
    shared = 6944400;
    shared = nvrmVrrInterval(shared, 2, &own, &written); assert(shared == 3472200 && own == 6944400);
    shared = nvrmVrrInterval(shared, 0, &own, &written); assert(shared == 6944400 && !written);
    shared = nvrmVrrInterval(shared, 99, &own, &written); assert(shared == 6944400 / 8);
    shared = nvrmVrrInterval(shared, -1, &own, &written); assert(shared == 6944400);
    shared = 6944400; shared = nvrmVrrInterval(shared, 1, &own, &written); assert(shared == 6944400);
    own = written = 0; assert(nvrmVrrInterval(0, 4, &own, &written) == 0 && !written);
    static_assert(sizeof(NVRMVrrStamp) == 40, "the family copies five 64-bit times");
    puts("PASS: on when WindowServer allows it, off when it sends 0 or the switch is off, frame times inside the panel's range");
}
'''
with tempfile.TemporaryDirectory() as d:
    d = pathlib.Path(d); (d / 't.cpp').write_text(fixture)
    subprocess.run(['clang++', '-std=c++17', '-Wall', '-Werror', f'-I{root}/kexts/NVRM', str(d / 't.cpp'), '-o', str(d / 't')], check=True)
    subprocess.run([str(d / 't')], check=True)
