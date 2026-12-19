#include "spectral.h"
#include "glorp_shim.h"
#include "xxhash.h"
#define QOI_IMPLEMENTATION
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#include "qoi.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    SpectralScene scene;
    spectral_scene_build(&scene);

    const int W = 64, H = 48, SPP = 6;
    uint8_t* rgba = (uint8_t*)glorp_malloc((size_t)W * H * 4);
    Vec3* xyz = (Vec3*)glorp_malloc((size_t)W * H * sizeof(Vec3));
    SpectralStats stats = {0};

    render_spectral_frame(&scene, W, H, SPP, rgba, xyz, &stats);

    XXH64_state_t* st = XXH64_createState();
    XXH64_reset(st, 0x4845524F57415645ULL);

    int qlen = 0;
    void* q = qoi_encode(rgba, &(qoi_desc){.width = W, .height = H, .channels = 4, .colorspace = QOI_SRGB}, &qlen);
    if (q) {
        XXH64_update(st, q, (size_t)qlen);
        glorp_free(q);
    }

    XXH64_update(st, xyz, (size_t)W * H * sizeof(Vec3));
    XXH64_update(st, &stats, sizeof(stats));

    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);
    return digest;
}
