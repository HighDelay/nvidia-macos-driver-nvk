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
