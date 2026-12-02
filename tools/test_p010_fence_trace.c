/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
#include "../plugin/nvmtl_p010_fence_trace.h"
#include <stdio.h>
#include <string.h>

static int check(int condition, const char *name)
{
    if (!condition) { fprintf(stderr, "FAIL: %s\n", name); return 0; }
    return 1;
}

int main(int argc, char **argv)
{
    int ok = 1;
    ok &= check(NVMTL_SURFACE_UPLOAD_NV12 == 1 && NVMTL_SURFACE_UPLOAD_P010 == 2,
                "format tags stay distinct and stable");
    ok &= check(NVMTL_SURFACE_UPLOAD_Y == 0 && NVMTL_SURFACE_UPLOAD_UV == 1 &&
                NVMTL_SURFACE_UPLOAD_PAIR == 2, "plane tags stay stable");
    ok &= check(!strcmp(nvmtl_surface_upload_plane_name(NVMTL_SURFACE_UPLOAD_Y), "y") &&
                !strcmp(nvmtl_surface_upload_plane_name(NVMTL_SURFACE_UPLOAD_UV), "uv") &&
                !strcmp(nvmtl_surface_upload_plane_name(NVMTL_SURFACE_UPLOAD_PAIR), "pair"),
                "plane output uses stable labels");
    ok &= check(!strcmp(nvmtl_p010_fence_result_name(NVMTL_P010_FENCE_SUCCESS), "success") &&
                !strcmp(nvmtl_p010_fence_result_name(NVMTL_P010_FENCE_DEFERRED), "deferred") &&
                !strcmp(nvmtl_p010_fence_result_name(NVMTL_P010_FENCE_NOT_SUBMITTED), "not_submitted") &&
                !strcmp(nvmtl_p010_fence_result_name(NVMTL_P010_FENCE_SUBMIT_ERROR), "submit_error") &&
                !strcmp(nvmtl_p010_fence_result_name(NVMTL_P010_FENCE_WAIT_ERROR), "wait_error") &&
                !strcmp(nvmtl_p010_fence_result_name(NVMTL_P010_FENCE_TIMEOUT_GIVEUP), "timeout_giveup"),
                "result output uses stable labels");
    nvmtl_fence_wait_measure m = {0};
    nvmtl_fence_wait_measure_add(&m, 100, 135);
    nvmtl_fence_wait_measure_add(&m, 1000, 1080);
    ok &= check(m.wait_ns == 115 && m.calls == 2,
                "sum only time inside each wait call and count both calls");
    nvmtl_fence_wait_measure_add(&m, 2000, 1990);
    ok &= check(m.wait_ns == 115 && m.calls == 3,
                "a backwards clock sample adds no negative duration but records the call");
    const int emit_pair = argc == 2 && !strcmp(argv[1], "--emit-pair-event");
    if (emit_pair || (argc == 2 && !strcmp(argv[1], "--emit-event"))) {
        const nvmtl_p010_fence_event event = {
            .t = 123456789, .pid = 4242, .sid = 77, .seed = 99,
            .plane = emit_pair ? NVMTL_SURFACE_UPLOAD_PAIR : NVMTL_SURFACE_UPLOAD_Y,
            .wait_ns = m.wait_ns, .calls = m.calls,
            .result = NVMTL_P010_FENCE_SUCCESS, .route = NVMTL_P010_FENCE_ROUTE_HOST,
            .vk_result = 0, .rc = 0,
        };
        char line[512];
        const int length = nvmtl_p010_fence_format_event(line, sizeof line, &event);
        if (length <= 0 || (size_t)length >= sizeof line) return 2;
        puts(line);
        return 0;
    }
    puts(ok ? "PASS: P010 fence trace contract" : "FAIL: P010 fence trace contract");
    return ok ? 0 : 1;
}
