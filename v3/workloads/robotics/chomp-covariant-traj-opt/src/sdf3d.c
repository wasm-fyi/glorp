#include "chomp.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

#define EDT_INF 1e20f

/* 1D squared Euclidean distance transform (Felzenszwalb & Huttenlocher 2012) */
static void edt_1d(const float *f, float *d, int *v, float *z, int n) {
    int k = 0;
    v[0] = 0;
    z[0] = -EDT_INF;
    z[1] = EDT_INF;

    for (int q = 1; q < n; q++) {
        float fq = f[q];
        float s;
        while (1) {
            int vk = v[k];
            float denom = (float)(2 * q - 2 * vk);
            s = ((fq + (float)(q * q)) - (f[vk] + (float)(vk * vk))) / denom;
            if (s > z[k]) break;
            k--;
            if (k < 0) {
                k = 0;
                break;
            }
        }
        k++;
        v[k] = q;
        z[k] = s;
        z[k + 1] = EDT_INF;
    }

    k = 0;
    for (int q = 0; q < n; q++) {
        while (z[k + 1] < (float)q) k++;
        float dx = (float)(q - v[k]);
        d[q] = dx * dx + f[v[k]];
    }
}

static void edt_3d(float *grid, int nx, int ny, int nz) {
    int max_dim = nx > ny ? nx : ny;
    if (nz > max_dim) max_dim = nz;

    float *f = (float *)glorp_malloc((size_t)max_dim * sizeof(float));
    float *d = (float *)glorp_malloc((size_t)max_dim * sizeof(float));
    int *v = (int *)glorp_malloc((size_t)(max_dim + 1) * sizeof(int));
    float *z = (float *)glorp_malloc((size_t)(max_dim + 2) * sizeof(float));

    /* Transform along Z */
    for (int x = 0; x < nx; x++) {
        for (int y = 0; y < ny; y++) {
            int base = (x * ny + y) * nz;
            for (int k = 0; k < nz; k++) f[k] = grid[base + k];
            edt_1d(f, d, v, z, nz);
            for (int k = 0; k < nz; k++) grid[base + k] = d[k];
        }
    }

    /* Transform along Y */
    for (int x = 0; x < nx; x++) {
        for (int k = 0; k < nz; k++) {
            for (int y = 0; y < ny; y++) f[y] = grid[(x * ny + y) * nz + k];
            edt_1d(f, d, v, z, ny);
            for (int y = 0; y < ny; y++) grid[(x * ny + y) * nz + k] = d[y];
        }
    }

    /* Transform along X */
    for (int y = 0; y < ny; y++) {
        for (int k = 0; k < nz; k++) {
            for (int x = 0; x < nx; x++) f[x] = grid[(x * ny + y) * nz + k];
            edt_1d(f, d, v, z, nx);
            for (int x = 0; x < nx; x++) grid[(x * ny + y) * nz + k] = d[x];
        }
    }

    glorp_free(z);
    glorp_free(v);
    glorp_free(d);
    glorp_free(f);
}

static inline int box_contains(float x, float y, float z,
                               float x0, float y0, float z0,
                               float x1, float y1, float z1) {
    return x >= x0 && x <= x1 && y >= y0 && y <= y1 && z >= z0 && z <= z1;
}

static inline int cyl_z_contains(float x, float y, float z,
                                 float cx, float cy, float r, float z0, float z1) {
    float dx = x - cx, dy = y - cy;
    return (dx * dx + dy * dy <= r * r) && z >= z0 && z <= z1;
}

SdfGrid *sdf3d_build_scene(int scene_id) {
    SdfGrid *sdf = (SdfGrid *)glorp_malloc(sizeof(SdfGrid));
    sdf->nx = SDF_NX;
    sdf->ny = SDF_NY;
    sdf->nz = SDF_NZ;
    sdf->voxel_size = 0.05f; /* 5 cm voxels: 2.4m x 2.4m x 2.0m workspace */
    sdf->origin[0] = -1.20f;
    sdf->origin[1] = -1.20f;
    sdf->origin[2] = -0.20f;

    size_t total = (size_t)SDF_NX * (size_t)SDF_NY * (size_t)SDF_NZ;
    sdf->dist = (float *)glorp_malloc(total * sizeof(float));
    float *occ_dist = (float *)glorp_malloc(total * sizeof(float));
    float *free_dist = (float *)glorp_malloc(total * sizeof(float));

    for (int ix = 0; ix < SDF_NX; ix++) {
        float wx = sdf->origin[0] + (ix + 0.5f) * sdf->voxel_size;
        for (int iy = 0; iy < SDF_NY; iy++) {
            float wy = sdf->origin[1] + (iy + 0.5f) * sdf->voxel_size;
            for (int iz = 0; iz < SDF_NZ; iz++) {
                float wz = sdf->origin[2] + (iz + 0.5f) * sdf->voxel_size;
                int occ = 0;

                /* Workbench / floor */
                if (wz < 0.04f) occ = 1;

                if (scene_id == 0) {
                    /* Vertical partition wall between start and goal + side pillar */
                    if (box_contains(wx, wy, wz, 0.25f, -0.08f, 0.0f, 0.95f, 0.08f, 0.72f)) occ = 1;
                    if (cyl_z_contains(wx, wy, wz, 0.45f, 0.42f, 0.14f, 0.0f, 1.15f)) occ = 1;
                } else if (scene_id == 1) {
                    /* Overhead gantry beam + central pedestal */
                    if (box_contains(wx, wy, wz, 0.20f, -0.65f, 0.58f, 0.78f, 0.65f, 0.80f)) occ = 1;
                    if (box_contains(wx, wy, wz, 0.38f, -0.14f, 0.0f, 0.62f, 0.14f, 0.34f)) occ = 1;
                } else {
                    /* Bin shelf with top/bottom/divider walls */
                    if (box_contains(wx, wy, wz, 0.42f, -0.55f, 0.44f, 0.92f, 0.55f, 0.54f)) occ = 1;
                    if (box_contains(wx, wy, wz, 0.42f, -0.07f, 0.04f, 0.92f, 0.07f, 0.46f)) occ = 1;
                    if (cyl_z_contains(wx, wy, wz, 0.32f, -0.35f, 0.11f, 0.0f, 0.95f)) occ = 1;
                }

                size_t idx = ((size_t)ix * SDF_NY + (size_t)iy) * SDF_NZ + (size_t)iz;
                occ_dist[idx] = occ ? 0.0f : EDT_INF;
                free_dist[idx] = occ ? EDT_INF : 0.0f;
            }
        }
    }

    edt_3d(occ_dist, SDF_NX, SDF_NY, SDF_NZ);
    edt_3d(free_dist, SDF_NX, SDF_NY, SDF_NZ);

    /* Combine positive outside distance and negative inside penetration using relaxed SIMD */
    v128_t vs = wasm_f32x4_splat(sdf->voxel_size);
    v128_t vzero = wasm_f32x4_splat(0.0f);
    size_t i = 0;
    for (; i + 4 <= total; i += 4) {
        v128_t od = wasm_v128_load(&occ_dist[i]);
        v128_t fd = wasm_v128_load(&free_dist[i]);
        od = wasm_f32x4_sqrt(wasm_f32x4_relaxed_max(od, vzero));
        fd = wasm_f32x4_sqrt(wasm_f32x4_relaxed_max(fd, vzero));
        v128_t sd = wasm_f32x4_mul(wasm_f32x4_sub(od, fd), vs);
        wasm_v128_store(&sdf->dist[i], sd);
    }
    for (; i < total; i++) {
        float od = sqrtf(occ_dist[i] > 0.0f ? occ_dist[i] : 0.0f);
        float fd = sqrtf(free_dist[i] > 0.0f ? free_dist[i] : 0.0f);
        sdf->dist[i] = (od - fd) * sdf->voxel_size;
    }

    glorp_free(free_dist);
    glorp_free(occ_dist);
    return sdf;
}

static inline float sdf_at(const SdfGrid *sdf, int ix, int iy, int iz) {
    if (ix < 0) ix = 0; else if (ix >= sdf->nx) ix = sdf->nx - 1;
    if (iy < 0) iy = 0; else if (iy >= sdf->ny) iy = sdf->ny - 1;
    if (iz < 0) iz = 0; else if (iz >= sdf->nz) iz = sdf->nz - 1;
    return sdf->dist[(ix * sdf->ny + iy) * sdf->nz + iz];
}

void sdf3d_query(const SdfGrid *sdf, float x, float y, float z, float *dist_out, float grad_out[3]) {
    float inv_v = 1.0f / sdf->voxel_size;
    float gx = (x - sdf->origin[0]) * inv_v - 0.5f;
    float gy = (y - sdf->origin[1]) * inv_v - 0.5f;
    float gz = (z - sdf->origin[2]) * inv_v - 0.5f;

    int x0 = (int)floorf(gx);
    int y0 = (int)floorf(gy);
    int z0 = (int)floorf(gz);
    float fx = gx - (float)x0;
    float fy = gy - (float)y0;
    float fz = gz - (float)z0;
    if (fx < 0.0f) fx = 0.0f; else if (fx > 1.0f) fx = 1.0f;
    if (fy < 0.0f) fy = 0.0f; else if (fy > 1.0f) fy = 1.0f;
    if (fz < 0.0f) fz = 0.0f; else if (fz > 1.0f) fz = 1.0f;

    float c000 = sdf_at(sdf, x0,     y0,     z0);
    float c001 = sdf_at(sdf, x0,     y0,     z0 + 1);
    float c010 = sdf_at(sdf, x0,     y0 + 1, z0);
    float c011 = sdf_at(sdf, x0,     y0 + 1, z0 + 1);
    float c100 = sdf_at(sdf, x0 + 1, y0,     z0);
    float c101 = sdf_at(sdf, x0 + 1, y0,     z0 + 1);
    float c110 = sdf_at(sdf, x0 + 1, y0 + 1, z0);
    float c111 = sdf_at(sdf, x0 + 1, y0 + 1, z0 + 1);

    float c00 = c000 + fx * (c100 - c000);
    float c01 = c001 + fx * (c101 - c001);
    float c10 = c010 + fx * (c110 - c010);
    float c11 = c011 + fx * (c111 - c011);

    float c0 = c00 + fy * (c10 - c00);
    float c1 = c01 + fy * (c11 - c01);
    *dist_out = c0 + fz * (c1 - c0);

    float d00x = c100 - c000, d01x = c101 - c001, d10x = c110 - c010, d11x = c111 - c011;
    float dx0 = d00x + fy * (d10x - d00x);
    float dx1 = d01x + fy * (d11x - d01x);
    grad_out[0] = (dx0 + fz * (dx1 - dx0)) * inv_v;

    float d0y = (c010 - c000) + fx * ((c110 - c100) - (c010 - c000));
    float d1y = (c011 - c001) + fx * ((c111 - c101) - (c011 - c001));
    grad_out[1] = (d0y + fz * (d1y - d0y)) * inv_v;

    grad_out[2] = (c1 - c0) * inv_v;
}

void sdf3d_obstacle_cost(float dist, float eps, float *cost_out, float *dc_dd_out) {
    if (dist < 0.0f) {
        *cost_out = -dist + 0.5f * eps;
        *dc_dd_out = -1.0f;
    } else if (dist <= eps) {
        float t = dist - eps;
        float inv = 1.0f / (2.0f * eps);
        *cost_out = t * t * inv;
        *dc_dd_out = t / eps;
    } else {
        *cost_out = 0.0f;
        *dc_dd_out = 0.0f;
    }
}
