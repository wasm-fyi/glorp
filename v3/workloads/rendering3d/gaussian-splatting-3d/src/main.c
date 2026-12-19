#include "gs_types.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

#define QOI_NO_STDIO
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#define QOI_IMPLEMENTATION
#include "qoi.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    const uint32_t num_gaussians = 4096u;
    const uint32_t width = 224u;
    const uint32_t height = 160u;
    const uint32_t max_keys = 131072u;

    Gaussian3D *gaussians = (Gaussian3D *)glorp_malloc(num_gaussians * sizeof(Gaussian3D));
    ProjectedSplat *splats = (ProjectedSplat *)glorp_malloc(num_gaussians * sizeof(ProjectedSplat));
    TileKey *keys = (TileKey *)glorp_malloc(max_keys * sizeof(TileKey));
    TileKey *scratch = (TileKey *)glorp_malloc(max_keys * sizeof(TileKey));
    uint8_t *rgba = (uint8_t *)glorp_malloc((size_t)width * height * 4u);

    gs_generate_scene(gaussians, num_gaussians);

    XXH64_state_t *hash_st = XXH64_createState();
    XXH64_reset(hash_st, 0x3D6A0551A4597A77ULL);

    // Render 2 orbiting camera viewpoints to exercise view-dependent degree-3 SH & EWA projection
    const float views[2][6] = {
        { 0.35f, 1.85f, 4.75f,  0.00f, 0.35f, -0.25f },
        {-2.65f, 1.45f, 3.85f,  0.10f, 0.40f, -0.35f }
    };

    for (int v = 0; v < 2; ++v) {
        Camera cam;
        gs_setup_camera(&cam,
                        views[v][0], views[v][1], views[v][2],
                        views[v][3], views[v][4], views[v][5],
                        48.0f, width, height);

        uint32_t tile_count = cam.tiles_x * cam.tiles_y;
        TileRange *ranges = (TileRange *)glorp_malloc(tile_count * sizeof(TileRange));

        RenderStats stats;
        memset(&stats, 0, sizeof(stats));

        uint32_t key_count = gs_preprocess_and_emit_keys(
            gaussians, num_gaussians, &cam, splats, keys, max_keys, &stats);

        gs_radix_sort_keys(keys, scratch, key_count);
        gs_build_tile_ranges(keys, key_count, ranges, tile_count, &stats);
        gs_rasterize_tiles_relaxed(splats, keys, ranges, &cam, rgba, &stats);

        // Losslessly compress the rendered 3DGS frame using real vendored QOI encoder
        qoi_desc desc;
        desc.width = width;
        desc.height = height;
        desc.channels = 4;
        desc.colorspace = QOI_SRGB;
        int qoi_len = 0;
        void *qoi_buf = qoi_encode(rgba, &desc, &qoi_len);
        stats.qoi_bytes = (uint32_t)(qoi_len > 0 ? qoi_len : 0);

        if (qoi_buf && qoi_len > 0) {
            XXH64_update(hash_st, qoi_buf, (size_t)qoi_len);
        }
        XXH64_update(hash_st, &stats, sizeof(stats));
    }

    uint64_t digest = XXH64_digest(hash_st);
    XXH64_freeState(hash_st);
    return digest;
}
