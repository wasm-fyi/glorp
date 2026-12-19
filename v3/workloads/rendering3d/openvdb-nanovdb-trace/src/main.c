#include "nanovdb.h"
#include "glorp_shim.h"
#include "xxhash.h"
#define QOI_IMPLEMENTATION
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#include "qoi.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    NanoGrid grid;
    nanogrid_init(&grid);
    nanogrid_populate_plume(&grid);

    const int W = 72, H = 54;
    uint8_t* rgba = (uint8_t*)glorp_malloc((size_t)W * H * 4);
    TraceStats stats = {0};

    XXH64_state_t* st = XXH64_createState();
    XXH64_reset(st, 0x4E414E4F56444233ULL);

    render_nanovdb_view(&grid, W, H, v3(64.0f, 68.0f, 205.0f), v3(64.0f, 62.0f, 64.0f), rgba, &stats);
    int qoi_len1 = 0;
    void* qoi1 = qoi_encode(rgba, &(qoi_desc){.width = W, .height = H, .channels = 4, .colorspace = QOI_SRGB}, &qoi_len1);
    if (qoi1) {
        XXH64_update(st, qoi1, (size_t)qoi_len1);
        glorp_free(qoi1);
    }

    render_nanovdb_view(&grid, W, H, v3(-48.0f, 82.0f, 150.0f), v3(64.0f, 58.0f, 64.0f), rgba, &stats);
    int qoi_len2 = 0;
    void* qoi2 = qoi_encode(rgba, &(qoi_desc){.width = W, .height = H, .channels = 4, .colorspace = QOI_SRGB}, &qoi_len2);
    if (qoi2) {
        XXH64_update(st, qoi2, (size_t)qoi_len2);
        glorp_free(qoi2);
    }

    XXH64_update(st, &grid.leaf_count, sizeof(grid.leaf_count));
    XXH64_update(st, &grid.lower_count, sizeof(grid.lower_count));
    XXH64_update(st, &stats, sizeof(stats));

    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);
    return digest;
}
