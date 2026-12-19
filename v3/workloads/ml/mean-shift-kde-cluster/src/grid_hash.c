#include "meanshift.h"
#include <math.h>

static inline uint32_t hash_cell4(int32_t c0, int32_t c1, int32_t c2, int32_t c3) {
    uint32_t h = 2166136261u;
    h = (h ^ (uint32_t)c0) * 16777619u;
    h = (h ^ (uint32_t)c1) * 16777619u;
    h = (h ^ (uint32_t)c2) * 16777619u;
    h = (h ^ (uint32_t)c3) * 16777619u;
    h ^= h >> 16;
    return h & (MS_HASH_CAP - 1u);
}

static inline int32_t quant_coord(float v, float inv_cell) {
    return (int32_t)floorf(v * inv_cell);
}

void grid_hash_build(SpatialGridHash *grid, const float *points, int32_t n, float cell_size) {
    for (int32_t i = 0; i < MS_HASH_CAP; i++) {
        grid->bucket_head[i] = -1;
        grid->cell_key[i][0] = 0x7FFFFFFF;
        grid->cell_key[i][1] = 0x7FFFFFFF;
        grid->cell_key[i][2] = 0x7FFFFFFF;
        grid->cell_key[i][3] = 0x7FFFFFFF;
    }
    grid->cell_size = cell_size;
    const float inv_cell = 1.0f / cell_size;

    for (int32_t p = 0; p < n; p++) {
        const float *pt = &points[p * MS_DIM];
        int32_t c0 = quant_coord(pt[0], inv_cell);
        int32_t c1 = quant_coord(pt[1], inv_cell);
        int32_t c2 = quant_coord(pt[2], inv_cell);
        int32_t c3 = quant_coord(pt[3], inv_cell);

        uint32_t slot = hash_cell4(c0, c1, c2, c3);
        while (grid->bucket_head[slot] != -1) {
            if (grid->cell_key[slot][0] == c0 &&
                grid->cell_key[slot][1] == c1 &&
                grid->cell_key[slot][2] == c2 &&
                grid->cell_key[slot][3] == c3) {
                break;
            }
            slot = (slot + 1u) & (MS_HASH_CAP - 1u);
        }
        grid->cell_key[slot][0] = c0;
        grid->cell_key[slot][1] = c1;
        grid->cell_key[slot][2] = c2;
        grid->cell_key[slot][3] = c3;
        grid->next_point[p] = grid->bucket_head[slot];
        grid->bucket_head[slot] = p;
    }
}
