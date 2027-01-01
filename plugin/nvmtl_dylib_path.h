#ifndef NVMTL_DYLIB_PATH_H
#define NVMTL_DYLIB_PATH_H

#include <stddef.h>
#include <stdio.h>
#include <string.h>

enum { NVMTL_DYLIB_ATTEMPTS = 2 };

static inline const char *nvmtl_dylib_candidate(const char *name, const char *program, const char *library,
                                                unsigned attempt, char *out, size_t size)
{
    static const char by_program[] = "@executable_path/";
    if (!name || name[0] != '@' || attempt >= NVMTL_DYLIB_ATTEMPTS) return NULL;
    const char *tail = attempt ? strrchr(name, '/') : strchr(name, '/');
    const char *base = !attempt && !strncmp(name, by_program, sizeof by_program - 1) ? program : library;
    const char *end = tail && tail[1] && base ? strrchr(base, '/') : NULL;
    if (!end) return NULL;
    const int length = snprintf(out, size, "%.*s%s", (int)(end - base), base, tail);
    return length > 0 && (size_t)length < size ? out : NULL;
}

#endif
