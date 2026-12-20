#include "fsr1.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

#define SRC_W 160
#define SRC_H 90
#define DST_W 320
#define DST_H 180

uint64_t benchmark(void) {
    glorp_heap_reset();

    size_t src_bytes = (size_t)SRC_W * SRC_H * 4u * sizeof(float);
    size_t dst_bytes = (size_t)DST_W * DST_H * 4u * sizeof(float);
    size_t out8_bytes = (size_t)DST_W * DST_H * 4u;

    FsrFrame src = { SRC_W, SRC_H, (float *)glorp_malloc(src_bytes) };
    FsrFrame easu_out = { DST_W, DST_H, (float *)glorp_malloc(dst_bytes) };
    FsrFrame rcas_out = { DST_W, DST_H, (float *)glorp_malloc(dst_bytes) };
    FsrFrame stage_copy = { DST_W, DST_H, (float *)glorp_malloc(dst_bytes) };
    uint8_t *rgba8 = (uint8_t *)glorp_malloc(out8_bytes);

    if (!src.rgba || !easu_out.rgba || !rcas_out.rgba || !stage_copy.rgba || !rgba8) {
        return 0xDEAD0001ULL;
    }

    uint64_t digest = glorp_fnv1a64_init();
    for (int32_t frame = 0; frame < 2; frame++) {
        fsr1_synthesize_frame(&src, frame);
        fsr1_easu_upscale(&src, &easu_out);
        /* Stage upscaled buffer via bulk-memory memcpy before RCAS */
        memcpy(stage_copy.rgba, easu_out.rgba, dst_bytes);
        fsr1_rcas_sharpen(&stage_copy, &rcas_out, 0.88f);
        fsr1_quantize_rgba8(&rcas_out, rgba8);

        uint64_t h = XXH64(rgba8, out8_bytes, (uint64_t)(0x46535231ULL + (uint64_t)frame));
        digest = glorp_fnv1a64_u64(digest, h);
    }
    return digest;
}
