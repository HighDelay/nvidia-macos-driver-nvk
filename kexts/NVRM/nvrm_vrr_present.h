/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */
#pragma once

#define NVRM_VRR_FN "nvVrrFrame"
#define NVRM_VRR_ABI_VERSION 1u

struct NVRMVrrStamp { unsigned long long start, earliest, latest, reserved0, reserved1; };
typedef void (*NVRMVrrReport)(unsigned head, const NVRMVrrStamp *stamp);

struct NVRMVrrFrame {
    unsigned version, head;
    bool hasExtension;
    unsigned long long minExtension, maxExtension;
    NVRMVrrReport report;
    bool variable;
};

enum { kNvrmVrrOff = 0, kNvrmVrrFollow = 1, kNvrmVrrForce = 2 };

#define NVRM_VRR_POLICY_KEY "NVRMVariableRefresh"
static inline bool nvrmVrrPolicyValid(unsigned long long policy)
{
    return policy <= kNvrmVrrForce;
}

static inline bool nvrmVrrListed(unsigned hz, unsigned hdrHz)
{
    return !hdrHz || hz <= hdrHz;
}

static inline bool nvrmVrrWanted(int policy, unsigned modeExtension, unsigned long long asked)
{
    return modeExtension && (policy == kNvrmVrrForce || (policy == kNvrmVrrFollow && asked));
}

// A panel left without a new frame repeats the old one at its slowest rate, and an LCD is a little darker or brighter after
// a long refresh than after a short one. Frames that come unevenly, as a desktop's do, swing between the two and the whole
// screen flickers. So the head runs at a variable rate only while frames keep coming faster than the slowest refresh; for
// everything else, and for video below that rate, the fixed rate stays. All times are in ns, frameNs is one fixed refresh.
struct NVRMVrrSteady {
    unsigned long long last, since, settle;   // the last frame, the start of this steady run or variable stretch, how long to wait
    unsigned long long average;               // of the frame times, over about 32 frames
    unsigned recent;                          // one bit per frame, set when it came too late
    unsigned stray;                           // and set when it was far from the average, early or late
    bool on;
};
enum : unsigned long long {
    kNvrmVrrSettleNs = 2000000000ull, kNvrmVrrMaxSettleNs = 8000000000ull,   // doubled each time a stretch was short
    kNvrmVrrShortNs = 3000000000ull, kNvrmVrrPauseNs = 100000000ull, kNvrmVrrStrayNs = 4000000ull,
};
enum { kNvrmVrrLateFrames = 3, kNvrmVrrLateFixed = 5, kNvrmVrrStrayFrames = 6 };   // of the last 32; the last one at a variable rate only
static inline bool nvrmVrrSteady(NVRMVrrSteady *s, unsigned long long now, unsigned long long frameNs, unsigned long long longestNs)
{
    const unsigned long long gap = s->last && now > s->last ? now - s->last : 0;
    if (!s->last || !s->settle) { s->settle = kNvrmVrrSettleNs; s->since = now; s->average = longestNs; }
    s->last = now;
    if (!gap) return s->on;
    // A fixed rate rounds each frame up to the next refresh, so there an even stream has frames up to one refresh longer than
    // its average, but no more than that.
    const unsigned long long rounded = s->average + frameNs + frameNs / 8;
    const bool pause = gap > kNvrmVrrPauseNs;
    s->recent = s->recent << 1 | (gap > (s->on ? longestNs : rounded));
    s->stray = s->stray << 1 | (gap > s->average + kNvrmVrrStrayNs || gap + kNvrmVrrStrayNs < s->average);
    s->average = pause ? longestNs : s->average - s->average / 32 + gap / 32;
    // At a variable rate the real spacing shows: a game stays close to its average, a desktop jumps between 8 and 20 ms, and
    // those jumps are the flicker, even though none of them is longer than the panel's slowest refresh.
    const bool uneven = pause || (s->on && __builtin_popcount(s->stray) >= kNvrmVrrStrayFrames) || __builtin_popcount(s->recent) >= (s->on ? kNvrmVrrLateFrames : kNvrmVrrLateFixed);
    if (uneven) {
        if (s->on) {
            s->settle = now - s->since >= kNvrmVrrShortNs ? (unsigned long long)kNvrmVrrSettleNs : s->settle * 2;
            if (s->settle > kNvrmVrrMaxSettleNs) s->settle = kNvrmVrrMaxSettleNs;
        }
        s->on = false; s->since = now; s->recent = 0;
    } else if (!s->on && s->average < frameNs + frameNs / 20) {
        s->since = now;   // already at the fixed rate, where a variable one changes nothing
    } else if (!s->on && now - s->since >= s->settle && s->average < longestNs - longestNs / 20) {
        s->on = true; s->since = now; s->recent = 0; s->stray = 0;
    }
    return s->on;
}

enum { kNvrmVrrMaxPace = 8, kNvrmVrrBootPace = 4 };
static inline unsigned long long nvrmVrrInterval(unsigned long long current, int divider, unsigned long long *own,
                                                 unsigned long long *written)
{
    if (!*written || current != *written) { *own = current; *written = 0; }
    if (divider < 2 || !*own) { *written = 0; return *own; }
    if (divider > kNvrmVrrMaxPace) divider = kNvrmVrrMaxPace;
    return *written = *own / (unsigned)divider;
}

static inline bool nvrmVrrWindow(unsigned long long pixelClockHz, unsigned hTotal, unsigned vTotal, unsigned vVisible,
                                 unsigned minHz, unsigned long long *activeNs, unsigned long long *shortNs, unsigned long long *longNs)
{
    if (!pixelClockHz || !hTotal || !vTotal || !vVisible || vVisible > vTotal || !minHz) return false;
    const unsigned long long active = 1000000000ull * hTotal * vVisible / pixelClockHz;
    const unsigned long long frame = 1000000000ull * hTotal * vTotal / pixelClockHz;
    const unsigned long long longest = 1000000000ull / minHz;
    if (longest <= frame) return false;
    *activeNs = active; *shortNs = frame; *longNs = longest;
    return true;
}
