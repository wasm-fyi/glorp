#include "vello.h"
#include "xxhash.h"

#define QOI_NO_STDIO
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p)    glorp_free(p)
#define QOI_IMPLEMENTATION
#include "qoi.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t acc = (uint64_t)vello_extconst_salt() ^ 0x9e3779b97f4a7c15ULL;

    for (uint32_t frame = 0u; frame < 4u; frame++) {
        glorp_heap_reset();

        Scene scene;
        scene_init(&scene);
        scene_build_frame(&scene, frame);

        CoarseCtx coarse;
        coarse_init(&coarse, 0.04f, 0.06f, 0.12f, 1.0f);
        coarse_emit_scene(&coarse, &scene);

        uint32_t fb_bytes = VELLO_WIDTH * VELLO_HEIGHT * 4u;
        uint8_t *rgba = (uint8_t *)glorp_malloc(fb_bytes);
        vello_fine_render(&coarse, &scene, rgba);

        /* Hash framebuffer and sparse-strip pipeline telemetry with vendored xxHash64 */
        uint64_t fb_hash = XXH64(rgba, fb_bytes, 0x20260000ULL + (uint64_t)frame);
        acc = glorp_fnv1a64_u64(acc, fb_hash);
        acc = glorp_fnv1a64_u64(acc, coarse.total_segs);
        acc = glorp_fnv1a64_u64(acc, coarse.total_crossings);
        acc = glorp_fnv1a64_u64(acc, coarse.total_strips);
        acc = glorp_fnv1a64_u64(acc, coarse.total_wide_cmds);
        acc = glorp_fnv1a64_u64(acc, coarse.culled_cmds);

        /* Losslessly encode the rendered RGBA frame via vendored QOI */
        qoi_desc desc;
        desc.width = VELLO_WIDTH;
        desc.height = VELLO_HEIGHT;
        desc.channels = 4u;
        desc.colorspace = QOI_SRGB;
        int qoi_len = 0;
        void *qoi_bytes = qoi_encode(rgba, &desc, &qoi_len);
        if (qoi_bytes && qoi_len > 0) {
            uint64_t qoi_hash = XXH64(qoi_bytes, (size_t)qoi_len, 0x514F4900ULL + (uint64_t)frame);
            acc = glorp_fnv1a64_u64(acc, (uint64_t)qoi_len);
            acc = glorp_fnv1a64_u64(acc, qoi_hash);
        }
    }

    return acc;
}
