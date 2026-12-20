#include "bridson.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static int point_blocked_2d(float x, float y, const CircleObstacle *obs, size_t n_obs) {
    for (size_t i = 0; i < n_obs; ++i) {
        float dx = x - obs[i].cx;
        float dy = y - obs[i].cy;
        if (dx * dx + dy * dy <= obs[i].radius * obs[i].radius) {
            return 1;
        }
    }
    return 0;
}

static int fits_2d(
    float x,
    float y,
    float width,
    float height,
    float r2,
    float inv_cell,
    int gw,
    int gh,
    const int32_t *grid,
    const Vec2f *samples,
    const CircleObstacle *obs,
    size_t n_obs
) {
    if (x < 0.0f || x >= width || y < 0.0f || y >= height) {
        return 0;
    }
    if (point_blocked_2d(x, y, obs, n_obs)) {
        return 0;
    }

    int gx = (int)floorf(x * inv_cell);
    int gy = (int)floorf(y * inv_cell);

    int x0 = gx - 2; if (x0 < 0) x0 = 0;
    int x1 = gx + 2; if (x1 >= gw) x1 = gw - 1;
    int y0 = gy - 2; if (y0 < 0) y0 = 0;
    int y1 = gy + 2; if (y1 >= gh) y1 = gh - 1;

    for (int cy = y0; cy <= y1; ++cy) {
        int row = cy * gw;
        for (int cx = x0; cx <= x1; ++cx) {
            int32_t idx = grid[row + cx];
            if (idx >= 0) {
                float dx = x - samples[idx].x;
                float dy = y - samples[idx].y;
                if (dx * dx + dy * dy < r2) {
                    return 0;
                }
            }
        }
    }
    return 1;
}

int bridson_sample_2d(
    float width,
    float height,
    float radius,
    int k_attempts,
    const CircleObstacle *obstacles,
    size_t num_obstacles,
    uint64_t seed,
    Poisson2DResult *out
) {
    const float inv_sqrt2 = 0.7071067811865475f;
    const float cell_size = radius * inv_sqrt2;
    const float inv_cell = 1.0f / cell_size;
    const int gw = (int)ceilf(width * inv_cell);
    const int gh = (int)ceilf(height * inv_cell);
    const size_t grid_cells = (size_t)gw * (size_t)gh;

    int32_t *grid = (int32_t *)glorp_malloc(grid_cells * sizeof(int32_t));
    Vec2f *samples = (Vec2f *)glorp_malloc(grid_cells * sizeof(Vec2f));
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

    // Find valid initial seed point
    Vec2f first = { width * 0.5f, height * 0.5f };
    for (int attempt = 0; attempt < 64; ++attempt) {
        float sx = bridson_rand01(&rng) * width;
        float sy = bridson_rand01(&rng) * height;
        if (!point_blocked_2d(sx, sy, obstacles, num_obstacles)) {
            first.x = sx;
            first.y = sy;
            break;
        }
    }

    int fgx = (int)floorf(first.x * inv_cell);
    int fgy = (int)floorf(first.y * inv_cell);
    samples[n_samples] = first;
    grid[fgy * gw + fgx] = 0;
    active[n_active++] = 0;
    n_samples++;

    const float r2 = radius * radius;
    const float two_pi = 6.283185307179586f;

    while (n_active > 0) {
        size_t pick = (size_t)(bridson_splitmix64(&rng) % (uint64_t)n_active);
        int32_t base_idx = active[pick];
        Vec2f base = samples[base_idx];
        int accepted = 0;

        for (int a = 0; a < k_attempts; ++a) {
            float angle = bridson_rand01(&rng) * two_pi;
            // Area-uniform annulus sampling in [r, 2r]
            float u = bridson_rand01(&rng);
            float dist = radius * sqrtf(1.0f + 3.0f * u);
            float nx = base.x + dist * cosf(angle);
            float ny = base.y + dist * sinf(angle);

            if (fits_2d(nx, ny, width, height, r2, inv_cell, gw, gh, grid, samples, obstacles, num_obstacles)) {
                int gx = (int)floorf(nx * inv_cell);
                int gy = (int)floorf(ny * inv_cell);
                int32_t new_idx = (int32_t)n_samples;
                samples[n_samples++] = (Vec2f){ nx, ny };
                grid[gy * gw + gx] = new_idx;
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
    out->cell_size = cell_size;
    out->min_dist = radius;
    return 1;
}

PoissonQuality bridson_verify_2d(const Poisson2DResult *res, float width, float height) {
    PoissonQuality q = { 1e30f, 0.0f, 0.0f, 0 };
    if (!res || !res->samples || res->count < 2) {
        return q;
    }

    double sum_nn = 0.0;
    float global_min = 1e30f;

    for (size_t i = 0; i < res->count; ++i) {
        const Vec2f p = res->samples[i];
        if (p.x < 0.0f || p.x >= width || p.y < 0.0f || p.y >= height) {
            return q;
        }
        float nn2 = 1e30f;
        for (size_t j = 0; j < res->count; ++j) {
            if (i == j) continue;
            float dx = p.x - res->samples[j].x;
            float dy = p.y - res->samples[j].y;
            float d2 = dx * dx + dy * dy;
            if (d2 < nn2) nn2 = d2;
        }
        float nn = sqrtf(nn2);
        if (nn < global_min) global_min = nn;
        sum_nn += (double)nn;
    }

    q.min_pair_dist = global_min;
    q.mean_nn_dist = (float)(sum_nn / (double)res->count);
    const float disk_area = 3.141592653589793f * 0.25f * res->min_dist * res->min_dist;
    q.packing_density = ((float)res->count * disk_area) / (width * height);
    q.valid = (global_min >= res->min_dist * 0.9999f) ? 1 : 0;
    return q;
}
