#include "bridson.h"
#include "glorp_shim.h"
#include <math.h>

static int fits_3d(
    float x,
    float y,
    float z,
    float width,
    float height,
    float depth,
    float r2,
    float inv_cell,
    int gw,
    int gh,
    int gd,
    const int32_t *grid,
    const Vec3f *samples
) {
    if (x < 0.0f || x >= width || y < 0.0f || y >= height || z < 0.0f || z >= depth) {
        return 0;
    }

    int gx = (int)floorf(x * inv_cell);
    int gy = (int)floorf(y * inv_cell);
    int gz = (int)floorf(z * inv_cell);

    int x0 = gx - 2; if (x0 < 0) x0 = 0;
    int x1 = gx + 2; if (x1 >= gw) x1 = gw - 1;
    int y0 = gy - 2; if (y0 < 0) y0 = 0;
    int y1 = gy + 2; if (y1 >= gh) y1 = gh - 1;
    int z0 = gz - 2; if (z0 < 0) z0 = 0;
    int z1 = gz + 2; if (z1 >= gd) z1 = gd - 1;

    const int stride_z = gw * gh;
    for (int cz = z0; cz <= z1; ++cz) {
        int slice = cz * stride_z;
        for (int cy = y0; cy <= y1; ++cy) {
            int row = slice + cy * gw;
            for (int cx = x0; cx <= x1; ++cx) {
                int32_t idx = grid[row + cx];
                if (idx >= 0) {
                    float dx = x - samples[idx].x;
                    float dy = y - samples[idx].y;
                    float dz = z - samples[idx].z;
                    if (dx * dx + dy * dy + dz * dz < r2) {
                        return 0;
                    }
                }
            }
        }
    }
    return 1;
}

int bridson_sample_3d(
    float width,
    float height,
    float depth,
    float radius,
    int k_attempts,
    uint64_t seed,
    Poisson3DResult *out
) {
    const float inv_sqrt3 = 0.5773502691896257f;
    const float cell_size = radius * inv_sqrt3;
    const float inv_cell = 1.0f / cell_size;
    const int gw = (int)ceilf(width * inv_cell);
    const int gh = (int)ceilf(height * inv_cell);
    const int gd = (int)ceilf(depth * inv_cell);
    const size_t grid_cells = (size_t)gw * (size_t)gh * (size_t)gd;

    int32_t *grid = (int32_t *)glorp_malloc(grid_cells * sizeof(int32_t));
    Vec3f *samples = (Vec3f *)glorp_malloc(grid_cells * sizeof(Vec3f));
    int32_t *active = (int32_t *)glorp_malloc(grid_cells * sizeof(int32_t));
    if (!grid || !samples || !active) {
        glorp_free(grid);
        glorp_free(samples);
        glorp_free(active);
        return 0;
    }

    for (size_t i = 0; i < grid_cells; ++i) {
        grid[i] = -1;
    }

    uint64_t rng = seed;
    size_t n_samples = 0;
    size_t n_active = 0;

    Vec3f first = {
        bridson_rand01(&rng) * width,
        bridson_rand01(&rng) * height,
        bridson_rand01(&rng) * depth
    };

    int fgx = (int)floorf(first.x * inv_cell);
    int fgy = (int)floorf(first.y * inv_cell);
    int fgz = (int)floorf(first.z * inv_cell);
    samples[n_samples] = first;
    grid[(fgz * gh + fgy) * gw + fgx] = 0;
    active[n_active++] = 0;
    n_samples++;

    const float r2 = radius * radius;
    const float two_pi = 6.283185307179586f;

    while (n_active > 0) {
        size_t pick = (size_t)(bridson_splitmix64(&rng) % (uint64_t)n_active);
        int32_t base_idx = active[pick];
        Vec3f base = samples[base_idx];
        int accepted = 0;

        for (int a = 0; a < k_attempts; ++a) {
            float phi = bridson_rand01(&rng) * two_pi;
            float cos_theta = 2.0f * bridson_rand01(&rng) - 1.0f;
            float sin_theta = sqrtf(1.0f - cos_theta * cos_theta);
            float dist = radius * (1.0f + bridson_rand01(&rng));

            float nx = base.x + dist * sin_theta * cosf(phi);
            float ny = base.y + dist * sin_theta * sinf(phi);
            float nz = base.z + dist * cos_theta;

            if (fits_3d(nx, ny, nz, width, height, depth, r2, inv_cell, gw, gh, gd, grid, samples)) {
                int gx = (int)floorf(nx * inv_cell);
                int gy = (int)floorf(ny * inv_cell);
                int gz = (int)floorf(nz * inv_cell);
                int32_t new_idx = (int32_t)n_samples;
                samples[n_samples++] = (Vec3f){ nx, ny, nz };
                grid[(gz * gh + gy) * gw + gx] = new_idx;
                active[n_active++] = new_idx;
                accepted = 1;
                break;
            }
        }

        if (!accepted) {
            active[pick] = active[--n_active];
        }
    }

    glorp_free(grid);
    glorp_free(active);

    out->samples = samples;
    out->count = n_samples;
    out->capacity = grid_cells;
    out->grid_w = gw;
    out->grid_h = gh;
    out->grid_d = gd;
    out->cell_size = cell_size;
    out->min_dist = radius;
    return 1;
}

PoissonQuality bridson_verify_3d(const Poisson3DResult *res, float width, float height, float depth) {
    PoissonQuality q = { 1e30f, 0.0f, 0.0f, 0 };
    if (!res || !res->samples || res->count < 2) {
        return q;
    }

    double sum_nn = 0.0;
    float global_min = 1e30f;

    for (size_t i = 0; i < res->count; ++i) {
        const Vec3f p = res->samples[i];
        if (p.x < 0.0f || p.x >= width || p.y < 0.0f || p.y >= height || p.z < 0.0f || p.z >= depth) {
            return q;
        }
        float nn2 = 1e30f;
        for (size_t j = 0; j < res->count; ++j) {
            if (i == j) continue;
            float dx = p.x - res->samples[j].x;
            float dy = p.y - res->samples[j].y;
            float dz = p.z - res->samples[j].z;
            float d2 = dx * dx + dy * dy + dz * dz;
            if (d2 < nn2) nn2 = d2;
        }
        float nn = sqrtf(nn2);
        if (nn < global_min) global_min = nn;
        sum_nn += (double)nn;
    }

    q.min_pair_dist = global_min;
    q.mean_nn_dist = (float)(sum_nn / (double)res->count);
    const float sphere_vol = (4.0f / 3.0f) * 3.141592653589793f * 0.125f * res->min_dist * res->min_dist * res->min_dist;
    q.packing_density = ((float)res->count * sphere_vol) / (width * height * depth);
    q.valid = (global_min >= res->min_dist * 0.9999f) ? 1 : 0;
    return q;
}
