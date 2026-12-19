#ifndef NVMTL_HOSTPIN_H
#define NVMTL_HOSTPIN_H
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/mman.h>

enum { NVMTL_HOSTPIN_PRESSURE_NORMAL = 1 };

static inline int64_t nvmtl_hostpin_threshold(const char *env_kb, const char *prog, int64_t roblox_kb)
{
    if (env_kb && *env_kb) {
        const long long kb = atoll(env_kb);
        return kb > 0 && kb < (1ll << 40) ? (int64_t)kb << 10 : 0;
    }
    return prog && !strcmp(prog, "RobloxPlayer") && roblox_kb > 0 ? roblox_kb << 10 : 0;
}

static inline uint64_t nvmtl_hostpin_budget(uint64_t ram_bytes, const char *env_mb)
{
    const uint64_t ceiling = ram_bytes / 2;
    if (env_mb && *env_mb) {
        const unsigned long long mb = strtoull(env_mb, NULL, 10);
        return mb > (ceiling >> 20) ? ceiling : (uint64_t)mb << 20;
    }
    return ram_bytes / 8;
}

static inline int nvmtl_hostpin_admit(uint64_t live, uint64_t add, uint64_t budget, int pressure)
{
    if (pressure > NVMTL_HOSTPIN_PRESSURE_NORMAL) return 0;
    return add && add <= budget && live <= budget - add;
}

static inline size_t nvmtl_hostpin_round(size_t size, size_t align)
{
    const size_t page = (size_t)getpagesize();
    if (!size || !align || (align & (align - 1))) return 0;
    if (align < page) align = page;
    if (size > SIZE_MAX - align) return 0;
    return (size + align - 1) & ~(align - 1);
}

static inline void *nvmtl_hostpin_map(size_t len, size_t align)
{
    const size_t page = (size_t)getpagesize();
    if (!len || !align || (align & (align - 1))) return NULL;
    if (align < page) align = page;
    if (len & (align - 1)) return NULL;
    if (align == page) {
        void *p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        return p == MAP_FAILED ? NULL : p;
    }
    if (len > SIZE_MAX - align) return NULL;
    char *q = (char *)mmap(NULL, len + align, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (q == MAP_FAILED) return NULL;
    char *a = (char *)(((uintptr_t)q + align - 1) & ~(uintptr_t)(align - 1));
    if (a > q) munmap(q, (size_t)(a - q));
    if (a + len < q + len + align) munmap(a + len, (size_t)(q + len + align - (a + len)));
    return a;
}

#endif
