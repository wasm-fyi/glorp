#include "edt.hpp"
#include "glorp_shim.h"

extern "C" __attribute__((used)) float fminf(float a, float b) {
    return wasm_f32x4_extract_lane(wasm_f32x4_min(wasm_f32x4_splat(a), wasm_f32x4_splat(b)), 0);
}

extern "C" __attribute__((used)) float fmaxf(float a, float b) {
    return wasm_f32x4_extract_lane(wasm_f32x4_max(wasm_f32x4_splat(a), wasm_f32x4_splat(b)), 0);
}

namespace stomp {

/* 1D Felzenszwalb-Huttenlocher exact squared Euclidean distance transform */
static void edt_1d(const float *f, float *d, int32_t n, int32_t *v, float *z) {
    int32_t k = 0;
    v[0] = 0;
    z[0] = -1e20f;
    z[1] = 1e20f;
    for (int32_t q = 1; q < n; q++) {
        float s = ((f[q] + (float)(q * q)) - (f[v[k]] + (float)(v[k] * v[k]))) / (float)(2 * (q - v[k]));
        while (s <= z[k]) {
            k--;
            s = ((f[q] + (float)(q * q)) - (f[v[k]] + (float)(v[k] * v[k]))) / (float)(2 * (q - v[k]));
        }
        k++;
        v[k] = q;
        z[k] = s;
        z[k + 1] = 1e20f;
    }
    k = 0;
    for (int32_t q = 0; q < n; q++) {
        while (z[k + 1] < (float)q) k++;
        float dx = (float)(q - v[k]);
        d[q] = dx * dx + f[v[k]];
    }
}

static inline int32_t idx3(int32_t x, int32_t y, int32_t z) {
    return (z * GRID_Y + y) * GRID_X + x;
}

void build_workspace_edt(EdtGrid &g) {
    g.origin[0] = -1.2f;
    g.origin[1] = -1.2f;
    g.origin[2] = -0.1f;
    g.voxel_size = 0.08f; /* covers [-1.2, 1.36] x [-1.2, 1.36] x [-0.1, 1.82] */
    g.dist = (float *)glorp_malloc((size_t)GRID_SIZE * sizeof(float));

    const float INF = 1e12f;
    for (int32_t z = 0; z < GRID_Z; z++) {
        float wz = g.origin[2] + (float)z * g.voxel_size;
        for (int32_t y = 0; y < GRID_Y; y++) {
            float wy = g.origin[1] + (float)y * g.voxel_size;
            for (int32_t x = 0; x < GRID_X; x++) {
                float wx = g.origin[0] + (float)x * g.voxel_size;
                bool occ = false;
                /* Table top */
                if (wz <= 0.02f) occ = true;
                /* Partition wall between left and right pick zones */
                if (wx >= 0.18f && wx <= 0.34f && wy >= -0.45f && wy <= 0.45f && wz <= 0.78f) occ = true;
                /* Target shelf bin lip */
                if (wx >= 0.48f && wx <= 0.96f && wy >= 0.28f && wy <= 0.40f && wz <= 0.56f) occ = true;
                /* Overhead gantry bar */
                if (wx >= -0.30f && wx <= 0.80f && wy >= -0.18f && wy <= 0.18f && wz >= 1.15f) occ = true;
                g.dist[idx3(x, y, z)] = occ ? 0.0f : INF;
            }
        }
    }

    float f_buf[32], d_buf[32], z_buf[33];
    int32_t v_buf[32];

    /* Pass 1: X axis */
    for (int32_t z = 0; z < GRID_Z; z++) {
        for (int32_t y = 0; y < GRID_Y; y++) {
            for (int32_t x = 0; x < GRID_X; x++) f_buf[x] = g.dist[idx3(x, y, z)];
            edt_1d(f_buf, d_buf, GRID_X, v_buf, z_buf);
            for (int32_t x = 0; x < GRID_X; x++) g.dist[idx3(x, y, z)] = d_buf[x];
        }
    }
    /* Pass 2: Y axis */
    for (int32_t z = 0; z < GRID_Z; z++) {
        for (int32_t x = 0; x < GRID_X; x++) {
            for (int32_t y = 0; y < GRID_Y; y++) f_buf[y] = g.dist[idx3(x, y, z)];
            edt_1d(f_buf, d_buf, GRID_Y, v_buf, z_buf);
            for (int32_t y = 0; y < GRID_Y; y++) g.dist[idx3(x, y, z)] = d_buf[y];
        }
    }
    /* Pass 3: Z axis */
    for (int32_t y = 0; y < GRID_Y; y++) {
        for (int32_t x = 0; x < GRID_X; x++) {
            for (int32_t z = 0; z < GRID_Z; z++) f_buf[z] = g.dist[idx3(x, y, z)];
            edt_1d(f_buf, d_buf, GRID_Z, v_buf, z_buf);
            for (int32_t z = 0; z < GRID_Z; z++) {
                g.dist[idx3(x, y, z)] = sqrtf(d_buf[z]) * g.voxel_size;
            }
        }
    }
}

float sample_edt_clearance(const EdtGrid &g, float x, float y, float z) {
    float fx = (x - g.origin[0]) / g.voxel_size;
    float fy = (y - g.origin[1]) / g.voxel_size;
    float fz = (z - g.origin[2]) / g.voxel_size;
    int32_t ix = (int32_t)floorf(fx);
    int32_t iy = (int32_t)floorf(fy);
    int32_t iz = (int32_t)floorf(fz);
    if (ix < 0) ix = 0; else if (ix >= GRID_X - 1) ix = GRID_X - 2;
    if (iy < 0) iy = 0; else if (iy >= GRID_Y - 1) iy = GRID_Y - 2;
    if (iz < 0) iz = 0; else if (iz >= GRID_Z - 1) iz = GRID_Z - 2;

    float tx = fx - (float)ix; if (tx < 0.0f) tx = 0.0f; else if (tx > 1.0f) tx = 1.0f;
    float ty = fy - (float)iy; if (ty < 0.0f) ty = 0.0f; else if (ty > 1.0f) ty = 1.0f;
    float tz = fz - (float)iz; if (tz < 0.0f) tz = 0.0f; else if (tz > 1.0f) tz = 1.0f;

    float c000 = g.dist[idx3(ix, iy, iz)];
    float c100 = g.dist[idx3(ix + 1, iy, iz)];
    float c010 = g.dist[idx3(ix, iy + 1, iz)];
    float c110 = g.dist[idx3(ix + 1, iy + 1, iz)];
    float c001 = g.dist[idx3(ix, iy, iz + 1)];
    float c101 = g.dist[idx3(ix + 1, iy, iz + 1)];
    float c011 = g.dist[idx3(ix, iy + 1, iz + 1)];
    float c111 = g.dist[idx3(ix + 1, iy + 1, iz + 1)];

    float c00 = c000 + tx * (c100 - c000);
    float c10 = c010 + tx * (c110 - c010);
    float c01 = c001 + tx * (c101 - c001);
    float c11 = c011 + tx * (c111 - c011);
    float c0 = c00 + ty * (c10 - c00);
    float c1 = c01 + ty * (c11 - c01);
    return c0 + tz * (c1 - c0);
}

} // namespace stomp
